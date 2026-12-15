//! Staff PINs: Argon2id hashes in `staff_pins`, a lockout ladder, and the
//! commands the webview uses (docs/features/desk.md, W1b). The webview never
//! reads or writes this table (`db::forbidden` blocks it), so a hash never
//! leaves Rust. Errors are short codes; nothing here logs or returns a PIN
//! or a hash.
//!
//! The owner's row is keyed by the reserved id `owner` (not the desk_staff
//! uuid) so a snapshot restore can carry it over (`backup::restore_snapshot`).
//! The UI maps Arabic-Indic digits to ASCII before it calls these commands:
//! a PIN is exactly 6 ASCII digits and nothing else.

use crate::db::Db;
use argon2::password_hash::phc::PasswordHash;
use argon2::password_hash::{PasswordHasher, PasswordVerifier};
use argon2::{Algorithm, Argon2, Params, Version};
use serde::Serialize;
use sqlx::SqlitePool;
use std::time::{SystemTime, UNIX_EPOCH};

/// The reserved `staff_pins.staff_id` of the owner.
pub const OWNER: &str = "owner";

/// Wrong tries before a lock.
const MAX_TRIES: i64 = 5;
/// Longest id or PIN text we look at (a hostile input is cut off early).
const MAX_LEN: usize = 64;

/// Argon2id with the OWASP minimum: m = 19456 KiB, t = 2, p = 1.
fn hasher() -> Result<Argon2<'static>, String> {
    let params = Params::new(19_456, 2, 1, None).map_err(|_| "hash".to_string())?;
    Ok(Argon2::new(Algorithm::Argon2id, Version::V0x13, params))
}

/// True for exactly six ASCII digits.
pub fn valid_pin(pin: &str) -> bool {
    pin.len() == 6 && pin.bytes().all(|b| b.is_ascii_digit())
}

fn valid_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= MAX_LEN
}

pub fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(0))
}

/// Lock length in ms for the level a lock starts at: 1 / 5 / 30 minutes.
fn lock_ms(level: i64) -> i64 {
    match level {
        ..=0 => 60_000,
        1 => 300_000,
        _ => 1_800_000,
    }
}

async fn hash_pin(pin: &str) -> Result<String, String> {
    let pin = pin.to_owned();
    tauri::async_runtime::spawn_blocking(move || {
        hasher()?
            .hash_password(pin.as_bytes())
            .map(|h| h.to_string())
            .map_err(|_| "hash".to_string())
    })
    .await
    .map_err(|_| "hash".to_string())?
}

async fn matches(stored: &str, pin: &str) -> Result<bool, String> {
    if pin.len() > MAX_LEN {
        return Ok(false);
    }
    let stored = stored.to_owned();
    let pin = pin.to_owned();
    tauri::async_runtime::spawn_blocking(move || {
        let parsed = PasswordHash::new(&stored).map_err(|_| "hash".to_string())?;
        Ok(hasher()?.verify_password(pin.as_bytes(), &parsed).is_ok())
    })
    .await
    .map_err(|_| "hash".to_string())?
}

/// The answer of `pin_verify`.
#[derive(Serialize, Clone, Debug, PartialEq, Eq)]
pub struct PinCheck {
    pub ok: bool,
    pub locked_until: Option<i64>,
    pub tries_left: u8,
    pub newly_locked: bool,
}

type Row = (String, i64, Option<i64>);

async fn row(pool: &SqlitePool, staff_id: &str) -> Result<Option<Row>, String> {
    sqlx::query_as("SELECT hash, failed, locked_until FROM staff_pins WHERE staff_id = ?")
        .bind(staff_id)
        .fetch_optional(pool)
        .await
        .map_err(|_| "db_error".to_string())
}

