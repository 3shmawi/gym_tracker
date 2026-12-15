//! Snapshots and local copies (docs/designs/gym_desk.md §6.7).
//!
//! One file format (`.azmbak`) serves both the cloud snapshot and the daily
//! local copy:
//!
//! ```text
//! magic       8 bytes   "AZMDESK\0"
//! version     1 byte    1
//! key_id_len  1 byte    1..=64
//! key_id      UTF-8     the server's key_id of the key that sealed the file
//! nonce       24 bytes  random, per file
//! ciphertext            XChaCha20-Poly1305(key, nonce, zstd(sqlite bytes),
//!                       aad = every header byte before the ciphertext)
//! ```
//!
//! The keys never leave Rust: the commands below read the keyring from the
//! credential store (`secrets.rs`) themselves, and the webview only ever gets
//! the sealed bytes or short result structs. Errors are short codes: no
//! paths, no key material, no row data.
//!
//! The backup keyring is the `backup_keys` secret: a JSON array
//! `[{key_id, key}]` with `key` base64 of 32 random bytes, **oldest first**
//! (the server's `desk_keyring`, kept as `pair`/`status` return it). The wire
//! format has no `current` flag, so the **current** key is the last element:
//! the server rotates by adding a newer key, and orders by `created_at`.

use crate::db::Db;
use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions};
use sqlx::SqlitePool;
use std::io::Read as _;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::Manager;

const MAGIC: &[u8; 8] = b"AZMDESK\0";
const VERSION: u8 = 1;
const NONCE_LEN: usize = 24;
const TAG_LEN: usize = 16;
const MAX_KEY_ID_LEN: usize = 64;
const ZSTD_LEVEL: i32 = 10;
/// The most a file may decompress to (a decompression bomb stops here).
pub const MAX_PLAIN_BYTES: u64 = 512 * 1024 * 1024;
/// Local copies kept per folder.
pub const KEEP_LOCAL: usize = 7;
/// Pre-update copies kept (their own folder, their own count).
pub const KEEP_PRE_UPDATE: usize = 3;
/// Pre-update copies live in `backups/pre-update/` (docs/designs/desk_releases.md 6.11).
pub const PRE_UPDATE_DIR: &str = "pre-update";

/// A local copy's file name: `^\d{13}\.azmbak$` (a millisecond timestamp).
/// This is the only thing the webview may name; see [`valid_name`].
pub const NAME_PATTERN: &str = r"^\d{13}\.azmbak$";
const EXT: &str = ".azmbak";
/// A pre-update copy's note: the version it was made for, as plain text.
const UPDATE_EXT: &str = ".update";
/// A copy's photos sit next to it as `<name>.photos` (sealed like the copy).
const PHOTOS_EXT: &str = ".photos";

// ---------------------------------------------------------------------------
// Keyring

/// The gym's backup keys, as stored in the `backup_keys` secret.
pub struct Keyring {
    keys: Vec<(String, [u8; 32])>,
}

impl std::fmt::Debug for Keyring {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "Keyring({} keys)", self.keys.len())
    }
}

#[derive(Deserialize)]
struct WireKey {
    key_id: String,
    key: String,
}

impl Keyring {
    /// Parses the secret's JSON. Errors are `bad_keys`, never the text.
    pub fn parse(json: &str) -> Result<Self, String> {
        let wire: Vec<WireKey> = serde_json::from_str(json).map_err(|_| "bad_keys".to_string())?;
        let mut keys = Vec::with_capacity(wire.len());
        for item in wire {
            if item.key_id.is_empty() || item.key_id.len() > MAX_KEY_ID_LEN {
                return Err("bad_keys".to_string());
            }
            let raw = STANDARD
                .decode(item.key.trim())
                .map_err(|_| "bad_keys".to_string())?;
            let key: [u8; 32] = raw.try_into().map_err(|_| "bad_keys".to_string())?;
            keys.push((item.key_id, key));
        }
        Ok(Self { keys })
    }

    /// Builds a keyring from `(key_id, key)` pairs, oldest first.
    pub fn from_pairs(pairs: Vec<(String, [u8; 32])>) -> Self {
        Self { keys: pairs }
    }

    /// The key new files are sealed with: the last one.
    pub fn current(&self) -> Option<(&str, &[u8; 32])> {
        self.keys.last().map(|(id, key)| (id.as_str(), key))
    }

    fn get(&self, key_id: &str) -> Option<&[u8; 32]> {
        self.keys
            .iter()
            .find(|(id, _)| id == key_id)
            .map(|(_, key)| key)
    }

    /// Reads the keyring from the credential store.
    pub fn from_store() -> Result<Self, String> {
        let text = crate::secrets::get("backup_keys")?.ok_or_else(|| "no_keys".to_string())?;
        Self::parse(&text)
    }
}

// ---------------------------------------------------------------------------
// Seal and open

/// zstd + XChaCha20-Poly1305 with a header that is authenticated (`aad`).
pub fn seal(db_bytes: &[u8], key_id: &str, key: &[u8; 32]) -> Result<Vec<u8>, String> {
    if key_id.is_empty() || key_id.len() > MAX_KEY_ID_LEN {
        return Err("bad_key_id".to_string());
    }
    if db_bytes.len() as u64 > MAX_PLAIN_BYTES {
        return Err("too_large".to_string());
    }
    let compressed = zstd::bulk::compress(db_bytes, ZSTD_LEVEL).map_err(|_| "compress")?;
    let mut nonce = [0_u8; NONCE_LEN];
    getrandom::fill(&mut nonce).map_err(|_| "random".to_string())?;
    let mut out = Vec::with_capacity(10 + key_id.len() + NONCE_LEN + compressed.len() + TAG_LEN);
    out.extend_from_slice(MAGIC);
    out.push(VERSION);
    out.push(u8::try_from(key_id.len()).map_err(|_| "bad_key_id")?);
    out.extend_from_slice(key_id.as_bytes());
    out.extend_from_slice(&nonce);
    let aad = out.clone();
    let cipher = XChaCha20Poly1305::new_from_slice(key).map_err(|_| "encrypt".to_string())?;
    let ciphertext = cipher
        .encrypt(
            &XNonce::try_from(&nonce[..]).map_err(|_| "encrypt".to_string())?,
            Payload {
                msg: &compressed,
                aad: &aad,
            },
        )
        .map_err(|_| "encrypt".to_string())?;
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

/// Opens a sealed file with the key its header names. Errors: `bad_format`,
/// `unknown_key`, `decrypt_failed`, `too_large`.
pub fn open(file: &[u8], keys: &Keyring) -> Result<Vec<u8>, String> {
    open_with_limit(file, keys, MAX_PLAIN_BYTES)
}

fn open_with_limit(file: &[u8], keys: &Keyring, limit: u64) -> Result<Vec<u8>, String> {
    let bad = || "bad_format".to_string();
    if file.len() < 10 || &file[..8] != MAGIC || file[8] != VERSION {
        return Err(bad());
    }
    let id_len = usize::from(file[9]);
    if id_len == 0 || id_len > MAX_KEY_ID_LEN {
        return Err(bad());
    }
    let header_len = 10 + id_len + NONCE_LEN;
    if file.len() < header_len + TAG_LEN {
        return Err(bad());
    }
    let key_id = std::str::from_utf8(&file[10..10 + id_len]).map_err(|_| bad())?;
    let key = keys.get(key_id).ok_or_else(|| "unknown_key".to_string())?;
    let (header, ciphertext) = file.split_at(header_len);
    let nonce = XNonce::try_from(&header[10 + id_len..]).map_err(|_| bad())?;
    let cipher = XChaCha20Poly1305::new_from_slice(key).map_err(|_| "decrypt_failed")?;
    let compressed = cipher
        .decrypt(
            &nonce,
            Payload {
                msg: ciphertext,
                aad: header,
            },
        )
        .map_err(|_| "decrypt_failed".to_string())?;
    let decoder = zstd::stream::read::Decoder::new(&compressed[..]).map_err(|_| bad())?;
    let mut out = Vec::new();
    decoder
        .take(limit + 1)
        .read_to_end(&mut out)
        .map_err(|_| bad())?;
    if out.len() as u64 > limit {
        return Err("too_large".to_string());
    }
    Ok(out)
}

// ---------------------------------------------------------------------------
// Names and folders

/// True for `^\d{13}\.azmbak$` and nothing else: no separators, no dots.
pub fn valid_name(name: &str) -> bool {
    match name.strip_suffix(EXT) {
        Some(stem) => stem.len() == 13 && stem.bytes().all(|b| b.is_ascii_digit()),
        None => false,
    }
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(i64::MAX))
}

