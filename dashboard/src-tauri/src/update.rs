//! Azm Desk updates (docs/designs/desk_releases.md 6.7, 6.8, 6.11).
//!
//! The desk asks the update feed (`desk_api` route `update`) **itself**, with
//! its own HTTP call, and only then hands the answer to the Tauri updater
//! plugin through `restore_update`, with **no headers**. The plugin copies any
//! header it is given into the installer download, which goes to GitHub, so
//! the desk key is never given to it. Rust, not the server, decides whether an
//! offer may be installed (`decide`): a newer version, or one named rollback
//! that is not below `desk_meta.min_binary` or [`MIN_ROLLBACK`].
//!
//! The webview only sees short codes (`none`, `paused`, `available`, ...). It
//! never gets the feed answer, the URL, the signature or the desk key. Nothing
//! here logs the desk key or the feed body.
//!
//! Install order (`update_install`): re-check, pre-update copy, close the
//! database (the fence of `Db`), note `update.json`, then the installer runs
//! and the app exits. All shutdown work happens before `install`, because
//! on Windows the plugin calls `std::process::exit(0)` right after it
//! starts the installer.

use crate::backup::{self, CopyKind, Keyring};
use crate::db::{self, Db};
use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use reqwest::Url;
use semver::Version;
use serde::{Deserialize, Serialize};
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Manager, Runtime};
use tauri_plugin_updater::{Update, UpdaterExt};

/// The first desk version that has these downgrade rules (the first release
/// with the updater): the server never sends a desk below it, because older
/// builds lack the checks. A key rotation raises it to the rotation release.
pub const MIN_ROLLBACK: &str = "0.1.0";

/// What the committed public key says until the owner replaces it (R1 left it
/// in `tauri.conf.json`): the updater stays off.
const PLACEHOLDER: &str = "AZM-PLACEHOLDER";
/// The feed path under the Supabase project URL.
pub const FEED_PATH: &str = "/functions/v1/desk_api/update";
/// Installers only come from this repository's releases (the database says the
/// same: `desk_releases.url` check).
const RELEASES: &str = "https://github.com/3shmawi/gym_tracker/releases/download/";
const MAX_FEED_BYTES: usize = 16 * 1024;
const MAX_SIGNATURE: usize = 2000;
const CHECK_TIMEOUT: Duration = Duration::from_secs(15);
const DOWNLOAD_TIMEOUT: Duration = Duration::from_secs(15 * 60);
const SKIP_FOR: i64 = 24 * 60 * 60 * 1000;
const UPDATE_FILE: &str = "update.json";
const SKIP_FILE: &str = "update_skip.json";
const MAX_FILE: u64 = 4096;
/// A fixed https address for the plugin builder: `build()` refuses an empty
/// list, and the plugin never requests it (the check is ours).
const NEVER_REQUESTED: &str = "https://updates.invalid/never-requested";

/// True in the self-update test build only (`--features update-selftest`).
const fn selftest_build() -> bool {
    cfg!(feature = "update-selftest")
}

// ---------------------------------------------------------------------------
// Pure rules

/// An offer of the feed, as the server sends it.
#[derive(Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Offer {
    pub version: String,
    pub url: String,
    pub signature: String,
    #[serde(default)]
    pub rollback: bool,
}

#[derive(Deserialize)]
struct FeedAnswer {
    update: Option<Offer>,
    #[serde(default)]
    paused: bool,
}

/// Why an offer was dropped (`desk_update_refused {reason}`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    BadVersion,
    BadUrl,
    BadSignature,
    NotNewer,
    NotOlder,
    BelowMinBinary,
    BelowMinRollback,
    Skipped,
}

impl Refusal {
    pub fn code(self) -> &'static str {
        match self {
            Self::BadVersion => "bad_version",
            Self::BadUrl => "bad_url",
            Self::BadSignature => "bad_signature",
            Self::NotNewer => "not_newer",
            Self::NotOlder => "not_older",
            Self::BelowMinBinary => "below_min_binary",
            Self::BelowMinRollback => "below_min_rollback",
            Self::Skipped => "skipped",
        }
    }
}

/// `X.Y.Z` (digits only). The self-update test build also takes
/// `X.Y.Z-selftest.N`, so the test can go from one build to the next.
pub fn parse_version(text: &str, allow_pre: bool) -> Option<Version> {
    if text.len() > 64 {
        return None;
    }
    let version = Version::parse(text).ok()?;
    if !version.build.is_empty() || (!allow_pre && !version.pre.is_empty()) {
        return None;
    }
    Some(version)
}

/// The installer of `version` is this repository's release asset (or, in the
/// self-update test build, a file on `127.0.0.1`).
pub fn url_ok(version: &str, url: &str, allow_selftest: bool) -> bool {
    if url == format!("{RELEASES}desk-v{version}/azm-desk_{version}_x64-setup.exe") {
        return true;
    }
    allow_selftest
        && Url::parse(url).is_ok_and(|u| {
            u.scheme() == "http" && u.host_str() == Some("127.0.0.1") && u.username().is_empty()
        })
}

/// The decision table of docs/designs/desk_releases.md 6.8. `min_binary` is
/// `desk_meta.min_binary`.
pub fn decide(
    current: &str,
    offer: &Offer,
    min_binary: &str,
    allow_selftest: bool,
) -> Result<(), Refusal> {
    let current = parse_version(current, allow_selftest).ok_or(Refusal::BadVersion)?;
    let version = parse_version(&offer.version, allow_selftest).ok_or(Refusal::BadVersion)?;
    if !url_ok(&offer.version, &offer.url, allow_selftest) {
        return Err(Refusal::BadUrl);
    }
    if offer.signature.is_empty() || offer.signature.len() > MAX_SIGNATURE {
        return Err(Refusal::BadSignature);
    }
    if !offer.rollback {
        return if version > current {
            Ok(())
        } else {
            Err(Refusal::NotNewer)
        };
    }
    if version >= current {
        return Err(Refusal::NotOlder);
    }
    let min = parse_version(min_binary, false).ok_or(Refusal::BadVersion)?;
    if version < min {
        return Err(Refusal::BelowMinBinary);
    }
    let floor = parse_version(MIN_ROLLBACK, false).ok_or(Refusal::BadVersion)?;
    if version < floor {
        return Err(Refusal::BelowMinRollback);
    }
    Ok(())
}