/// Checks a PIN at time `now` (ms) and updates the failed counter and lock.
pub async fn verify(
    pool: &SqlitePool,
    staff_id: &str,
    pin: &str,
    now: i64,
) -> Result<PinCheck, String> {
    if !valid_id(staff_id) {
        return Err("no_pin".to_string());
    }
    let (hash, _, locked_until) = row(pool, staff_id).await?.ok_or("no_pin")?;
    if let Some(until) = locked_until.filter(|until| now < *until) {
        return Ok(PinCheck {
            ok: false,
            locked_until: Some(until),
            tries_left: 0,
            newly_locked: false,
        });
    }
    let right = matches(&hash, pin).await?;
    let mut tx = pool.begin().await.map_err(|_| "db_error".to_string())?;
    if right {
        sqlx::query(
            "UPDATE staff_pins SET failed = 0, locked_until = NULL, lock_level = 0 \
             WHERE staff_id = ?",
        )
        .bind(staff_id)
        .execute(&mut *tx)
        .await
        .map_err(|_| "db_error".to_string())?;
        tx.commit().await.map_err(|_| "db_error".to_string())?;
        return Ok(PinCheck {
            ok: true,
            locked_until: None,
            tries_left: u8::try_from(MAX_TRIES).unwrap_or(5),
            newly_locked: false,
        });
    }
    let (failed, level): (i64, i64) =
        sqlx::query_as("SELECT failed, lock_level FROM staff_pins WHERE staff_id = ?")
            .bind(staff_id)
            .fetch_one(&mut *tx)
            .await
            .map_err(|_| "db_error".to_string())?;
    let failed = failed + 1;
    let check = if failed >= MAX_TRIES {
        let until = now + lock_ms(level);
        sqlx::query(
            "UPDATE staff_pins SET failed = 0, locked_until = ?, lock_level = ? \
             WHERE staff_id = ?",
        )
        .bind(until)
        .bind(level + 1)
        .bind(staff_id)
        .execute(&mut *tx)
        .await
        .map_err(|_| "db_error".to_string())?;
        PinCheck {
            ok: false,
            locked_until: Some(until),
            tries_left: 0,
            newly_locked: true,
        }
    } else {
        sqlx::query("UPDATE staff_pins SET failed = ?, locked_until = NULL WHERE staff_id = ?")
            .bind(failed)
            .bind(staff_id)
            .execute(&mut *tx)
            .await
            .map_err(|_| "db_error".to_string())?;
        PinCheck {
            ok: false,
            locked_until: None,
            tries_left: u8::try_from(MAX_TRIES - failed).unwrap_or(0),
            newly_locked: false,
        }
    };
    tx.commit().await.map_err(|_| "db_error".to_string())?;
    Ok(check)
}

pub async fn has(pool: &SqlitePool, staff_id: &str) -> Result<bool, String> {
    if !valid_id(staff_id) {
        return Ok(false);
    }
    Ok(row(pool, staff_id).await?.is_some())
}

/// Verifies the owner's PIN for an owner-only change. A wrong PIN counts as
/// a failed owner try (and can lock); a locked owner is `locked`.
async fn check_owner(pool: &SqlitePool, owner_pin: Option<&str>, now: i64) -> Result<(), String> {
    let pin = owner_pin.ok_or("owner_pin_wrong")?;
    let check = verify(pool, OWNER, pin, now).await?;
    if check.ok {
        Ok(())
    } else if check.locked_until.is_some() && !check.newly_locked && check.tries_left == 0 {
        Err("locked".to_string())
    } else {
        Err("owner_pin_wrong".to_string())
    }
}

/// Sets (or replaces) a PIN. Once an owner PIN exists, every change needs it.
pub async fn set(
    pool: &SqlitePool,
    staff_id: &str,
    pin: &str,
    owner_pin: Option<&str>,
    now: i64,
) -> Result<(), String> {
    if !valid_id(staff_id) {
        return Err("bad_staff".to_string());
    }
    if !valid_pin(pin) {
        return Err("bad_pin".to_string());
    }
    if has(pool, OWNER).await? {
        check_owner(pool, owner_pin, now).await?;
    } else if staff_id != OWNER {
        return Err("owner_first".to_string());
    }
    let hash = hash_pin(pin).await?;
    sqlx::query(
        "INSERT INTO staff_pins (staff_id, hash, failed, locked_until, lock_level) \
         VALUES (?, ?, 0, NULL, 0) \
         ON CONFLICT(staff_id) DO UPDATE SET hash = excluded.hash, failed = 0, \
         locked_until = NULL, lock_level = 0",
    )
    .bind(staff_id)
    .bind(hash)
    .execute(pool)
    .await
    .map(|_| ())
    .map_err(|_| "db_error".to_string())
}