fn io(_: std::io::Error) -> String {
    "io".to_string()
}

/// Which local copy a command means. The webview names the kind, never a path.
#[derive(Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum CopyKind {
    /// The daily copy (and the optional extra folder), the newest 7.
    #[default]
    Daily,
    /// Made right before an update installs: `backups/pre-update/`, the newest 3.
    PreUpdate,
}

impl CopyKind {
    pub fn keep(self) -> usize {
        match self {
            Self::Daily => KEEP_LOCAL,
            Self::PreUpdate => KEEP_PRE_UPDATE,
        }
    }

    /// The folder of this kind under `backups`.
    pub fn dir(self, backups: &Path) -> PathBuf {
        match self {
            Self::Daily => backups.to_path_buf(),
            Self::PreUpdate => backups.join(PRE_UPDATE_DIR),
        }
    }
}

/// A local copy on disk.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct LocalCopy {
    pub name: String,
    pub at: i64,
    pub bytes: u64,
    /// Pre-update copies: the version the update was going to install.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub update_to: Option<String>,
}

/// `X.Y.Z` (digits only, at most 32 characters): the one text a copy's note may hold.
fn plain_version(text: &str) -> bool {
    text.len() <= 32
        && text.split('.').count() == 3
        && text
            .split('.')
            .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()))
}

/// Notes which update a pre-update copy was made for (shown as "Before update X.Y.Z").
pub fn note_update(dir: &Path, name: &str, version: &str) {
    if valid_name(name) && plain_version(version) {
        let _ = std::fs::write(dir.join(format!("{name}{UPDATE_EXT}")), version);
    }
}

fn read_note(dir: &Path, name: &str) -> Option<String> {
    let text = std::fs::read_to_string(dir.join(format!("{name}{UPDATE_EXT}"))).ok()?;
    plain_version(text.trim()).then(|| text.trim().to_string())
}

/// The copies in `dir` (only well-named files), newest first.
pub fn list_copies(dir: &Path) -> Vec<LocalCopy> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out: Vec<LocalCopy> = entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            if !valid_name(&name) {
                return None;
            }
            let meta = entry.metadata().ok()?;
            if !meta.is_file() {
                return None;
            }
            let at = name.strip_suffix(EXT)?.parse::<i64>().ok()?;
            let update_to = read_note(dir, &name);
            Some(LocalCopy {
                name,
                at,
                bytes: meta.len(),
                update_to,
            })
        })
        .collect();
    out.sort_by(|a, b| b.name.cmp(&a.name));
    out
}

/// Keeps the newest `keep` copies in `dir`; other files are never touched.
pub fn prune_copies(dir: &Path, keep: usize) {
    for old in list_copies(dir).into_iter().skip(keep) {
        let _ = std::fs::remove_file(dir.join(photos_name(&old.name)));
        let _ = std::fs::remove_file(dir.join(format!("{}{UPDATE_EXT}", old.name)));
        let _ = std::fs::remove_file(dir.join(old.name));
    }
}

/// The photos file that goes with the copy `name`.
fn photos_name(name: &str) -> String {
    format!("{name}{PHOTOS_EXT}")
}

fn write_file(dir: &Path, name: &str, bytes: &[u8]) -> Result<(), String> {
    std::fs::create_dir_all(dir).map_err(io)?;
    let part = dir.join(format!("{name}.part"));
    let result = std::fs::write(&part, bytes)
        .and_then(|()| std::fs::rename(&part, dir.join(name)))
        .map_err(io);
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    result
}

// ---------------------------------------------------------------------------
// Meta helpers (on a standalone connection)

async fn meta_get(pool: &SqlitePool, key: &str) -> Result<Option<String>, String> {
    sqlx::query_scalar("SELECT value FROM desk_meta WHERE key = ?")
        .bind(key)
        .fetch_optional(pool)
        .await
        .map_err(|_| "db_error".to_string())
}

async fn meta_int(pool: &SqlitePool, key: &str) -> Result<i64, String> {
    Ok(meta_get(pool, key)
        .await?
        .and_then(|v| v.parse::<i64>().ok())
        .filter(|v| *v >= 0)
        .unwrap_or(0))
}

async fn meta_set(pool: &SqlitePool, key: &str, value: &str) -> Result<(), String> {
    sqlx::query(
        "INSERT INTO desk_meta (key, value) VALUES (?, ?) \
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
    )
    .bind(key)
    .bind(value)
    .execute(pool)
    .await
    .map(|_| ())
    .map_err(|_| "db_error".to_string())
}

async fn meta_delete(pool: &SqlitePool, key: &str) -> Result<(), String> {
    sqlx::query("DELETE FROM desk_meta WHERE key = ?")
        .bind(key)
        .execute(pool)
        .await
        .map(|_| ())
        .map_err(|_| "db_error".to_string())
}

/// A short-lived connection to a temp file: rollback journal (no `-wal`
/// side files, so the file is whole once the pool is closed).
async fn open_plain(path: &Path) -> Result<SqlitePool, String> {
    let options = SqliteConnectOptions::new()
        .filename(path)
        .create_if_missing(false)
        .journal_mode(SqliteJournalMode::Delete)
        .busy_timeout(Duration::from_secs(5));
    SqlitePoolOptions::new()
        .max_connections(1)
        .connect_with(options)
        .await
        .map_err(|_| "open".to_string())
}

fn remove_db_files(path: &Path) {
    let _ = std::fs::remove_file(path);
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut name = path.as_os_str().to_os_string();
        name.push(suffix);
        let _ = std::fs::remove_file(PathBuf::from(name));
    }
}

fn tmp_dir(db: &Db) -> PathBuf {
    db.dir().join("tmp")
}

/// Removes temp files a crash left behind (called once at start).
pub fn clean_tmp(dir: &Path) {
    let _ = std::fs::remove_dir_all(dir.join("tmp"));
}