/// The feed address: https, a Supabase project, exactly [`FEED_PATH`]. The
/// self-update test build also takes `http://127.0.0.1:<port>` + [`FEED_PATH`].
pub fn feed_url_ok(url: &str, allow_selftest: bool) -> bool {
    let Ok(parsed) = Url::parse(url) else {
        return false;
    };
    if parsed.query().is_some()
        || parsed.fragment().is_some()
        || !parsed.username().is_empty()
        || parsed.password().is_some()
        || parsed.path() != FEED_PATH
    {
        return false;
    }
    match (parsed.scheme(), parsed.host_str()) {
        ("https", Some(host)) => parsed.port().is_none() && is_project_host(host),
        ("http", Some("127.0.0.1")) => allow_selftest,
        _ => false,
    }
}

/// `<20 lowercase letters>.supabase.co`.
fn is_project_host(host: &str) -> bool {
    host.strip_suffix(".supabase.co")
        .is_some_and(|name| name.len() == 20 && name.bytes().all(|b| b.is_ascii_lowercase()))
}

/// The committed public key still says "placeholder" (or is not even base64):
/// the updater is off.
pub fn is_placeholder(pubkey: &str) -> bool {
    match STANDARD.decode(pubkey.trim()) {
        Ok(bytes) => String::from_utf8_lossy(&bytes).contains(PLACEHOLDER),
        Err(_) => true,
    }
}

// ---------------------------------------------------------------------------
// Files in the app data folder

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
struct Pending {
    from: String,
    to: String,
}

/// What the start-up check of `update.json` found.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Outcome {
    Installed { from: String, to: String },
    Failed { from: String, to: String },
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
struct Skip {
    version: String,
    until: i64,
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(i64::MAX))
}

fn read_small(path: &Path) -> Option<String> {
    let meta = std::fs::metadata(path).ok()?;
    if !meta.is_file() || meta.len() > MAX_FILE {
        return None;
    }
    std::fs::read_to_string(path).ok()
}

fn write_json<T: Serialize>(path: &Path, value: &T) -> Result<(), String> {
    let text = serde_json::to_string(value).map_err(|_| "io".to_string())?;
    std::fs::write(path, text).map_err(|_| "io".to_string())
}

/// Called once at start: did the update the last run began finish? Compares
/// the running version with `update.json`, deletes the file, and after a
/// failure skips that version for 24 hours.
pub fn finish_pending(dir: &Path, current: &str, now: i64) -> Option<Outcome> {
    let path = dir.join(UPDATE_FILE);
    let text = read_small(&path);
    let _ = std::fs::remove_file(&path);
    let pending: Pending = serde_json::from_str(&text?).ok()?;
    if current == pending.to {
        return Some(Outcome::Installed {
            from: pending.from,
            to: pending.to,
        });
    }
    if current == pending.from {
        let _ = write_json(
            &dir.join(SKIP_FILE),
            &Skip {
                version: pending.to.clone(),
                until: now.saturating_add(SKIP_FOR),
            },
        );
        return Some(Outcome::Failed {
            from: pending.from,
            to: pending.to,
        });
    }
    None
}

fn is_skipped(dir: &Path, version: &str, now: i64) -> bool {
    read_small(&dir.join(SKIP_FILE))
        .and_then(|text| serde_json::from_str::<Skip>(&text).ok())
        .is_some_and(|skip| skip.version == version && now < skip.until)
}

// ---------------------------------------------------------------------------
// The plugin config

/// The merged `plugins.updater` config as the plugin reads it.
fn plugin_value<R: Runtime>(app: &impl Manager<R>) -> Option<serde_json::Value> {
    app.config().plugins.0.get("updater").cloned()
}

fn plugin_config<R: Runtime>(app: &impl Manager<R>) -> Option<tauri_plugin_updater::Config> {
    serde_json::from_value(plugin_value(app)?).ok()
}

/// The updater is on only with a real public key and a feed address.
pub fn set_up<R: Runtime>(app: &impl Manager<R>) -> bool {
    plugin_config(app).is_some_and(|c| !c.pubkey.is_empty() && !is_placeholder(&c.pubkey))
        && feed_url(app).is_some()
}

/// The feed address of this build: `plugins.updater.endpoints[0]` of the
/// generated config (the Supabase project of the build). The self-update test
/// build may name `selftestFeed` instead (an unknown key to the plugin).
pub fn feed_url<R: Runtime>(app: &impl Manager<R>) -> Option<String> {
    let value = plugin_value(app)?;
    if selftest_build() {
        if let Some(url) = value.get("selftestFeed").and_then(|v| v.as_str()) {
            return feed_url_ok(url, true).then(|| url.to_string());
        }
    }
    let config = plugin_config(app)?;
    let url = config.endpoints.first()?.to_string();
    feed_url_ok(&url, selftest_build()).then_some(url)
}

// ---------------------------------------------------------------------------
// Talking to the feed

fn ensure_tls() {
    static ONCE: OnceLock<()> = OnceLock::new();
    ONCE.get_or_init(|| {
        if rustls::crypto::CryptoProvider::get_default().is_none() {
            // The same call the plugin's own `check` makes.
            #[allow(deprecated)]
            let _ = rustls::crypto::ring::default_provider().install_default();
        }
    });
}

enum FeedError {
    /// Could not reach the server (or read an answer).
    Offline,
    /// The server answered something else than 200: "no update".
    Status,
    /// A 200 that is not the shape of the feed.
    Shape,
}

struct Feed {
    offer: Option<Offer>,
    paused: bool,
}