/// Removes a staff PIN (never the owner's); needs the owner's PIN.
pub async fn clear(
    pool: &SqlitePool,
    staff_id: &str,
    owner_pin: Option<&str>,
    now: i64,
) -> Result<(), String> {
    if !valid_id(staff_id) {
        return Err("bad_staff".to_string());
    }
    if staff_id == OWNER {
        return Err("owner_protected".to_string());
    }
    check_owner(pool, owner_pin, now).await?;
    sqlx::query("DELETE FROM staff_pins WHERE staff_id = ?")
        .bind(staff_id)
        .execute(pool)
        .await
        .map(|_| ())
        .map_err(|_| "db_error".to_string())
}

/// `PRAGMA integrity_check`: `ok` when the first row says `ok`.
pub async fn integrity(pool: &SqlitePool) -> Result<String, String> {
    let first: Option<String> = sqlx::query_scalar("PRAGMA integrity_check")
        .fetch_optional(pool)
        .await
        .map_err(|_| "db_error".to_string())?;
    Ok(if first.as_deref() == Some("ok") {
        "ok"
    } else {
        "corrupt"
    }
    .to_string())
}

#[tauri::command]
pub async fn pin_set(
    state: tauri::State<'_, Db>,
    staff_id: String,
    pin: String,
    owner_pin: Option<String>,
) -> Result<(), String> {
    let _open = state.enter().await?;
    set(
        &state.pool(),
        &staff_id,
        &pin,
        owner_pin.as_deref(),
        now_ms(),
    )
    .await
}

#[tauri::command]
pub async fn pin_verify(
    state: tauri::State<'_, Db>,
    staff_id: String,
    pin: String,
) -> Result<PinCheck, String> {
    let _open = state.enter().await?;
    verify(&state.pool(), &staff_id, &pin, now_ms()).await
}

#[tauri::command]
pub async fn pin_has(state: tauri::State<'_, Db>, staff_id: String) -> Result<bool, String> {
    let _open = state.enter().await?;
    has(&state.pool(), &staff_id).await
}

#[tauri::command]
pub async fn pin_clear(
    state: tauri::State<'_, Db>,
    staff_id: String,
    owner_pin: Option<String>,
) -> Result<(), String> {
    let _open = state.enter().await?;
    clear(&state.pool(), &staff_id, owner_pin.as_deref(), now_ms()).await
}