// ---------------------------------------------------------------------------
// Making a copy

/// What a copy holds (no secrets, no row data).
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct CopyInfo {
    pub key_id: String,
    pub snapshot_seq: i64,
    pub snapshot_pulled_through: i64,
    pub at: i64,
    pub bytes: u64,
}

static COUNTER: AtomicU64 = AtomicU64::new(0);

/// `VACUUM INTO` a temp file, write the snapshot meta into the COPY (never
/// into the live database), seal it with the current key. The temp file is
/// deleted on every path.
pub async fn make_copy(db: &Db, keys: &Keyring) -> Result<(Vec<u8>, CopyInfo), String> {
    let (key_id, key) = keys.current().ok_or_else(|| "no_keys".to_string())?;
    let dir = tmp_dir(db);
    std::fs::create_dir_all(&dir).map_err(io)?;
    let at = now_ms();
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp = dir.join(format!("copy-{at}-{n}.db"));
    let result = copy_inner(db, &tmp, at, key_id, key).await;
    remove_db_files(&tmp);
    result
}

async fn copy_inner(
    db: &Db,
    tmp: &Path,
    at: i64,
    key_id: &str,
    key: &[u8; 32],
) -> Result<(Vec<u8>, CopyInfo), String> {
    remove_db_files(tmp);
    let target = tmp.to_str().ok_or_else(|| "io".to_string())?;
    sqlx::query("VACUUM INTO ?")
        .bind(target)
        .execute(&db.pool())
        .await
        .map_err(|_| "db_error".to_string())?;
    let copy = open_plain(tmp).await?;
    let stamped = async {
        let seq = meta_int(&copy, "chain_seq").await?;
        let pulled = meta_int(&copy, "pulled_through").await?;
        meta_set(&copy, "snapshot_seq", &seq.to_string()).await?;
        meta_set(&copy, "snapshot_pulled_through", &pulled.to_string()).await?;
        meta_set(&copy, "snapshot_at", &at.to_string()).await?;
        meta_delete(&copy, "local_restore").await?;
        meta_delete(&copy, "restore_step").await?;
        Ok::<_, String>((seq, pulled))
    }
    .await;
    copy.close().await;
    let (seq, pulled) = stamped?;
    let bytes = std::fs::read(tmp).map_err(io)?;
    let sealed = seal(&bytes, key_id, key)?;
    let info = CopyInfo {
        key_id: key_id.to_string(),
        snapshot_seq: seq,
        snapshot_pulled_through: pulled,
        at,
        bytes: sealed.len() as u64,
    };
    Ok((sealed, info))
}

// ---------------------------------------------------------------------------
// Local copies

/// The result of `backup_local_make`.
#[derive(Serialize, Clone, Debug)]
pub struct LocalMade {
    #[serde(flatten)]
    pub info: CopyInfo,
    pub name: String,
    pub extra_failed: bool,
}

/// Writes a copy into the folder of its kind under `backups` and prunes it
/// (7 daily, 3 pre-update, each on their own). A daily copy also goes to the
/// optional extra folder; a failing extra folder is reported, not an error.
/// A pre-update copy never goes to the extra folder.
pub async fn make_local(
    db: &Db,
    keys: &Keyring,
    backups: &Path,
    kind: CopyKind,
) -> Result<LocalMade, String> {
    let backups = kind.dir(backups);
    let backups = backups.as_path();
    let (sealed, info) = make_copy(db, keys).await?;
    let name = format!("{:013}{EXT}", info.at);
    let (key_id, key) = keys.current().ok_or_else(|| "no_keys".to_string())?;
    let photos = seal(&crate::photo::pack(db.dir()), key_id, key)?;
    let photos_file = photos_name(&name);
    write_file(backups, &name, &sealed)?;
    write_file(backups, &photos_file, &photos)?;
    prune_copies(backups, kind.keep());
    let mut extra_failed = false;
    let extra = match kind {
        CopyKind::Daily => meta_get(&db.pool(), "backup_extra_dir").await?,
        CopyKind::PreUpdate => None,
    };
    if let Some(extra) = extra {
        let dir = PathBuf::from(extra);
        if dir.is_absolute()
            && dir.is_dir()
            && write_file(&dir, &name, &sealed).is_ok()
            && write_file(&dir, &photos_file, &photos).is_ok()
        {
            prune_copies(&dir, KEEP_LOCAL);
        } else {
            extra_failed = true;
        }
    }
    Ok(LocalMade {
        info,
        name,
        extra_failed,
    })
}

/// What a restore tells the webview.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct RestoreInfo {
    pub snapshot_seq: i64,
    pub snapshot_pulled_through: i64,
    pub snapshot_at: i64,
}

/// Restores the named local copy over the live database (same PC): keeps its
/// own desk id and chain, sets `local_restore`, and pulls again with
/// `include_own` from the copy's `snapshot_pulled_through`.
pub async fn restore_local(
    db: &Db,
    backups: &Path,
    name: &str,
    keys: &Keyring,
) -> Result<RestoreInfo, String> {
    if !valid_name(name) {
        return Err("bad_name".to_string());
    }
    let file = std::fs::read(backups.join(name)).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            "not_found".to_string()
        } else {
            "io".to_string()
        }
    })?;
    let plain = open(&file, keys)?;
    // The copy's photos, if there are any and they open; otherwise the current
    // photos stay and the desk downloads the missing ones.
    let photos = std::fs::read(backups.join(photos_name(name)))
        .ok()
        .and_then(|sealed| open(&sealed, keys).ok())
        .and_then(|packed| crate::photo::unpack(&packed).ok());
    let info = restore_plain(db, &plain, Mode::Local, Vec::new(), None).await?;
    if let Some(photos) = photos {
        let _ = crate::photo::replace_all(db.dir(), &photos);
    }
    Ok(info)
}

/// Restores a downloaded snapshot on a new PC: keeps this PC's identity
/// (`desk_id`, gym, name, pairing time, device name), starts a new chain
/// (the webview renumbers the unsent outbox), and pulls from the snapshot's
/// `snapshot_pulled_through` with `include_own`.
pub async fn restore_snapshot(
    db: &Db,
    sealed: &[u8],
    keys: &Keyring,
) -> Result<RestoreInfo, String> {
    let plain = open(sealed, keys)?;
    let current = db.pool();
    let mut keep = Vec::new();
    for key in IDENTITY_KEYS {
        if let Some(value) = meta_get(&current, key).await? {
            keep.push(((*key).to_string(), value));
        }
    }
    let owner = owner_pin_row(&current).await?;
    restore_plain(db, &plain, Mode::Snapshot, keep, owner).await
}

/// The owner's PIN row (hash, failed, locked_until) of a database, if any.
type OwnerRow = (String, i64, Option<i64>);

/// The current database's `owner` PIN row: the PIN the owner just set at
/// pairing wins over the one inside the snapshot.
async fn owner_pin_row(pool: &SqlitePool) -> Result<Option<OwnerRow>, String> {
    sqlx::query_as("SELECT hash, failed, locked_until FROM staff_pins WHERE staff_id = 'owner'")
        .fetch_optional(pool)
        .await
        .map_err(|_| "db_error".to_string())
}