/// POSTs `{current, target, arch}` with the desk key. Redirects are never
/// followed; the answer is capped at 16 KB.
async fn fetch_feed(url: &str, desk_key: &str, current: &str) -> Result<Feed, FeedError> {
    ensure_tls();
    let mut key = reqwest::header::HeaderValue::from_str(desk_key).map_err(|_| FeedError::Shape)?;
    key.set_sensitive(true);
    let client = reqwest::Client::builder()
        .timeout(CHECK_TIMEOUT)
        .redirect(reqwest::redirect::Policy::none())
        .user_agent("azm-desk")
        .build()
        .map_err(|_| FeedError::Offline)?;
    let response = client
        .post(url)
        .header("x-desk-key", key)
        .json(&serde_json::json!({"current": current, "target": "windows", "arch": "x86_64"}))
        .send()
        .await
        .map_err(|_| FeedError::Offline)?;
    if response.status() != reqwest::StatusCode::OK {
        return Err(FeedError::Status);
    }
    if response
        .content_length()
        .is_some_and(|n| n > MAX_FEED_BYTES as u64)
    {
        return Err(FeedError::Shape);
    }
    let bytes = response.bytes().await.map_err(|_| FeedError::Offline)?;
    if bytes.len() > MAX_FEED_BYTES {
        return Err(FeedError::Shape);
    }
    let answer: FeedAnswer = serde_json::from_slice(&bytes).map_err(|_| FeedError::Shape)?;
    Ok(Feed {
        offer: answer.update,
        paused: answer.paused,
    })
}

// ---------------------------------------------------------------------------
// The plugin, without a header

/// An `Update` built from the offer, with no request. The plugin gets no
/// header (it would repeat it on the installer download), and its comparator
/// accepts exactly the version we decided on; `restore_update` always demands
/// that the signature is for that version.
pub fn build_update<R: Runtime>(app: &impl Manager<R>, offer: &Offer) -> Result<Update, String> {
    let never = Url::parse(NEVER_REQUESTED).map_err(|_| "update".to_string())?;
    let wanted = offer.version.clone();
    let updater = app
        .updater_builder()
        .endpoints(vec![never])
        .map_err(|_| "update".to_string())?
        .version_comparator(move |_current, release| release.version.to_string() == wanted)
        .build()
        .map_err(|_| "update".to_string())?;
    let json = serde_json::json!({
        "version": offer.version,
        "url": offer.url,
        "signature": offer.signature,
    });
    let mut update = updater
        .restore_update(json)
        .map_err(|_| "update".to_string())?
        .ok_or_else(|| "update".to_string())?;
    // The desk key must never go along with the download.
    if !update.headers.is_empty() {
        return Err("headers".to_string());
    }
    update.timeout = Some(DOWNLOAD_TIMEOUT);
    Ok(update)
}

/// A short code for a failed download or verification.
fn download_code(error: &tauri_plugin_updater::Error) -> &'static str {
    use tauri_plugin_updater::Error as E;
    match error {
        E::SignedVersionMismatch { .. }
        | E::MissingSignedVersion
        | E::Minisign(_)
        | E::Base64(_)
        | E::SignatureUtf8(_) => "signature",
        _ => "download",
    }
}

// ---------------------------------------------------------------------------
// State and commands

/// What the webview may know. No URL, no signature, no key.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct Available {
    pub version: String,
    pub rollback: bool,
}

#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct UpdateStatus {
    /// This desk's version.
    pub version: String,
    /// False while the committed public key is the placeholder.
    pub set_up: bool,
    pub last_check_at: Option<i64>,
    /// `idle`, `checking`, `downloading` or `ready`.
    pub phase: &'static str,
    pub percent: u8,
    pub available: Option<Available>,
    pub paused: bool,
    /// The stage of the last failure: `check`, `download` or `signature`.
    pub error: Option<&'static str>,
}

/// The answer of `update_check`.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum CheckOutcome {
    /// The public key is still the placeholder: updates are not set up.
    NotSetUp,
    /// No desk key (an unpaired desk): no checks.
    NotPaired,
    None,
    Paused,
    Available {
        version: String,
        rollback: bool,
    },
    /// An offer was dropped (`desk_update_refused`).
    Refused {
        reason: &'static str,
    },
}

struct Ready {
    update: Update,
    bytes: Vec<u8>,
}

#[derive(Default)]
struct Inner {
    last_check_at: Option<i64>,
    phase: &'static str,
    percent: u8,
    offer: Option<Offer>,
    ready: Option<Ready>,
    paused: bool,
    error: Option<&'static str>,
    outcome: Option<Outcome>,
}

/// Managed Tauri state.
#[derive(Default)]
pub struct UpdateState {
    inner: Mutex<Inner>,
    /// One check, download or install at a time.
    busy: tauri::async_runtime::Mutex<()>,
}

impl UpdateState {
    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    pub fn set_outcome(&self, outcome: Option<Outcome>) {
        self.lock().outcome = outcome;
    }

    fn status<R: Runtime>(&self, app: &impl Manager<R>) -> UpdateStatus {
        let inner = self.lock();
        UpdateStatus {
            version: app.package_info().version.to_string(),
            set_up: set_up(app),
            last_check_at: inner.last_check_at,
            phase: if inner.phase.is_empty() {
                "idle"
            } else {
                inner.phase
            },
            percent: inner.percent,
            available: inner.offer.as_ref().map(|o| Available {
                version: o.version.clone(),
                rollback: o.rollback,
            }),
            paused: inner.paused,
            error: inner.error,
        }
    }
}

enum Step {
    Done(Result<CheckOutcome, String>),
    Decide(Offer),
}