#[tauri::command]
pub async fn db_integrity_check(state: tauri::State<'_, Db>) -> Result<String, String> {
    let _open = state.enter().await?;
    integrity(&state.pool()).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db;

    const T0: i64 = 1_000_000;
    const MIN: i64 = 60_000;

    fn run<F: std::future::Future>(f: F) -> F::Output {
        tauri::async_runtime::block_on(f)
    }

    async fn pool() -> SqlitePool {
        use std::sync::atomic::{AtomicU64, Ordering};
        static N: AtomicU64 = AtomicU64::new(0);
        let dir = std::env::temp_dir().join(format!(
            "azm-desk-pin-{}-{}-{}",
            std::process::id(),
            now_ms(),
            N.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir_all(&dir).unwrap();
        let pool = db::open(&dir.join("t.db")).await.unwrap();
        db::migrate(&pool).await.unwrap();
        pool
    }

    async fn with_owner(pool: &SqlitePool) {
        set(pool, OWNER, "123456", None, T0).await.unwrap();
    }

    async fn wrong(pool: &SqlitePool, id: &str, now: i64) -> PinCheck {
        verify(pool, id, "000000", now).await.unwrap()
    }

    #[test]
    fn a_pin_round_trips_and_only_the_hash_is_stored() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            assert!(has(&pool, OWNER).await.unwrap());
            let check = verify(&pool, OWNER, "123456", T0).await.unwrap();
            assert_eq!(
                check,
                PinCheck {
                    ok: true,
                    locked_until: None,
                    tries_left: 5,
                    newly_locked: false
                }
            );
            let stored: String =
                sqlx::query_scalar("SELECT hash FROM staff_pins WHERE staff_id = 'owner'")
                    .fetch_one(&pool)
                    .await
                    .unwrap();
            assert!(stored.starts_with("$argon2id$v=19$m=19456,t=2,p=1$"));
            assert!(!stored.contains("123456"));
        });
    }

    #[test]
    fn a_wrong_pin_counts_down_and_a_right_one_resets() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            let check = wrong(&pool, OWNER, T0).await;
            assert_eq!(
                (check.ok, check.tries_left, check.newly_locked),
                (false, 4, false)
            );
            assert_eq!(wrong(&pool, OWNER, T0).await.tries_left, 3);
            assert!(verify(&pool, OWNER, "123456", T0).await.unwrap().ok);
            assert_eq!(wrong(&pool, OWNER, T0).await.tries_left, 4);
        });
    }

    #[test]
    fn unknown_staff_is_no_pin() {
        run(async {
            let pool = pool().await;
            assert_eq!(
                verify(&pool, "ghost", "123456", T0).await.unwrap_err(),
                "no_pin"
            );
            assert_eq!(verify(&pool, "", "123456", T0).await.unwrap_err(), "no_pin");
            assert!(!has(&pool, "ghost").await.unwrap());
        });
    }

    #[test]
    fn the_lockout_ladder_is_1_5_then_30_minutes() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            let mut now = T0;
            for minutes in [1, 5, 30, 30] {
                for _ in 0..4 {
                    assert!(!wrong(&pool, OWNER, now).await.newly_locked);
                }
                let locked = wrong(&pool, OWNER, now).await;
                assert!(locked.newly_locked && !locked.ok);
                assert_eq!(locked.locked_until, Some(now + minutes * MIN));
                // Still locked one ms before the end, even with the right PIN.
                let early = verify(&pool, OWNER, "123456", now + minutes * MIN - 1)
                    .await
                    .unwrap();
                assert!(!early.ok && !early.newly_locked);
                assert_eq!(early.locked_until, Some(now + minutes * MIN));
                now += minutes * MIN;
            }
            // After the lock, the right PIN works and resets the ladder.
            assert!(verify(&pool, OWNER, "123456", now).await.unwrap().ok);
            for _ in 0..4 {
                wrong(&pool, OWNER, now).await;
            }
            assert_eq!(wrong(&pool, OWNER, now).await.locked_until, Some(now + MIN));
        });
    }

    #[test]
    fn a_locked_verify_does_not_count() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            for _ in 0..5 {
                wrong(&pool, OWNER, T0).await;
            }
            for _ in 0..10 {
                let check = wrong(&pool, OWNER, T0 + 1).await;
                assert!(!check.newly_locked && !check.ok);
            }
            // After the minute only 5 more wrong tries (not 0) lock again.
            let after = T0 + MIN;
            assert_eq!(wrong(&pool, OWNER, after).await.tries_left, 4);
            let level: i64 = sqlx::query_scalar("SELECT lock_level FROM staff_pins")
                .fetch_one(&pool)
                .await
                .unwrap();
            assert_eq!(level, 1);
        });
    }

    #[test]
    fn the_owner_comes_first_and_changes_need_the_owner_pin() {
        run(async {
            let pool = pool().await;
            assert_eq!(
                set(&pool, "staff-1", "111111", None, T0).await.unwrap_err(),
                "owner_first"
            );
            with_owner(&pool).await;
            assert_eq!(
                set(&pool, "staff-1", "111111", None, T0).await.unwrap_err(),
                "owner_pin_wrong"
            );
            assert_eq!(
                set(&pool, "staff-1", "111111", Some("999999"), T0)
                    .await
                    .unwrap_err(),
                "owner_pin_wrong"
            );
            assert!(!has(&pool, "staff-1").await.unwrap());
            set(&pool, "staff-1", "111111", Some("123456"), T0)
                .await
                .unwrap();
            assert!(verify(&pool, "staff-1", "111111", T0).await.unwrap().ok);
            // Changing the owner's own PIN needs the old one too.
            assert_eq!(
                set(&pool, OWNER, "222222", None, T0).await.unwrap_err(),
                "owner_pin_wrong"
            );
            set(&pool, OWNER, "222222", Some("123456"), T0)
                .await
                .unwrap();
            assert!(verify(&pool, OWNER, "222222", T0).await.unwrap().ok);
        });
    }

    #[test]
    fn a_wrong_owner_pin_counts_toward_the_owner_lockout() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            for _ in 0..4 {
                assert_eq!(
                    set(&pool, "s", "111111", Some("000000"), T0)
                        .await
                        .unwrap_err(),
                    "owner_pin_wrong"
                );
            }
            assert_eq!(
                set(&pool, "s", "111111", Some("000000"), T0)
                    .await
                    .unwrap_err(),
                "owner_pin_wrong"
            );
            // Now locked: even the right owner PIN is refused.
            assert_eq!(
                set(&pool, "s", "111111", Some("123456"), T0 + 1)
                    .await
                    .unwrap_err(),
                "locked"
            );
            set(&pool, "s", "111111", Some("123456"), T0 + MIN)
                .await
                .unwrap();
        });
    }

    #[test]
    fn setting_a_pin_resets_failed_tries_and_the_lock() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            set(&pool, "s", "111111", Some("123456"), T0).await.unwrap();
            for _ in 0..5 {
                wrong(&pool, "s", T0).await;
            }
            set(&pool, "s", "333333", Some("123456"), T0 + 1)
                .await
                .unwrap();
            let check = verify(&pool, "s", "333333", T0 + 1).await.unwrap();
            assert!(check.ok);
            let level: i64 =
                sqlx::query_scalar("SELECT lock_level FROM staff_pins WHERE staff_id = 's'")
                    .fetch_one(&pool)
                    .await
                    .unwrap();
            assert_eq!(level, 0);
        });
    }

    #[test]
    fn bad_pins_are_refused() {
        run(async {
            let pool = pool().await;
            for pin in [
                "",
                "12345",
                "1234567",
                "12a456",
                "١٢٣٤٥٦",
                "12345 ",
                " 12345",
            ] {
                assert_eq!(
                    set(&pool, OWNER, pin, None, T0).await.unwrap_err(),
                    "bad_pin",
                    "{pin:?}"
                );
            }
            assert_eq!(
                set(&pool, "", "123456", None, T0).await.unwrap_err(),
                "bad_staff"
            );
            assert!(!has(&pool, OWNER).await.unwrap());
            assert!(valid_pin("000000"));
            assert!(!valid_pin("١٢٣٤٥٦"));
        });
    }

    #[test]
    fn a_hostile_verify_input_is_just_wrong() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            let huge = "9".repeat(10_000);
            for pin in ["", "' OR 1=1 --", huge.as_str(), "١٢٣٤٥٦"] {
                let check = verify(&pool, OWNER, pin, T0).await.unwrap();
                assert!(!check.ok, "{pin:.8}");
            }
        });
    }

    #[test]
    fn clear_needs_the_owner_pin_and_never_removes_the_owner() {
        run(async {
            let pool = pool().await;
            with_owner(&pool).await;
            set(&pool, "s", "111111", Some("123456"), T0).await.unwrap();
            assert_eq!(
                clear(&pool, "s", None, T0).await.unwrap_err(),
                "owner_pin_wrong"
            );
            assert_eq!(
                clear(&pool, OWNER, Some("123456"), T0).await.unwrap_err(),
                "owner_protected"
            );
            clear(&pool, "s", Some("123456"), T0).await.unwrap();
            assert!(!has(&pool, "s").await.unwrap());
            assert!(has(&pool, OWNER).await.unwrap());
        });
    }

    #[test]
    fn the_integrity_check_says_ok_on_a_healthy_database() {
        run(async {
            let pool = pool().await;
            assert_eq!(integrity(&pool).await.unwrap(), "ok");
        });
    }
}