const IDENTITY_KEYS: &[&str] = &["desk_id", "gym_id", "gym_name", "paired_at", "device_name"];

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Snapshot,
    Local,
}

async fn restore_plain(
    db: &Db,
    plain: &[u8],
    mode: Mode,
    keep: Vec<(String, String)>,
    owner: Option<OwnerRow>,
) -> Result<RestoreInfo, String> {
    let part = db.part_path();
    remove_db_files(&part);
    std::fs::write(&part, plain).map_err(io)?;
    let prepared = prepare(&part, mode, &keep, owner.as_ref()).await;
    let info = match prepared {
        Ok(info) => info,
        Err(code) => {
            remove_db_files(&part);
            return Err(code);
        }
    };
    db.swap_in(&part).await?;
    Ok(info)
}

/// Edits the restored file's meta (a standalone connection) and checks it.
async fn prepare(
    part: &Path,
    mode: Mode,
    keep: &[(String, String)],
    owner: Option<&OwnerRow>,
) -> Result<RestoreInfo, String> {
    let pool = open_plain(part)
        .await
        .map_err(|_| "bad_format".to_string())?;
    let done = async {
        let ok: Option<String> = sqlx::query_scalar("PRAGMA quick_check")
            .fetch_optional(&pool)
            .await
            .map_err(|_| "bad_format".to_string())?;
        let has_meta: i64 = sqlx::query_scalar(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'desk_meta'",
        )
        .fetch_one(&pool)
        .await
        .map_err(|_| "bad_format".to_string())?;
        if ok.as_deref() != Some("ok") || has_meta != 1 {
            return Err("bad_format".to_string());
        }
        let seq = meta_int(&pool, "snapshot_seq").await?;
        let pulled = meta_int(&pool, "snapshot_pulled_through").await?;
        let at = meta_int(&pool, "snapshot_at").await?;
        meta_set(&pool, "pulled_through", &pulled.to_string()).await?;
        meta_set(&pool, "pull_include_own", "1").await?;
        match mode {
            Mode::Snapshot => {
                for (key, value) in keep {
                    meta_set(&pool, key, value).await?;
                }
                for key in ["chain_seq", "chain_hash", "local_restore"] {
                    meta_delete(&pool, key).await?;
                }
                meta_set(&pool, "restore_step", "renumber").await?;
                if let Some((hash, failed, locked_until)) = owner {
                    // Replace the snapshot's owner PIN with this PC's. Only
                    // the columns every schema version has; `lock_level`
                    // falls back to its default (0).
                    sqlx::query("DELETE FROM staff_pins WHERE staff_id = 'owner'")
                        .execute(&pool)
                        .await
                        .map_err(|_| "bad_format".to_string())?;
                    sqlx::query(
                        "INSERT INTO staff_pins (staff_id, hash, failed, locked_until) \
                         VALUES ('owner', ?, ?, ?)",
                    )
                    .bind(hash)
                    .bind(failed)
                    .bind(locked_until)
                    .execute(&pool)
                    .await
                    .map_err(|_| "bad_format".to_string())?;
                }
            }
            Mode::Local => {
                let value = json!({"at": now_ms(), "copy_seq": seq}).to_string();
                meta_set(&pool, "local_restore", &value).await?;
            }
        }
        Ok(RestoreInfo {
            snapshot_seq: seq,
            snapshot_pulled_through: pulled,
            snapshot_at: at,
        })
    }
    .await;
    pool.close().await;
    done
}

// ---------------------------------------------------------------------------
// Tauri commands

/// The last snapshot made, waiting for `backup_take` (raw bytes cannot ride
/// in the same answer as the JSON info).
#[derive(Default)]
pub struct Held(Mutex<Option<(String, Vec<u8>)>>);

#[derive(Serialize)]
pub struct SnapshotMade {
    #[serde(flatten)]
    pub info: CopyInfo,
    pub token: String,
}

fn new_token() -> Result<String, String> {
    let mut raw = [0_u8; 16];
    getrandom::fill(&mut raw).map_err(|_| "random".to_string())?;
    Ok(raw.iter().map(|b| format!("{b:02x}")).collect())
}

#[tauri::command]
pub async fn backup_snapshot_make(
    db: tauri::State<'_, Db>,
    held: tauri::State<'_, Held>,
) -> Result<SnapshotMade, String> {
    let _open = db.enter().await?;
    let keys = Keyring::from_store()?;
    let (sealed, info) = make_copy(&db, &keys).await?;
    let token = new_token()?;
    *held.0.lock().map_err(|_| "busy".to_string())? = Some((token.clone(), sealed));
    Ok(SnapshotMade { info, token })
}

/// Hands over the bytes of the last snapshot, once.
#[tauri::command]
pub async fn backup_take(
    db: tauri::State<'_, Db>,
    held: tauri::State<'_, Held>,
    token: String,
) -> Result<tauri::ipc::Response, String> {
    let _open = db.enter().await?;
    let mut slot = held.0.lock().map_err(|_| "busy".to_string())?;
    match slot.take() {
        Some((expected, bytes)) if expected == token => Ok(tauri::ipc::Response::new(bytes)),
        other => {
            *slot = other;
            Err("not_found".to_string())
        }
    }
}

/// Body: the sealed snapshot as raw bytes (`invoke(cmd, bytes)`).
#[tauri::command]
pub async fn backup_restore_snapshot(
    request: tauri::ipc::Request<'_>,
    db: tauri::State<'_, Db>,
) -> Result<RestoreInfo, String> {
    let _open = db.enter().await?;
    let tauri::ipc::InvokeBody::Raw(sealed) = request.body() else {
        return Err("bad_format".to_string());
    };
    let keys = Keyring::from_store()?;
    restore_snapshot(&db, sealed, &keys).await
}

pub fn backups_dir<R: tauri::Runtime>(app: &tauri::AppHandle<R>) -> Result<PathBuf, String> {
    Ok(app
        .path()
        .app_local_data_dir()
        .map_err(|_| "io".to_string())?
        .join("backups"))
}

#[tauri::command]
pub async fn backup_local_make(
    app: tauri::AppHandle,
    db: tauri::State<'_, Db>,
    kind: Option<CopyKind>,
) -> Result<LocalMade, String> {
    let _open = db.enter().await?;
    let keys = Keyring::from_store()?;
    make_local(&db, &keys, &backups_dir(&app)?, kind.unwrap_or_default()).await
}

#[tauri::command]
pub async fn backup_local_list(
    app: tauri::AppHandle,
    db: tauri::State<'_, Db>,
    kind: Option<CopyKind>,
) -> Result<Vec<LocalCopy>, String> {
    let _open = db.enter().await?;
    Ok(list_copies(
        &kind.unwrap_or_default().dir(&backups_dir(&app)?),
    ))
}