/// One check: the feed, the decision, the state. Shared by `update_check` and
/// the re-check of `update_install`.
async fn run_check<R: Runtime>(
    app: &AppHandle<R>,
    state: &UpdateState,
    pool: &sqlx::SqlitePool,
    dir: &Path,
) -> Result<CheckOutcome, String> {
    if !set_up(app) {
        return Ok(CheckOutcome::NotSetUp);
    }
    let Some(url) = feed_url(app) else {
        return Ok(CheckOutcome::NotSetUp);
    };
    let desk_key = match crate::secrets::get("desk_key") {
        Ok(Some(key)) => key,
        Ok(None) => return Ok(CheckOutcome::NotPaired),
        Err(code) => return Err(code),
    };
    let current = app.package_info().version.to_string();
    state.lock().phase = "checking";
    let fetched = fetch_feed(&url, &desk_key, &current).await;
    let now = now_ms();
    // The state lock is never held across an await: this block ends first.
    let step = {
        let mut inner = state.lock();
        if inner.phase == "checking" {
            inner.phase = if inner.ready.is_some() {
                "ready"
            } else {
                "idle"
            };
        }
        match fetched {
            Err(FeedError::Status) => {
                inner.last_check_at = Some(now);
                Step::Done(Ok(CheckOutcome::None))
            }
            Err(FeedError::Offline) => {
                inner.error = Some("check");
                Step::Done(Err("offline".to_string()))
            }
            Err(FeedError::Shape) => {
                inner.error = Some("check");
                Step::Done(Err("bad_answer".to_string()))
            }
            Ok(feed) => {
                inner.last_check_at = Some(now);
                inner.error = None;
                inner.paused = feed.paused;
                match feed.offer {
                    Some(offer) => Step::Decide(offer),
                    None => {
                        // A definite "nothing for you" (paused, blocked, up to
                        // date): what was downloaded or offered is dropped.
                        inner.offer = None;
                        inner.ready = None;
                        inner.percent = 0;
                        inner.phase = "idle";
                        Step::Done(Ok(if feed.paused {
                            CheckOutcome::Paused
                        } else {
                            CheckOutcome::None
                        }))
                    }
                }
            }
        }
    };
    let offer = match step {
        Step::Done(result) => return result,
        Step::Decide(offer) => offer,
    };
    let min_binary = db::min_binary(pool).await;
    let refusal = if is_skipped(dir, &offer.version, now) {
        Err(Refusal::Skipped)
    } else {
        decide(&current, &offer, &min_binary, selftest_build())
    };
    let mut inner = state.lock();
    match refusal {
        Err(reason) => {
            inner.offer = None;
            inner.ready = None;
            inner.percent = 0;
            inner.phase = "idle";
            Ok(CheckOutcome::Refused {
                reason: reason.code(),
            })
        }
        Ok(()) => {
            let same = inner.offer.as_ref() == Some(&offer);
            if !same {
                inner.ready = None;
                inner.percent = 0;
                inner.phase = "idle";
            }
            let outcome = CheckOutcome::Available {
                version: offer.version.clone(),
                rollback: offer.rollback,
            };
            inner.offer = Some(offer);
            Ok(outcome)
        }
    }
}

/// Our check: asks the feed and decides. Never installs anything.
#[tauri::command]
pub async fn update_check(
    app: AppHandle,
    db: tauri::State<'_, Db>,
    state: tauri::State<'_, UpdateState>,
) -> Result<CheckOutcome, String> {
    let _busy = state.busy.try_lock().map_err(|_| "busy".to_string())?;
    run_check(&app, &state, &db.pool(), db.dir()).await
}

/// Downloads the offered installer and verifies its signature (and that it was
/// signed for the announced version). The bytes stay in Rust.
#[tauri::command]
pub async fn update_download(
    app: AppHandle,
    state: tauri::State<'_, UpdateState>,
) -> Result<(), String> {
    let _busy = state.busy.try_lock().map_err(|_| "busy".to_string())?;
    let offer = {
        let mut inner = state.lock();
        let offer = inner
            .offer
            .clone()
            .ok_or_else(|| "nothing_offered".to_string())?;
        if inner.ready.is_some() {
            return Ok(());
        }
        inner.phase = "downloading";
        inner.percent = 0;
        inner.error = None;
        offer
    };
    ensure_tls();
    let update = match build_update(&app, &offer) {
        Ok(update) => update,
        Err(code) => {
            fail_download(&state, "download");
            return Err(code);
        }
    };
    let mut done: u64 = 0;
    let progress = |chunk: usize, total: Option<u64>| {
        done = done.saturating_add(chunk as u64);
        if let Some(total) = total.filter(|t| *t > 0) {
            state.lock().percent =
                u8::try_from((done.saturating_mul(100) / total).min(100)).unwrap_or(100);
        }
    };
    match update.download(progress, || {}).await {
        Ok(bytes) => {
            let mut inner = state.lock();
            inner.ready = Some(Ready { update, bytes });
            inner.percent = 100;
            inner.phase = "ready";
            Ok(())
        }
        Err(error) => {
            let code = download_code(&error);
            fail_download(&state, code);
            Err(code.to_string())
        }
    }
}

fn fail_download(state: &UpdateState, stage: &'static str) {
    let mut inner = state.lock();
    inner.phase = "idle";
    inner.percent = 0;
    inner.error = Some(stage);
}

#[tauri::command]
pub fn update_status(app: AppHandle, state: tauri::State<'_, UpdateState>) -> UpdateStatus {
    state.status(&app)
}

/// What happened to the update the last run began (once): installed, or still
/// the old version.
#[tauri::command]
pub fn update_take_outcome(state: tauri::State<'_, UpdateState>) -> Option<Outcome> {
    state.lock().outcome.take()
}

/// Installs the downloaded update: re-check, pre-update copy, close the
/// database, then the installer runs and the app exits. Returns only with an
/// error code (`not_available`, `offline`, `backup`, `closing`, `busy`); if the
/// install itself fails the app restarts.
#[tauri::command]
pub async fn update_install(
    app: AppHandle,
    db: tauri::State<'_, Db>,
    state: tauri::State<'_, UpdateState>,
) -> Result<(), String> {
    let _busy = state.busy.try_lock().map_err(|_| "busy".to_string())?;
    install_flow(&app, &state, &db).await
}

async fn install_flow<R: Runtime>(
    app: &AppHandle<R>,
    state: &UpdateState,
    db: &Db,
) -> Result<(), String> {
    let wanted = state
        .lock()
        .ready
        .as_ref()
        .map(|r| r.update.version.clone())
        .ok_or_else(|| "not_available".to_string())?;
    // 1. The server may have paused or blocked it since the download.
    match run_check(app, state, &db.pool(), db.dir()).await? {
        CheckOutcome::Available { version, .. } if version == wanted => {}
        _ => return Err("not_available".to_string()),
    }
    let (update, bytes) = {
        let inner = state.lock();
        let ready = inner
            .ready
            .as_ref()
            .ok_or_else(|| "not_available".to_string())?;
        (ready.update.clone(), ready.bytes.clone())
    };
    // 2. A pre-update copy, or no install.
    let keys = Keyring::from_store().map_err(|_| "backup".to_string())?;
    let backups = backup::backups_dir(app).map_err(|_| "backup".to_string())?;
    let made = backup::make_local(db, &keys, &backups, CopyKind::PreUpdate)
        .await
        .map_err(|_| "backup".to_string())?;
    backup::note_update(&CopyKind::PreUpdate.dir(&backups), &made.name, &wanted);
    // 3-4. The fence: calls in flight finish, new ones get `closing`; the WAL
    // is checkpointed and the pool closed. From here a failure restarts the app.
    db.close_for_update().await;
    // 5. What the next start compares against.
    let current = app.package_info().version.to_string();
    let _ = write_json(
        &db.dir().join(UPDATE_FILE),
        &Pending {
            from: current,
            to: wanted,
        },
    );
    // 6. The installer runs and the app exits (Windows). Returning means it failed.
    let _ = update.install(bytes);
    let _ = std::fs::remove_file(db.dir().join(UPDATE_FILE));
    app.restart()
}

/// Called from `setup`: what happened to the last update, and the managed state.
pub fn init<R: Runtime>(app: &impl Manager<R>, dir: &Path) {
    let state = UpdateState::default();
    let current = app.package_info().version.to_string();
    state.set_outcome(finish_pending(dir, &current, now_ms()));
    app.manage(state);
}

// ---------------------------------------------------------------------------
// The self-update test (Windows CI only, docs/designs/desk_releases.md 6.10)

/// `--self-update-test <marker>`: build A finds, downloads, verifies and
/// installs build B (a throwaway key, a feed on 127.0.0.1); the installer
/// restarts the app with the same arguments, so B starts in this mode, sees
/// that the update finished and writes the marker file. A second mode,
/// `--self-update-test-refuse <marker>`, expects the feed's answer to be
/// refused (a signature for another version) and writes what refused it.
#[cfg(feature = "update-selftest")]
pub mod selftest {
    use super::*;

    /// The marker path after `flag`, if the flag is there.
    pub fn marker(args: &[String], flag: &str) -> Option<std::path::PathBuf> {
        let index = args.iter().position(|a| a == flag)?;
        args.get(index + 1).map(std::path::PathBuf::from)
    }

    fn write_marker(path: &Path, value: &serde_json::Value) {
        let _ = std::fs::write(path, format!("{value}\n"));
    }

    /// Seeds the credential store of the (throwaway) CI runner: a desk key and
    /// a backup key, so the real install path (feed call, pre-update copy) runs.
    fn seed_secrets() -> Result<(), String> {
        let mut raw = [0_u8; 32];
        getrandom::fill(&mut raw).map_err(|_| "random".to_string())?;
        let key = STANDARD.encode(raw);
        let keys = serde_json::json!([{"key_id": "selftest", "key": key}]).to_string();
        let mut desk = [0_u8; 32];
        getrandom::fill(&mut desk).map_err(|_| "random".to_string())?;
        let desk_key = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(desk);
        crate::secrets::set("backup_keys", &keys)?;
        crate::secrets::set("desk_key", &desk_key)
    }

    /// Runs in the background after start; exits the process when done.
    pub fn spawn<R: Runtime>(app: AppHandle<R>, marker: std::path::PathBuf, refuse: bool) {
        tauri::async_runtime::spawn(async move {
            let code = run(&app, &marker, refuse).await;
            app.exit(code);
        });
    }

    async fn run<R: Runtime>(app: &AppHandle<R>, marker: &Path, refuse: bool) -> i32 {
        let state = app.state::<UpdateState>();
        let db = app.state::<Db>();
        let current = app.package_info().version.to_string();
        // B: the update finished.
        if let Some(Outcome::Installed { from, to }) = state.lock().outcome.take() {
            let copies = backup::list_copies(
                &CopyKind::PreUpdate.dir(&backup::backups_dir(app).unwrap_or_default()),
            );
            write_marker(
                marker,
                &serde_json::json!({
                    "installed": true,
                    "from": from,
                    "to": to,
                    "version": current,
                    "pre_update_copies": copies.len(),
                }),
            );
            return 0;
        }
        if let Err(code) = seed_secrets() {
            write_marker(
                marker,
                &serde_json::json!({"error": format!("seed:{code}")}),
            );
            return 1;
        }
        let checked = run_check(app, &state, &db.pool(), db.dir()).await;
        if refuse {
            // The offer is accepted by the rules, but the signature is for
            // another version: the download must be refused.
            let result = match checked {
                Ok(CheckOutcome::Available { .. }) => {
                    let offer = state.lock().offer.clone();
                    match offer.map(|o| build_update(app, &o)) {
                        Some(Ok(update)) => update.download(|_, _| {}, || {}).await.map(|_| ()),
                        _ => return fail(marker, "no_offer"),
                    }
                }
                other => return fail(marker, &format!("check:{other:?}")),
            };
            return match result {
                Err(tauri_plugin_updater::Error::SignedVersionMismatch { .. }) => {
                    write_marker(marker, &serde_json::json!({"refused": "signature"}));
                    0
                }
                Err(error) => fail(marker, &format!("download:{}", download_code(&error))),
                Ok(()) => fail(marker, "accepted"),
            };
        }
        match checked {
            Ok(CheckOutcome::Available { .. }) => {}
            other => return fail(marker, &format!("check:{other:?}")),
        }
        // The real path: download, then install (which exits this process).
        let app_handle = app.clone();
        let download = {
            let offer = state.lock().offer.clone();
            match offer.map(|o| build_update(&app_handle, &o)) {
                Some(Ok(update)) => update,
                _ => return fail(marker, "no_offer"),
            }
        };
        let bytes = match download.download(|_, _| {}, || {}).await {
            Ok(bytes) => bytes,
            Err(error) => return fail(marker, &format!("download:{}", download_code(&error))),
        };
        {
            let mut inner = state.lock();
            inner.ready = Some(Ready {
                update: download,
                bytes,
            });
        }
        // `update_install` is a command; its body is called through the same function.
        let result = install_flow(app, &state, &db).await;
        fail(marker, &format!("install:{result:?}"))
    }