/// `name` must match `^\d{13}\.azmbak$`; the webview never sends a path.
#[tauri::command]
pub async fn backup_local_restore(
    app: tauri::AppHandle,
    db: tauri::State<'_, Db>,
    name: String,
    kind: Option<CopyKind>,
) -> Result<RestoreInfo, String> {
    let _open = db.enter().await?;
    if !valid_name(&name) {
        return Err("bad_name".to_string());
    }
    let keys = Keyring::from_store()?;
    let dir = kind.unwrap_or_default().dir(&backups_dir(&app)?);
    restore_local(&db, &dir, &name, &keys).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db;
    use serde_json::Value;

    fn key(n: u8) -> [u8; 32] {
        [n; 32]
    }

    fn ring() -> Keyring {
        Keyring::from_pairs(vec![
            ("k-old".to_string(), key(1)),
            ("k-new".to_string(), key(2)),
        ])
    }

    fn temp_dir() -> PathBuf {
        static N: AtomicU64 = AtomicU64::new(0);
        let dir = std::env::temp_dir().join(format!(
            "azm-desk-backup-{}-{}-{}",
            std::process::id(),
            now_ms(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    async fn new_db(dir: &Path) -> Db {
        let path = dir.join("azm_desk.db");
        let pool = db::open(&path).await.unwrap();
        db::migrate(&pool).await.unwrap();
        Db::new(pool, path, dir.to_path_buf())
    }

    async fn put(db: &Db, key: &str, value: &str) {
        meta_set(&db.pool(), key, value).await.unwrap();
    }

    async fn get(db: &Db, key: &str) -> Option<String> {
        meta_get(&db.pool(), key).await.unwrap()
    }

    fn run<F: std::future::Future>(f: F) -> F::Output {
        tauri::async_runtime::block_on(f)
    }

    // --- format -----------------------------------------------------------

    #[test]
    fn round_trip_with_the_current_and_an_old_key() {
        let data = b"SQLite format 3\0 pretend database".repeat(100);
        let keys = ring();
        let (id, current) = keys.current().unwrap();
        assert_eq!(id, "k-new");
        let sealed = seal(&data, id, current).unwrap();
        assert_eq!(&sealed[..8], b"AZMDESK\0");
        assert_eq!(open(&sealed, &keys).unwrap(), data);
        // An old key still opens an old file (rotation keeps every key).
        let old = seal(&data, "k-old", &key(1)).unwrap();
        assert_eq!(open(&old, &keys).unwrap(), data);
        // Two seals of the same bytes differ (random nonce).
        assert_ne!(sealed, seal(&data, id, current).unwrap());
    }

    #[test]
    fn an_unknown_key_id_is_unknown_key() {
        let sealed = seal(b"x", "other", &key(2)).unwrap();
        assert_eq!(open(&sealed, &ring()).unwrap_err(), "unknown_key");
    }

    #[test]
    fn a_wrong_key_for_the_id_fails_to_decrypt() {
        let sealed = seal(b"x", "k-new", &key(9)).unwrap();
        assert_eq!(open(&sealed, &ring()).unwrap_err(), "decrypt_failed");
    }

    #[test]
    fn a_flipped_header_or_ciphertext_byte_fails_to_decrypt() {
        let sealed = seal(&[7_u8; 4000], "k-new", &key(2)).unwrap();
        let nonce_at = 10 + "k-new".len();
        for index in [nonce_at, nonce_at + 23, sealed.len() / 2, sealed.len() - 1] {
            let mut bad = sealed.clone();
            bad[index] ^= 0x01;
            assert_eq!(
                open(&bad, &ring()).unwrap_err(),
                "decrypt_failed",
                "{index}"
            );
        }
    }

    #[test]
    fn the_header_is_authenticated_as_aad() {
        // The same key under two ids: swapping the id in the header is a
        // valid lookup, but the aad no longer matches.
        let keys = Keyring::from_pairs(vec![
            ("aaaaa".to_string(), key(3)),
            ("bbbbb".to_string(), key(3)),
        ]);
        let mut sealed = seal(b"payload", "aaaaa", &key(3)).unwrap();
        assert_eq!(open(&sealed, &keys).unwrap(), b"payload");
        sealed[10..15].copy_from_slice(b"bbbbb");
        assert_eq!(open(&sealed, &keys).unwrap_err(), "decrypt_failed");
    }

    #[test]
    fn malformed_files_are_bad_format() {
        let keys = ring();
        let sealed = seal(b"data", "k-new", &key(2)).unwrap();
        let header_end = 10 + 5 + NONCE_LEN;
        let mut wrong_magic = sealed.clone();
        wrong_magic[0] = b'X';
        let mut wrong_version = sealed.clone();
        wrong_version[8] = 2;
        let mut zero_id = sealed.clone();
        zero_id[9] = 0;
        let mut long_id = sealed.clone();
        long_id[9] = 65;
        for bad in [
            Vec::new(),
            vec![0_u8; 9],
            sealed[..header_end].to_vec(),
            sealed[..header_end + TAG_LEN - 1].to_vec(),
            wrong_magic,
            wrong_version,
            zero_id,
            long_id,
        ] {
            assert_eq!(open(&bad, &keys).unwrap_err(), "bad_format");
        }
        assert_eq!(seal(b"x", "", &key(1)).unwrap_err(), "bad_key_id");
        assert_eq!(
            seal(b"x", &"k".repeat(65), &key(1)).unwrap_err(),
            "bad_key_id"
        );
    }

    #[test]
    fn a_decompression_bomb_is_too_large() {
        let keys = ring();
        let bomb = vec![0_u8; 3 * 1024 * 1024];
        let sealed = seal(&bomb, "k-new", &key(2)).unwrap();
        assert!(sealed.len() < 10_000, "zeros compress to almost nothing");
        let limit = 1024 * 1024;
        assert_eq!(
            open_with_limit(&sealed, &keys, limit).unwrap_err(),
            "too_large"
        );
        // Exactly at the limit is fine.
        let exact = seal(&vec![0_u8; 1024], "k-new", &key(2)).unwrap();
        assert_eq!(open_with_limit(&exact, &keys, 1024).unwrap().len(), 1024);
        assert_eq!(
            open_with_limit(&exact, &keys, 1023).unwrap_err(),
            "too_large"
        );
    }

    #[test]
    fn the_keyring_parses_the_pairing_format() {
        let one = STANDARD.encode(key(5));
        let two = STANDARD.encode(key(6));
        let text = format!(r#"[{{"key_id":"a","key":"{one}"}},{{"key_id":"b","key":"{two}"}}]"#);
        let keys = Keyring::parse(&text).unwrap();
        assert_eq!(keys.current().unwrap(), ("b", &key(6)));
        assert_eq!(keys.get("a"), Some(&key(5)));
        for bad in [
            "",
            "{}",
            r#"[{"key_id":"a","key":"!!"}]"#,
            r#"[{"key_id":"a","key":"AAAA"}]"#,
            &format!(r#"[{{"key_id":"","key":"{one}"}}]"#),
            &format!(r#"[{{"key_id":"{}","key":"{one}"}}]"#, "k".repeat(65)),
        ] {
            assert_eq!(Keyring::parse(bad).unwrap_err(), "bad_keys");
        }
        assert!(Keyring::parse("[]").unwrap().current().is_none());
        assert!(!format!("{keys:?}").contains(&one));
    }

    // --- names and folders ------------------------------------------------

    #[test]
    fn only_well_formed_names_are_valid() {
        assert!(valid_name("1765300000000.azmbak"));
        for bad in [
            "",
            "..\\x",
            "../1765300000000.azmbak",
            "/etc/passwd",
            "a.azmbak",
            "1765300000000.azmbak.part",
            "176530000000.azmbak",
            "17653000000000.azmbak",
            "1765300000000.AZMBAK",
            "1765300000000azmbak",
            " 1765300000000.azmbak",
            "1765300000000.azmbak\n",
            "١٧٦٥٣٠٠٠٠٠٠٠٠.azmbak",
            "1765300000000.azmbak\0",
        ] {
            assert!(!valid_name(bad), "{bad:?}");
        }
        assert!(NAME_PATTERN.contains("azmbak"));
    }

    #[test]
    fn restore_local_rejects_bad_names_before_touching_disk() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            for bad in ["..\\x", "/etc/passwd", "a.azmbak", "../x.azmbak", ""] {
                assert_eq!(
                    restore_local(&db, &dir, bad, &ring()).await.unwrap_err(),
                    "bad_name",
                    "{bad}"
                );
            }
            assert_eq!(
                restore_local(&db, &dir, "1765300000000.azmbak", &ring())
                    .await
                    .unwrap_err(),
                "not_found"
            );
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn prune_removes_the_photos_file_with_its_copy() {
        let dir = temp_dir();
        for n in 0..9_u64 {
            let name = format!("{:013}.azmbak", 1_765_300_000_000 + n);
            std::fs::write(dir.join(&name), b"x").unwrap();
            std::fs::write(dir.join(photos_name(&name)), b"p").unwrap();
        }
        prune_copies(&dir, KEEP_LOCAL);
        assert_eq!(list_copies(&dir).len(), KEEP_LOCAL);
        assert!(!dir.join("1765300000000.azmbak.photos").exists());
        assert!(!dir.join("1765300000001.azmbak.photos").exists());
        assert!(dir.join("1765300000002.azmbak.photos").is_file());
        // `.photos` files are never listed as copies.
        assert!(list_copies(&dir)
            .iter()
            .all(|c| !c.name.ends_with(".photos")));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_local_copy_carries_and_restores_the_photos() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "desk_id", "desk-A").await;
            let keys = ring();
            let backups = dir.join("backups");
            let a = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b";
            let b = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c";
            crate::photo::save(&dir, a, &[0xFF, 0xD8, 0xFF, 1]).unwrap();
            let made = make_local(&db, &keys, &backups, CopyKind::Daily)
                .await
                .unwrap();
            let file = backups.join(photos_name(&made.name));
            let sealed = std::fs::read(&file).unwrap();
            // Sealed: the photo bytes and the magic are not readable.
            assert!(!sealed.windows(6).any(|w| w == b"AZMPH1"));
            assert_eq!(
                crate::photo::unpack(&open(&sealed, &keys).unwrap()).unwrap(),
                vec![(a.to_string(), vec![0xFF, 0xD8, 0xFF, 1])]
            );
            // A tampered file fails to open.
            let mut bad = sealed.clone();
            let last = bad.len() - 1;
            bad[last] ^= 1;
            assert!(open(&bad, &keys).is_err());

            // Photos changed after the copy: restore brings the copy's back.
            crate::photo::delete(&dir, a).unwrap();
            crate::photo::save(&dir, b, &[0xFF, 0xD8, 0xFF, 2]).unwrap();
            restore_local(&db, &backups, &made.name, &keys)
                .await
                .unwrap();
            assert_eq!(crate::photo::list(&dir), vec![a.to_string()]);

            // A missing or tampered photos file keeps the current photos.
            crate::photo::save(&dir, b, &[0xFF, 0xD8, 0xFF, 2]).unwrap();
            std::fs::write(&file, bad).unwrap();
            restore_local(&db, &backups, &made.name, &keys)
                .await
                .unwrap();
            assert_eq!(crate::photo::list(&dir).len(), 2);
            std::fs::remove_file(&file).unwrap();
            restore_local(&db, &backups, &made.name, &keys)
                .await
                .unwrap();
            assert_eq!(crate::photo::list(&dir).len(), 2);
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn retention_keeps_seven_and_ignores_foreign_files() {
        let dir = temp_dir();
        for n in 0..10_u64 {
            std::fs::write(
                dir.join(format!("{:013}.azmbak", 1_765_300_000_000 + n)),
                b"x",
            )
            .unwrap();
        }
        for foreign in [
            "notes.txt",
            "1765300000000.azmbak.part",
            "a.azmbak",
            "old.azmbak",
        ] {
            std::fs::write(dir.join(foreign), b"keep me").unwrap();
        }
        std::fs::create_dir(dir.join("1765200000000.azmbak")).unwrap();
        prune_copies(&dir, KEEP_LOCAL);
        let names: Vec<String> = list_copies(&dir).into_iter().map(|c| c.name).collect();
        assert_eq!(names.len(), 7);
        assert_eq!(names[0], "1765300000009.azmbak");
        assert_eq!(names[6], "1765300000003.azmbak");
        for foreign in [
            "notes.txt",
            "1765300000000.azmbak.part",
            "a.azmbak",
            "old.azmbak",
        ] {
            assert!(dir.join(foreign).exists(), "{foreign}");
        }
        assert!(dir.join("1765200000000.azmbak").is_dir());
        let _ = std::fs::remove_dir_all(&dir);
    }

    // --- copies and restores ---------------------------------------------

    #[test]
    fn a_copy_gets_the_snapshot_meta_and_the_live_db_does_not() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "chain_seq", "12").await;
            put(&db, "pulled_through", "34").await;
            put(&db, "local_restore", "{}").await;
            put(&db, "restore_step", "pull").await;
            let keys = ring();
            let (sealed, info) = make_copy(&db, &keys).await.unwrap();
            assert_eq!(info.key_id, "k-new");
            assert_eq!((info.snapshot_seq, info.snapshot_pulled_through), (12, 34));
            assert_eq!(info.bytes, sealed.len() as u64);
            // The live database was not touched.
            for key in ["snapshot_seq", "snapshot_pulled_through", "snapshot_at"] {
                assert_eq!(get(&db, key).await, None, "{key}");
            }
            assert_eq!(get(&db, "local_restore").await.as_deref(), Some("{}"));
            // The copy holds the snapshot meta and lost the restore markers.
            let plain = open(&sealed, &keys).unwrap();
            let file = dir.join("check.db");
            std::fs::write(&file, plain).unwrap();
            let copy = open_plain(&file).await.unwrap();
            assert_eq!(
                meta_get(&copy, "snapshot_seq").await.unwrap().as_deref(),
                Some("12")
            );
            assert_eq!(
                meta_get(&copy, "snapshot_pulled_through")
                    .await
                    .unwrap()
                    .as_deref(),
                Some("34")
            );
            assert_eq!(
                meta_get(&copy, "snapshot_at").await.unwrap(),
                Some(info.at.to_string())
            );
            assert_eq!(meta_get(&copy, "local_restore").await.unwrap(), None);
            assert_eq!(meta_get(&copy, "restore_step").await.unwrap(), None);
            copy.close().await;
            // No temp file is left, and a missing keyring is a short code.
            assert!(std::fs::read_dir(dir.join("tmp")).unwrap().next().is_none());
            let empty = Keyring::from_pairs(Vec::new());
            assert_eq!(make_copy(&db, &empty).await.unwrap_err(), "no_keys");
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_local_copy_is_written_pruned_and_restored() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "desk_id", "desk-A").await;
            put(&db, "chain_seq", "5").await;
            put(&db, "pulled_through", "77").await;
            put(&db, "marker", "before").await;
            let keys = ring();
            let backups = dir.join("backups");
            let extra = dir.join("usb");
            std::fs::create_dir_all(&extra).unwrap();
            put(&db, "backup_extra_dir", extra.to_str().unwrap()).await;
            let made = make_local(&db, &keys, &backups, CopyKind::Daily)
                .await
                .unwrap();
            assert!(valid_name(&made.name));
            assert!(!made.extra_failed);
            assert!(backups.join(&made.name).is_file());
            assert!(extra.join(&made.name).is_file());
            assert_eq!(list_copies(&backups).len(), 1);

            // A bad extra folder is reported, not an error.
            put(&db, "backup_extra_dir", "relative/dir").await;
            std::thread::sleep(Duration::from_millis(2));
            assert!(
                make_local(&db, &keys, &backups, CopyKind::Daily)
                    .await
                    .unwrap()
                    .extra_failed
            );
            put(
                &db,
                "backup_extra_dir",
                dir.join("missing").to_str().unwrap(),
            )
            .await;
            std::thread::sleep(Duration::from_millis(2));
            assert!(
                make_local(&db, &keys, &backups, CopyKind::Daily)
                    .await
                    .unwrap()
                    .extra_failed
            );

            // Change the live database, then restore the first copy.
            put(&db, "marker", "after").await;
            let info = restore_local(&db, &backups, &made.name, &keys)
                .await
                .unwrap();
            assert_eq!(info.snapshot_seq, 5);
            assert_eq!(info.snapshot_pulled_through, 77);
            assert_eq!(info.snapshot_at, made.info.at);
            assert_eq!(get(&db, "marker").await.as_deref(), Some("before"));
            assert_eq!(get(&db, "desk_id").await.as_deref(), Some("desk-A"));
            assert_eq!(get(&db, "chain_seq").await.as_deref(), Some("5"));
            assert_eq!(get(&db, "pulled_through").await.as_deref(), Some("77"));
            assert_eq!(get(&db, "pull_include_own").await.as_deref(), Some("1"));
            let marker: Value =
                serde_json::from_str(&get(&db, "local_restore").await.unwrap()).unwrap();
            assert_eq!(marker["copy_seq"], json!(5));
            assert!(marker["at"].as_i64().unwrap() >= made.info.at);
            // The old file was kept, never deleted.
            let broken: Vec<_> = std::fs::read_dir(&dir)
                .unwrap()
                .flatten()
                .filter(|e| e.file_name().to_string_lossy().starts_with("broken-"))
                .collect();
            assert_eq!(broken.len(), 1);
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_snapshot_restore_keeps_identity_and_starts_a_new_chain() {
        run(async {
            let src_dir = temp_dir();
            let src = new_db(&src_dir).await;
            put(&src, "desk_id", "old-desk").await;
            put(&src, "gym_id", "gym-1").await;
            put(&src, "chain_seq", "9").await;
            put(&src, "chain_hash", "h").await;
            put(&src, "pulled_through", "40").await;
            put(&src, "marker", "from snapshot").await;
            let keys = ring();
            let (sealed, _) = make_copy(&src, &keys).await.unwrap();

            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "desk_id", "new-desk").await;
            put(&db, "gym_id", "gym-1").await;
            put(&db, "gym_name", "Gym One").await;
            put(&db, "paired_at", "123").await;
            put(&db, "device_name", "Desk 2").await;
            let info = restore_snapshot(&db, &sealed, &keys).await.unwrap();
            assert_eq!((info.snapshot_seq, info.snapshot_pulled_through), (9, 40));
            assert_eq!(get(&db, "marker").await.as_deref(), Some("from snapshot"));
            assert_eq!(get(&db, "desk_id").await.as_deref(), Some("new-desk"));
            assert_eq!(get(&db, "gym_name").await.as_deref(), Some("Gym One"));
            assert_eq!(get(&db, "device_name").await.as_deref(), Some("Desk 2"));
            for gone in ["chain_seq", "chain_hash", "local_restore"] {
                assert_eq!(get(&db, gone).await, None, "{gone}");
            }
            assert_eq!(get(&db, "pulled_through").await.as_deref(), Some("40"));
            assert_eq!(get(&db, "restore_step").await.as_deref(), Some("renumber"));
            assert_eq!(get(&db, "pull_include_own").await.as_deref(), Some("1"));
            let _ = std::fs::remove_dir_all(&src_dir);
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_snapshot_restore_keeps_the_pin_set_on_this_pc_and_staff_pins() {
        use crate::pin;
        run(async {
            let src_dir = temp_dir();
            let src = new_db(&src_dir).await;
            let old = src.pool();
            pin::set(&old, "owner", "111111", None, 1).await.unwrap();
            pin::set(&old, "staff-1", "222222", Some("111111"), 1)
                .await
                .unwrap();
            let keys = ring();
            let (sealed, _) = make_copy(&src, &keys).await.unwrap();

            let dir = temp_dir();
            let db = new_db(&dir).await;
            pin::set(&db.pool(), "owner", "333333", None, 1)
                .await
                .unwrap();
            restore_snapshot(&db, &sealed, &keys).await.unwrap();
            let pool = db.pool();
            assert!(pin::verify(&pool, "owner", "333333", 2).await.unwrap().ok);
            assert!(!pin::verify(&pool, "owner", "111111", 2).await.unwrap().ok);
            assert!(pin::verify(&pool, "staff-1", "222222", 2).await.unwrap().ok);
            let _ = std::fs::remove_dir_all(&src_dir);
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_local_restore_keeps_the_pins_of_the_copy() {
        use crate::pin;
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            pin::set(&db.pool(), "owner", "111111", None, 1)
                .await
                .unwrap();
            let keys = ring();
            let backups = dir.join("backups");
            let made = make_local(&db, &keys, &backups, CopyKind::Daily)
                .await
                .unwrap();
            // The PIN changes after the copy; the restore brings the old one.
            pin::set(&db.pool(), "owner", "444444", Some("111111"), 1)
                .await
                .unwrap();
            restore_local(&db, &backups, &made.name, &keys)
                .await
                .unwrap();
            let pool = db.pool();
            assert!(pin::verify(&pool, "owner", "111111", 2).await.unwrap().ok);
            assert!(!pin::verify(&pool, "owner", "444444", 2).await.unwrap().ok);
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_swap_keeps_the_broken_file_and_the_restored_rows_are_readable() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "marker", "original").await;
            let keys = ring();
            let (sealed, _) = make_copy(&db, &keys).await.unwrap();
            put(&db, "marker", "changed").await;
            put(&db, "extra", "only in the broken file").await;
            restore_snapshot(&db, &sealed, &keys).await.unwrap();
            restore_snapshot(&db, &sealed, &keys).await.unwrap();
            assert_eq!(get(&db, "marker").await.as_deref(), Some("original"));
            assert_eq!(get(&db, "extra").await, None);
            let broken: Vec<PathBuf> = std::fs::read_dir(&dir)
                .unwrap()
                .flatten()
                .map(|e| e.path())
                .filter(|p| {
                    p.file_name()
                        .is_some_and(|n| n.to_string_lossy().starts_with("broken-"))
                })
                .collect();
            assert_eq!(broken.len(), 2, "two restores keep two broken files");
            // One of them still holds the lost changes.
            let mut found = false;
            for path in broken {
                let pool = db::open(&path).await.unwrap();
                found |= meta_get(&pool, "extra").await.unwrap().is_some();
                pool.close().await;
            }
            assert!(found);
            // The database is still usable after the swaps.
            put(&db, "after", "ok").await;
            assert_eq!(get(&db, "after").await.as_deref(), Some("ok"));
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_failed_restore_puts_the_old_database_back() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "marker", "keep me").await;
            // A valid SQLite file with desk_meta whose schema clashes with
            // the migrations: it opens, but `migrate` fails.
            let bad_src = dir.join("bad-source.db");
            let bad = db::open(&bad_src).await.unwrap();
            sqlx::raw_sql(
                "CREATE TABLE desk_meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL) STRICT; \
                 CREATE TABLE customers (id TEXT)",
            )
            .execute(&bad)
            .await
            .unwrap();
            bad.close().await;
            let plain = std::fs::read(&bad_src).unwrap();
            let sealed = seal(&plain, "k-new", &key(2)).unwrap();
            let error = restore_snapshot(&db, &sealed, &ring()).await.unwrap_err();
            assert_eq!(error, "restore_failed");
            assert_eq!(get(&db, "marker").await.as_deref(), Some("keep me"));
            assert!(dir.join("azm_desk.db").is_file());
            assert!(!db.part_path().exists());
            // Garbage that is not a database is refused before any swap.
            let junk = seal(b"not a database at all", "k-new", &key(2)).unwrap();
            assert_eq!(
                restore_snapshot(&db, &junk, &ring()).await.unwrap_err(),
                "bad_format"
            );
            assert_eq!(get(&db, "marker").await.as_deref(), Some("keep me"));
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    // --- pre-update copies --------------------------------------------------

    #[test]
    fn the_kind_is_an_enum_and_never_a_path() {
        assert_eq!(
            serde_json::from_str::<CopyKind>("\"daily\"").unwrap(),
            CopyKind::Daily
        );
        assert_eq!(
            serde_json::from_str::<CopyKind>("\"pre_update\"").unwrap(),
            CopyKind::PreUpdate
        );
        for bad in [
            "\"../x\"",
            "\"Daily\"",
            "\"pre-update\"",
            "\"\"",
            "1",
            "null",
            "{}",
        ] {
            assert!(serde_json::from_str::<CopyKind>(bad).is_err(), "{bad}");
        }
        assert_eq!(CopyKind::default(), CopyKind::Daily);
        assert_eq!(CopyKind::Daily.keep(), 7);
        assert_eq!(CopyKind::PreUpdate.keep(), 3);
        let backups = Path::new("backups");
        assert_eq!(CopyKind::Daily.dir(backups), backups);
        assert_eq!(CopyKind::PreUpdate.dir(backups), backups.join("pre-update"));
    }

    #[test]
    fn pre_update_copies_are_pruned_to_three_without_touching_daily_ones() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            let keys = ring();
            let backups = dir.join("backups");
            let extra = dir.join("usb");
            std::fs::create_dir_all(&extra).unwrap();
            put(&db, "backup_extra_dir", extra.to_str().unwrap()).await;
            let daily = make_local(&db, &keys, &backups, CopyKind::Daily)
                .await
                .unwrap();
            let mut last = String::new();
            for n in 0..5 {
                std::thread::sleep(Duration::from_millis(2));
                let made = make_local(&db, &keys, &backups, CopyKind::PreUpdate)
                    .await
                    .unwrap();
                assert!(!made.extra_failed, "no extra folder for a pre-update copy");
                note_update(
                    &CopyKind::PreUpdate.dir(&backups),
                    &made.name,
                    &format!("1.0.{n}"),
                );
                last = made.name;
            }
            let pre = CopyKind::PreUpdate.dir(&backups);
            let kept = list_copies(&pre);
            assert_eq!(kept.len(), 3);
            assert_eq!(kept[0].name, last);
            assert_eq!(kept[0].update_to.as_deref(), Some("1.0.4"));
            assert_eq!(kept[2].update_to.as_deref(), Some("1.0.2"));
            // Their photos files and notes went with the pruned ones.
            let files = std::fs::read_dir(&pre).unwrap().count();
            assert_eq!(files, 9, "three copies, three photos files, three notes");
            // The daily copy is untouched and listed on its own; the extra
            // folder holds only the daily copy.
            assert_eq!(list_copies(&backups).len(), 1);
            assert_eq!(list_copies(&backups)[0].name, daily.name);
            assert_eq!(list_copies(&extra).len(), 1);
            assert!(list_copies(&backups)[0].update_to.is_none());
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_pre_update_copy_restores_like_a_local_one() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            put(&db, "marker", "before").await;
            let keys = ring();
            let backups = dir.join("backups");
            let made = make_local(&db, &keys, &backups, CopyKind::PreUpdate)
                .await
                .unwrap();
            put(&db, "marker", "after").await;
            let pre = CopyKind::PreUpdate.dir(&backups);
            restore_local(&db, &pre, &made.name, &keys).await.unwrap();
            assert_eq!(get(&db, "marker").await.as_deref(), Some("before"));
            // The same name does not exist among the daily copies.
            assert_eq!(
                restore_local(&db, &backups, &made.name, &keys)
                    .await
                    .unwrap_err(),
                "not_found"
            );
            let _ = std::fs::remove_dir_all(&dir);
        });
    }

    #[test]
    fn a_copy_needs_the_keys_and_notes_only_hold_a_plain_version() {
        run(async {
            let dir = temp_dir();
            let db = new_db(&dir).await;
            let none = Keyring::parse("[]");
            let result = match none {
                Ok(keys) => make_local(&db, &keys, &dir.join("b"), CopyKind::PreUpdate)
                    .await
                    .map(|_| ()),
                Err(code) => Err(code),
            };
            assert_eq!(result.unwrap_err(), "no_keys", "no keys, no copy");
            let _ = std::fs::remove_dir_all(&dir);
        });
        let dir = temp_dir();
        let name = "1765300000000.azmbak";
        std::fs::write(dir.join(name), b"x").unwrap();
        for bad in [
            "",
            "1.2",
            "1.2.3.4",
            "1.2.x",
            "../1.2.3",
            "1.2.3\n<script>",
            &"9".repeat(40),
        ] {
            note_update(&dir, name, bad);
            assert!(list_copies(&dir)[0].update_to.is_none(), "{bad:?}");
        }
        note_update(&dir, "../x.azmbak", "1.2.3");
        note_update(&dir, name, "1.2.3");
        assert_eq!(list_copies(&dir)[0].update_to.as_deref(), Some("1.2.3"));
        // A hostile note in the file is ignored.
        std::fs::write(dir.join(format!("{name}.update")), "evil\n1.2.3").unwrap();
        assert!(list_copies(&dir)[0].update_to.is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