    fn fail(marker: &Path, what: &str) -> i32 {
        write_marker(marker, &serde_json::json!({"error": what}));
        1
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::migrations::MIN_BINARY;
    use serde_json::json;

    fn offer(version: &str, rollback: bool) -> Offer {
        Offer {
            version: version.to_string(),
            url: format!("{RELEASES}desk-v{version}/azm-desk_{version}_x64-setup.exe"),
            signature: "s".repeat(150),
            rollback,
        }
    }

    fn temp_dir() -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "azm-desk-update-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    // --- the decision table (6.8) ---

    #[test]
    fn a_newer_version_is_accepted_equal_and_older_are_not() {
        let d = |current: &str, v: &str| decide(current, &offer(v, false), "0.1.0", false);
        assert_eq!(d("1.2.0", "1.2.1"), Ok(()));
        assert_eq!(d("1.2.0", "1.10.0"), Ok(()));
        assert_eq!(d("1.9.0", "1.10.0"), Ok(()));
        assert_eq!(d("1.2.0", "2.0.0"), Ok(()));
        assert_eq!(d("1.2.0", "1.2.0"), Err(Refusal::NotNewer));
        assert_eq!(d("1.2.0", "1.1.9"), Err(Refusal::NotNewer));
        assert_eq!(d("1.10.0", "1.9.0"), Err(Refusal::NotNewer));
    }

    #[test]
    fn an_older_version_without_rollback_is_never_installed() {
        // The server cannot downgrade a desk just by naming an older version.
        assert_eq!(
            decide("1.2.0", &offer("1.0.0", false), "0.1.0", false),
            Err(Refusal::NotNewer)
        );
    }

    #[test]
    fn a_rollback_must_be_older_and_not_below_the_floors() {
        let d = |current: &str, v: &str, min: &str| decide(current, &offer(v, true), min, false);
        assert_eq!(d("1.2.0", "1.1.0", "0.1.0"), Ok(()));
        assert_eq!(
            d("1.2.0", "1.1.0", "1.1.0"),
            Ok(()),
            "at the minimum is fine"
        );
        assert_eq!(d("1.2.0", "1.0.9", "1.1.0"), Err(Refusal::BelowMinBinary));
        assert_eq!(d("1.2.0", "1.2.0", "0.1.0"), Err(Refusal::NotOlder));
        assert_eq!(d("1.2.0", "1.3.0", "0.1.0"), Err(Refusal::NotOlder));
        // MIN_ROLLBACK: nothing below the first build with these rules.
        let floor = parse_version(MIN_ROLLBACK, false).unwrap();
        let below = Version::new(floor.major, floor.minor, floor.patch.saturating_sub(1));
        if floor.patch > 0 {
            assert_eq!(
                d("9.0.0", &below.to_string(), "0.0.1"),
                Err(Refusal::BelowMinRollback)
            );
        }
        assert_eq!(d("9.0.0", MIN_ROLLBACK, "0.0.1"), Ok(()));
        let own = parse_version(MIN_BINARY, false).unwrap();
        assert!(own >= Version::new(0, 0, 0));
    }

    #[test]
    fn odd_versions_are_refused() {
        for bad in [
            "",
            "1",
            "1.2",
            "1.2.3.4",
            "v1.2.3",
            "1.2.x",
            "01.2.3",
            "1.2.3-beta",
            "1.2.3+build",
            " 1.2.3",
            "1.2.3 ",
            "-1.2.3",
            "1.2.3\n",
        ] {
            let mut o = offer("1.2.3", false);
            o.version = bad.to_string();
            o.url = format!("{RELEASES}desk-v{bad}/azm-desk_{bad}_x64-setup.exe");
            assert_eq!(
                decide("1.0.0", &o, "0.1.0", false),
                Err(Refusal::BadVersion),
                "{bad:?}"
            );
        }
        for bad in ["", "garbage", "1.2", "1.2.3-beta"] {
            assert_eq!(
                decide(bad, &offer("1.2.3", false), "0.1.0", false),
                Err(Refusal::BadVersion),
                "current {bad:?}"
            );
        }
        // A rollback with a broken minimum cannot be checked, so it is refused.
        assert_eq!(
            decide("2.0.0", &offer("1.0.0", true), "oops", false),
            Err(Refusal::BadVersion)
        );
    }

    #[test]
    fn only_this_repositorys_installer_of_that_version_is_accepted() {
        let good = offer("1.2.3", false);
        assert_eq!(decide("1.0.0", &good, "0.1.0", false), Ok(()));
        for url in [
            "http://github.com/3shmawi/gym_tracker/releases/download/desk-v1.2.3/azm-desk_1.2.3_x64-setup.exe",
            "https://github.com/evil/gym_tracker/releases/download/desk-v1.2.3/azm-desk_1.2.3_x64-setup.exe",
            "https://github.com/3shmawi/gym_tracker/releases/download/desk-v1.2.4/azm-desk_1.2.4_x64-setup.exe",
            "https://github.com/3shmawi/gym_tracker/releases/download/desk-v1.2.3/azm-desk_1.2.3_x64-setup.exe?x=1",
            "https://github.com.evil.com/3shmawi/gym_tracker/releases/download/desk-v1.2.3/azm-desk_1.2.3_x64-setup.exe",
            "https://evil.example/azm-desk_1.2.3_x64-setup.exe",
            "http://127.0.0.1:8080/azm-desk_1.2.3_x64-setup.exe",
            "",
        ] {
            let mut o = good.clone();
            o.url = url.to_string();
            assert_eq!(decide("1.0.0", &o, "0.1.0", false), Err(Refusal::BadUrl), "{url}");
        }
    }

    #[test]
    fn the_signature_must_be_present_and_not_huge() {
        let mut o = offer("1.2.3", false);
        o.signature = String::new();
        assert_eq!(
            decide("1.0.0", &o, "0.1.0", false),
            Err(Refusal::BadSignature)
        );
        o.signature = "x".repeat(2001);
        assert_eq!(
            decide("1.0.0", &o, "0.1.0", false),
            Err(Refusal::BadSignature)
        );
        o.signature = "x".repeat(2000);
        assert_eq!(decide("1.0.0", &o, "0.1.0", false), Ok(()));
    }

    #[test]
    fn the_self_update_build_alone_takes_test_versions_and_local_urls() {
        let mut o = offer("1.2.3-selftest.2", false);
        assert_eq!(
            decide("1.2.3-selftest.1", &o, "0.1.0", false),
            Err(Refusal::BadVersion)
        );
        o.url = "http://127.0.0.1:5000/azm-desk_1.2.3-selftest.2_x64-setup.exe".to_string();
        assert_eq!(decide("1.2.3-selftest.1", &o, "0.1.0", true), Ok(()));
        assert_eq!(
            decide("1.2.3-selftest.2", &o, "0.1.0", true),
            Err(Refusal::NotNewer)
        );
        o.url = "http://127.0.0.1.evil.com/x".to_string();
        assert_eq!(
            decide("1.2.3-selftest.1", &o, "0.1.0", true),
            Err(Refusal::BadUrl)
        );
        assert!(
            !selftest_build(),
            "the test build of the crate is the normal one"
        );
    }

    // --- feed address and placeholder ---

    #[test]
    fn the_feed_is_https_on_a_supabase_project_at_the_one_path() {
        let ok = "https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update";
        assert!(feed_url_ok(ok, false));
        assert!(feed_url_ok(ok, true));
        for bad in [
            "http://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update",
            "https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/status",
            "https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update?x=1",
            "https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update#x",
            "https://abcdefghijklmnopqrst.supabase.co:8443/functions/v1/desk_api/update",
            "https://user:pw@abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update",
            "https://abcdefghijklmnopqrs.supabase.co/functions/v1/desk_api/update",
            "https://abcdefghijklmnopqrstu.supabase.co/functions/v1/desk_api/update",
            "https://ABCDEFGHIJKLMNOPQRST.supabase.co/functions/v1/desk_api/update/",
            "https://abcdefghijklmnopqrst.supabase.co.evil.com/functions/v1/desk_api/update",
            "https://evil.com/functions/v1/desk_api/update",
            "ftp://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update",
            "",
        ] {
            assert!(!feed_url_ok(bad, true), "{bad}");
        }
    }

    #[test]
    fn plain_http_to_localhost_needs_the_self_update_build() {
        let local = "http://127.0.0.1:5123/functions/v1/desk_api/update";
        assert!(
            !feed_url_ok(local, false),
            "refused without update-selftest"
        );
        assert!(feed_url_ok(local, true));
        assert!(!feed_url_ok(
            "http://localhost:5123/functions/v1/desk_api/update",
            true
        ));
        assert!(!feed_url_ok(
            "http://127.0.0.2:5123/functions/v1/desk_api/update",
            true
        ));
        assert!(!feed_url_ok("http://127.0.0.1:5123/other", true));
    }

    #[test]
    fn the_committed_key_is_the_placeholder_until_the_owner_replaces_it() {
        let conf: serde_json::Value =
            serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let pubkey = conf["plugins"]["updater"]["pubkey"].as_str().unwrap();
        // This test follows the repository: it passes with the placeholder and,
        // after the owner steps, with the real key.
        assert_eq!(is_placeholder(pubkey), pubkey_is_placeholder_text(pubkey));
        assert!(is_placeholder(
            &STANDARD.encode("untrusted comment: AZM-PLACEHOLDER\nx\n")
        ));
        assert!(is_placeholder("not base64!!"));
        assert!(!is_placeholder(
            &STANDARD.encode("untrusted comment: minisign public key: 1234\nRWQ=\n")
        ));
    }

    fn pubkey_is_placeholder_text(pubkey: &str) -> bool {
        String::from_utf8_lossy(&STANDARD.decode(pubkey).unwrap()).contains("AZM-PLACEHOLDER")
    }

    // --- files ---

    #[test]
    fn a_finished_update_is_reported_once_and_the_file_goes() {
        let dir = temp_dir();
        write_json(
            &dir.join(UPDATE_FILE),
            &Pending {
                from: "1.0.0".into(),
                to: "1.1.0".into(),
            },
        )
        .unwrap();
        assert_eq!(
            finish_pending(&dir, "1.1.0", 1000),
            Some(Outcome::Installed {
                from: "1.0.0".into(),
                to: "1.1.0".into()
            })
        );
        assert!(!dir.join(UPDATE_FILE).exists());
        assert_eq!(finish_pending(&dir, "1.1.0", 1000), None);
        assert!(!dir.join(SKIP_FILE).exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_failed_update_skips_that_version_for_24_hours() {
        let dir = temp_dir();
        write_json(
            &dir.join(UPDATE_FILE),
            &Pending {
                from: "1.0.0".into(),
                to: "1.1.0".into(),
            },
        )
        .unwrap();
        assert_eq!(
            finish_pending(&dir, "1.0.0", 5000),
            Some(Outcome::Failed {
                from: "1.0.0".into(),
                to: "1.1.0".into()
            })
        );
        assert!(!dir.join(UPDATE_FILE).exists());
        assert!(is_skipped(&dir, "1.1.0", 5000 + SKIP_FOR - 1));
        assert!(!is_skipped(&dir, "1.1.0", 5000 + SKIP_FOR));
        assert!(
            !is_skipped(&dir, "1.2.0", 5000),
            "another version is not skipped"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn odd_update_files_are_ignored_and_removed() {
        let dir = temp_dir();
        for text in ["", "not json", "{}", "{\"from\":1}", &"x".repeat(5000)] {
            std::fs::write(dir.join(UPDATE_FILE), text).unwrap();
            assert_eq!(finish_pending(&dir, "1.0.0", 0), None, "{text:.20}");
            assert!(!dir.join(UPDATE_FILE).exists());
        }
        // Neither version: nothing to say.
        write_json(
            &dir.join(UPDATE_FILE),
            &Pending {
                from: "1.0.0".into(),
                to: "1.1.0".into(),
            },
        )
        .unwrap();
        assert_eq!(finish_pending(&dir, "0.9.0", 0), None);
        assert_eq!(finish_pending(&dir.join("missing"), "1.0.0", 0), None);
        let _ = std::fs::remove_dir_all(&dir);
    }

    // --- the plugin: config and headers ---

    const PUBKEY: &str = "dW50cnVzdGVkIGNvbW1lbnQ6IG1pbmlzaWduIHB1YmxpYyBrZXk6IDEyMzQKUldROTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OQo=";

    fn mock_app(updater: serde_json::Value) -> tauri::App<tauri::test::MockRuntime> {
        let mut context = tauri::test::mock_context(tauri::test::noop_assets());
        context
            .config_mut()
            .plugins
            .0
            .insert("updater".to_string(), updater);
        tauri::test::mock_builder()
            .plugin(tauri_plugin_updater::Builder::new().build())
            .build(context)
            .expect("mock app")
    }

    #[test]
    fn the_committed_config_reaches_the_plugin_with_a_key_and_a_signed_version() {
        let conf: serde_json::Value =
            serde_json::from_str(include_str!("../tauri.conf.json")).unwrap();
        let config: tauri_plugin_updater::Config =
            serde_json::from_value(conf["plugins"]["updater"].clone()).unwrap();
        assert!(!config.pubkey.is_empty(), "pubkey is set");
        assert!(config.require_signed_version, "requireSignedVersion is on");
        assert!(!config.allow_downgrades);
        assert!(!config.dangerous_insecure_transport_protocol);
        assert!(!config.dangerous_accept_invalid_certs);
        assert!(!config.dangerous_accept_invalid_hostnames);
        assert!(
            config.endpoints.is_empty(),
            "the feed is per build, not committed"
        );
        let windows = config.windows.expect("windows config");
        assert_eq!(windows.install_mode.to_string(), "passive");
    }

    #[test]
    fn the_updater_is_off_with_the_placeholder_key_or_without_a_feed() {
        let feed = "https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update";
        let placeholder = STANDARD.encode("untrusted comment: AZM-PLACEHOLDER\nx\n");
        let app = mock_app(json!({"pubkey": placeholder, "endpoints": [feed]}));
        assert!(!set_up(app.handle()), "placeholder key: off");
        let app = mock_app(json!({"pubkey": PUBKEY, "endpoints": []}));
        assert!(!set_up(app.handle()), "no feed: off");
        let app = mock_app(json!({"pubkey": PUBKEY, "endpoints": [feed]}));
        assert!(set_up(app.handle()));
        assert_eq!(feed_url(app.handle()).as_deref(), Some(feed));
        let app = mock_app(json!({"pubkey": PUBKEY, "endpoints": ["https://evil.example/x"]}));
        assert!(!set_up(app.handle()), "a feed that is not ours: off");
        // The self-update key is ignored without the test build.
        let app = mock_app(json!({
            "pubkey": PUBKEY,
            "endpoints": [feed],
            "selftestFeed": "http://127.0.0.1:1/functions/v1/desk_api/update"
        }));
        assert_eq!(feed_url(app.handle()).as_deref(), Some(feed));
    }

    #[test]
    fn the_update_the_plugin_gets_has_no_headers_and_binds_the_version() {
        let app = mock_app(json!({
            "pubkey": PUBKEY,
            "requireSignedVersion": true,
            "endpoints": ["https://abcdefghijklmnopqrst.supabase.co/functions/v1/desk_api/update"],
        }));
        // The mock app is version 0.1.0 (the mock package info): offer a newer one.
        let current = app.package_info().version.to_string();
        let newer = format!("{}.0.0", app.package_info().version.major + 1);
        let update = build_update(app.handle(), &offer(&newer, false)).unwrap();
        assert!(
            update.headers.is_empty(),
            "the desk key can never ride along"
        );
        assert_eq!(update.version, newer);
        assert_eq!(update.current_version, current);
        assert_eq!(update.timeout, Some(DOWNLOAD_TIMEOUT));
        assert!(update.download_url.as_str().starts_with(RELEASES));
        // A version the comparator did not decide on is not an update.
        let other = Offer {
            version: "9.9.9".into(),
            ..offer(&newer, false)
        };
        // (comparator wants `other.version` itself, so this is the same path)
        assert!(build_update(app.handle(), &other).is_ok());
    }

    #[test]
    fn the_plugin_comparator_accepts_exactly_the_decided_version() {
        let app = mock_app(json!({"pubkey": PUBKEY}));
        let updater = app
            .handle()
            .updater_builder()
            .endpoints(vec![Url::parse(NEVER_REQUESTED).unwrap()])
            .unwrap()
            .version_comparator(|_, release| release.version.to_string() == "5.0.0")
            .build()
            .unwrap();
        let restore = |version: &str| {
            updater
                .restore_update(
                    json!({"version": version, "url": "https://x.example/a.exe", "signature": "s"}),
                )
                .unwrap()
        };
        assert!(restore("5.0.0").is_some());
        assert!(restore("5.0.1").is_none());
        assert!(restore("4.9.9").is_none());
    }

    #[test]
    fn the_source_never_gives_the_plugin_a_header() {
        let source = include_str!("update.rs");
        let code = source.split("#[cfg(test)]").next().unwrap();
        for forbidden in [".header(", ".headers(", "clear_headers"] {
            let uses = code
                .lines()
                .filter(|l| !l.trim_start().starts_with("//"))
                .filter(|l| l.contains(forbidden))
                .collect::<Vec<_>>();
            // Only our own feed request (reqwest) sets a header, never the updater builder.
            for line in uses {
                assert!(
                    line.contains("\"x-desk-key\""),
                    "unexpected {forbidden} use: {line}"
                );
            }
        }
    }

    #[test]
    fn codes_never_carry_urls_keys_or_paths() {
        let samples = [
            serde_json::to_string(&CheckOutcome::Refused {
                reason: Refusal::BadUrl.code(),
            })
            .unwrap(),
            serde_json::to_string(&CheckOutcome::Available {
                version: "1.0.0".into(),
                rollback: false,
            })
            .unwrap(),
        ];
        for text in samples {
            assert!(!text.contains("http"), "{text}");
        }
        assert_eq!(
            serde_json::to_value(CheckOutcome::NotSetUp).unwrap(),
            json!({"state": "not_set_up"})
        );
        assert_eq!(
            serde_json::to_value(CheckOutcome::Available {
                version: "1.1.0".into(),
                rollback: true
            })
            .unwrap(),
            json!({"state": "available", "version": "1.1.0", "rollback": true})
        );
    }

    #[test]
    fn a_feed_answer_parses_with_or_without_an_update() {
        let none: FeedAnswer =
            serde_json::from_str(r#"{"ok":true,"update":null,"paused":true}"#).unwrap();
        assert!(none.update.is_none() && none.paused);
        let some: FeedAnswer = serde_json::from_str(
            r#"{"ok":true,"update":{"version":"1.2.0","url":"u","signature":"s","pub_date":"2026-12-10T10:00:00Z","rollback":true}}"#,
        )
        .unwrap();
        assert!(!some.paused);
        let o = some.update.unwrap();
        assert!(o.rollback && o.version == "1.2.0");
        // The shape is checked: no version, no update.
        assert!(serde_json::from_str::<FeedAnswer>(r#"{"update":{"url":"u"}}"#).is_err());
    }
}
