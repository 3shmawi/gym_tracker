//! The desk database: one SQLite file, one connection (a single writer), and
//! two commands for the webview. `db_tx` runs every statement of a desk tx in
//! ONE transaction, which is why this is our own code and not a plugin (a
//! pooled plugin cannot hold a transaction across calls). Errors are short
//! codes: they never carry SQL parameters or row data.

use crate::migrations::{higher_binary, MIGRATIONS, MIN_BINARY};
use serde::Deserialize;
use serde_json::{Map, Value};
use sqlx::sqlite::{SqliteConnectOptions, SqliteJournalMode, SqlitePoolOptions};
use sqlx::{Column, Row, SqlitePool};
use std::path::{Path, PathBuf};
use std::sync::RwLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub type Rows = Vec<Map<String, Value>>;

/// Managed Tauri state: the live pool (swapped by a restore), the database
/// file and the folder it lives in.
pub struct Db {
    pool: RwLock<SqlitePool>,
    path: PathBuf,
    dir: PathBuf,
    /// The closing fence of an update install (docs/designs/desk_releases.md
    /// 6.11): every command holds it shared while it runs; `close_for_update`
    /// takes it exclusively, which waits for the calls in flight, and sets the
    /// flag, so every later call is refused with `closing`.
    gate: tauri::async_runtime::RwLock<bool>,
}

impl Db {
    pub fn new(pool: SqlitePool, path: PathBuf, dir: PathBuf) -> Self {
        Self {
            pool: RwLock::new(pool),
            path,
            dir,
            gate: tauri::async_runtime::RwLock::new(false),
        }
    }

    /// Held by a command for as long as it runs. `closing` once the update
    /// fence is up: the database is about to be closed and the app to exit.
    pub async fn enter(&self) -> Result<impl Sized + '_, String> {
        let guard = self.gate.read().await;
        if *guard {
            Err("closing".to_string())
        } else {
            Ok(guard)
        }
    }

    /// Raises the fence (waiting for the calls in flight), then checkpoints
    /// the WAL and closes the pool. Called from an async command, never from
    /// an exit hook (a sync hook cannot await, and `block_on` inside the
    /// runtime panics). The fence stays up: the caller exits or restarts.
    pub async fn close_for_update(&self) {
        let mut guard = self.gate.write().await;
        *guard = true;
        let pool = self.pool();
        // A failed checkpoint is not an error: the WAL is replayed at the next open.
        let _ = sqlx::query("PRAGMA wal_checkpoint(TRUNCATE)")
            .execute(&pool)
            .await;
        pool.close().await;
    }

    /// The live pool (a cheap clone, taken under the read lock).
    pub fn pool(&self) -> SqlitePool {
        self.pool
            .read()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    /// The folder holding the database (and `broken-*.db` files, `tmp/`).
    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Where a restored file is staged before it replaces the live one.
    pub fn part_path(&self) -> PathBuf {
        with_suffix(&self.path, ".part")
    }

    fn set_pool(&self, pool: SqlitePool) {
        *self
            .pool
            .write()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = pool;
    }

    /// Replaces the live database with the staged file `fresh` (in the same
    /// folder): closes the old pool, keeps the old file as
    /// `broken-<yyyymmdd-hhmmss>.db` (never deleted), moves `fresh` into
    /// place, opens and migrates it, and swaps the pool. If anything fails
    /// after the old file moved, the old file is put back and reopened.
    pub async fn swap_in(&self, fresh: &Path) -> Result<(), String> {
        self.pool().close().await;
        let broken = self.broken_path();
        if let Err(code) = move_db(&self.path, &broken) {
            // Nothing moved: reopen the old file as it was.
            self.reopen_old().await;
            let _ = std::fs::remove_file(fresh);
            return Err(code);
        }
        let installed = async {
            std::fs::rename(fresh, &self.path).map_err(|_| "io".to_string())?;
            let pool = open(&self.path).await?;
            if let Err(code) = migrate(&pool).await {
                pool.close().await;
                return Err(code);
            }
            Ok(pool)
        }
        .await;
        match installed {
            Ok(pool) => {
                self.set_pool(pool);
                Ok(())
            }
            Err(_) => {
                // Put the old database back.
                for file in with_sidecars(&self.path) {
                    let _ = std::fs::remove_file(file);
                }
                let _ = std::fs::remove_file(fresh);
                let _ = move_db(&broken, &self.path);
                self.reopen_old().await;
                Err("restore_failed".to_string())
            }
        }
    }

    async fn reopen_old(&self) {
        if let Ok(pool) = open(&self.path).await {
            self.set_pool(pool);
        }
    }

    fn broken_path(&self) -> PathBuf {
        let secs = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| i64::try_from(d.as_secs()).unwrap_or(0));
        let stamp = utc_stamp(secs);
        let mut candidate = self.dir.join(format!("broken-{stamp}.db"));
        let mut n = 2;
        while candidate.exists() {
            candidate = self.dir.join(format!("broken-{stamp}-{n}.db"));
            n += 1;
        }
        candidate
    }
}

fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.as_os_str().to_os_string();
    name.push(suffix);
    PathBuf::from(name)
}

fn with_sidecars(path: &Path) -> [PathBuf; 3] {
    [
        path.to_path_buf(),
        with_suffix(path, "-wal"),
        with_suffix(path, "-shm"),
    ]
}

/// Renames a database file and its `-wal` / `-shm` side files; on a failure
/// the files already moved go back.
fn move_db(from: &Path, to: &Path) -> Result<(), String> {
    let pairs: Vec<(PathBuf, PathBuf)> = with_sidecars(from)
        .into_iter()
        .zip(with_sidecars(to))
        .filter(|(source, _)| source.exists())
        .collect();
    let mut done: Vec<&(PathBuf, PathBuf)> = Vec::new();
    for pair in &pairs {
        if std::fs::rename(&pair.0, &pair.1).is_err() {
            for (source, target) in done.into_iter().rev() {
                let _ = std::fs::rename(target, source);
            }
            return Err("io".to_string());
        }
        done.push(pair);
    }
    Ok(())
}

/// `yyyymmdd-hhmmss` in UTC for a Unix time in seconds.
fn utc_stamp(secs: i64) -> String {
    let days = secs.div_euclid(86_400);
    let rest = secs.rem_euclid(86_400);
    // Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "{year:04}{month:02}{day:02}-{:02}{:02}{:02}",
        rest / 3600,
        rest % 3600 / 60,
        rest % 60
    )
}

#[derive(Deserialize)]
pub struct Stmt {
    pub sql: String,
    #[serde(default)]
    pub params: Vec<Value>,
}

/// Opens (and creates) the database file: WAL, foreign keys on, 5 s busy wait.
pub async fn open(path: &Path) -> Result<SqlitePool, String> {
    let options = SqliteConnectOptions::new()
        .filename(path)
        .create_if_missing(true)
        .journal_mode(SqliteJournalMode::Wal)
        .foreign_keys(true)
        .busy_timeout(Duration::from_secs(5));
    SqlitePoolOptions::new()
        .max_connections(1)
        .connect_with(options)
        .await
        .map_err(|_| "open".to_string())
}

/// Applies every pending migration, each in its own transaction. Safe to run
/// again: applied versions are recorded in `_migrations`.
pub async fn migrate(pool: &SqlitePool) -> Result<(), String> {
    sqlx::query(
        "CREATE TABLE IF NOT EXISTS _migrations \
         (version INTEGER PRIMARY KEY NOT NULL, applied_at INTEGER NOT NULL) STRICT",
    )
    .execute(pool)
    .await
    .map_err(|_| "migrate".to_string())?;
    for &(version, _, sql) in MIGRATIONS {
        let done: Option<i64> =
            sqlx::query_scalar("SELECT version FROM _migrations WHERE version = ?")
                .bind(version)
                .fetch_optional(pool)
                .await
                .map_err(|_| "migrate".to_string())?;
        if done.is_some() {
            continue;
        }
        let mut tx = pool.begin().await.map_err(|_| "migrate".to_string())?;
        // A database made by the W0 build (tauri-plugin-sql) already has
        // desk_meta: record version 1 without running it again.
        let had_meta = version == 1
            && sqlx::query_scalar::<_, i64>(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'desk_meta'",
            )
            .fetch_one(&mut *tx)
            .await
            .map_err(|_| "migrate".to_string())?
                > 0;
        if !had_meta {
            sqlx::raw_sql(sql)
                .execute(&mut *tx)
                .await
                .map_err(|_| "migrate".to_string())?;
        }
        sqlx::query("INSERT INTO _migrations (version, applied_at) VALUES (?, unixepoch() * 1000)")
            .bind(version)
            .execute(&mut *tx)
            .await
            .map_err(|_| "migrate".to_string())?;
        tx.commit().await.map_err(|_| "migrate".to_string())?;
    }
    store_min_binary(pool).await
}

/// `desk_meta.min_binary` is the highest `MIN_BINARY` any build has migrated
/// this database with: the lowest desk version that may use it
/// (docs/designs/desk_releases.md 6.8). An older build opening the database
/// again never lowers it.
async fn store_min_binary(pool: &SqlitePool) -> Result<(), String> {
    let stored: Option<String> =
        sqlx::query_scalar("SELECT value FROM desk_meta WHERE key = 'min_binary'")
            .fetch_optional(pool)
            .await
            .map_err(|_| "migrate".to_string())?;
    let highest = higher_binary(stored.as_deref(), MIN_BINARY);
    if stored.as_deref() == Some(highest.as_str()) {
        return Ok(());
    }
    sqlx::query(
        "INSERT INTO desk_meta (key, value) VALUES ('min_binary', ?) \
         ON CONFLICT (key) DO UPDATE SET value = excluded.value",
    )
    .bind(highest)
    .execute(pool)
    .await
    .map_err(|_| "migrate".to_string())?;
    Ok(())
}

/// The lowest desk version allowed to use this database (`desk_meta.min_binary`),
/// or this build's own `MIN_BINARY` if it was never stored.
pub async fn min_binary(pool: &SqlitePool) -> String {
    let stored: Option<String> =
        sqlx::query_scalar("SELECT value FROM desk_meta WHERE key = 'min_binary'")
            .fetch_optional(pool)
            .await
            .ok()
            .flatten();
    higher_binary(stored.as_deref(), MIN_BINARY)
}

/// True when the SQL mentions `staff_pins` in any form (plain, quoted with
/// `"`, backticks or `[]`, any case). The webview never reads or writes PIN
/// hashes: `pin.rs` is the only code that touches that table.
///
/// Also true for any statement that uses ATTACH, DETACH, VACUUM, PRAGMA or
/// load_extension as a word: they could write files, read another database
/// or change the connection's settings. The desk's own code never needs them
/// from the webview (backups and the integrity check are Rust commands).
pub fn forbidden(sql: &str) -> bool {
    let lower = sql.to_ascii_lowercase();
    if lower.contains("staff_pins") {
        return true;
    }
    lower
        .split(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
        .any(|word| {
            matches!(
                word,
                "attach" | "detach" | "vacuum" | "pragma" | "load_extension"
            )
        })
}

/// True for a statement that starts with SELECT or WITH (after spaces and
/// comments). Everything else is a write and goes through `db_tx`.
pub fn is_read_only(sql: &str) -> bool {
    let mut rest = sql.trim_start();
    loop {
        if let Some(after) = rest.strip_prefix("--") {
            rest = after
                .split_once('\n')
                .map_or("", |(_, tail)| tail)
                .trim_start();
        } else if let Some(after) = rest.strip_prefix("/*") {
            rest = after
                .split_once("*/")
                .map_or("", |(_, tail)| tail)
                .trim_start();
        } else {
            break;
        }
    }
    let word: String = rest
        .chars()
        .take_while(char::is_ascii_alphabetic)
        .collect::<String>()
        .to_ascii_lowercase();
    word == "select" || word == "with"
}

type Query<'q> = sqlx::query::Query<'q, sqlx::Sqlite, sqlx::sqlite::SqliteArguments>;

fn bind_all<'q>(mut query: Query<'q>, params: &'q [Value]) -> Result<Query<'q>, String> {
    for value in params {
        query = match value {
            Value::Null => query.bind(None::<i64>),
            Value::Bool(b) => query.bind(i64::from(*b)),
            Value::Number(n) => match (n.as_i64(), n.as_f64()) {
                (Some(i), _) => query.bind(i),
                (None, Some(f)) if !n.is_u64() => query.bind(f),
                _ => return Err("bad_param".to_string()),
            },
            Value::String(s) => query.bind(s.clone()),
            Value::Array(_) | Value::Object(_) => return Err("bad_param".to_string()),
        };
    }
    Ok(query)
}

fn db_error(error: &sqlx::Error) -> String {
    match error.as_database_error() {
        Some(d) if d.is_unique_violation() => "unique",
        Some(d) if d.is_foreign_key_violation() => "foreign_key",
        Some(d) if d.is_check_violation() => "check",
        _ => "db_error",
    }
    .to_string()
}

fn cell(row: &sqlx::sqlite::SqliteRow, index: usize) -> Result<Value, String> {
    if let Ok(v) = row.try_get::<Option<i64>, _>(index) {
        return Ok(v.map_or(Value::Null, Value::from));
    }
    if let Ok(v) = row.try_get::<Option<f64>, _>(index) {
        return Ok(v.map_or(Value::Null, Value::from));
    }
    if let Ok(v) = row.try_get::<Option<String>, _>(index) {
        return Ok(v.map_or(Value::Null, Value::from));
    }
    Err("unsupported_type".to_string())
}

/// Runs one read-only statement.
pub async fn query(pool: &SqlitePool, sql: &str, params: &[Value]) -> Result<Rows, String> {
    if !is_read_only(sql) {
        return Err("read_only".to_string());
    }
    if forbidden(sql) {
        return Err("forbidden_table".to_string());
    }
    // The keyword check is a first filter; SQLite itself enforces read-only
    // on this connection (a `WITH … DELETE` or a second statement after `;`
    // fails with SQLITE_READONLY). query_only is switched off again on every
    // path before the connection goes back to the pool.
    let mut conn = pool.acquire().await.map_err(|e| db_error(&e))?;
    sqlx::query("PRAGMA query_only = ON")
        .execute(&mut *conn)
        .await
        .map_err(|e| db_error(&e))?;
    let fetched = match bind_all(sqlx::query(sqlx::AssertSqlSafe(sql.to_owned())), params) {
        Ok(q) => q.fetch_all(&mut *conn).await.map_err(|e| db_error(&e)),
        Err(e) => Err(e),
    };
    sqlx::query("PRAGMA query_only = OFF")
        .execute(&mut *conn)
        .await
        .map_err(|e| db_error(&e))?;
    let rows = fetched?;
    let mut out = Vec::with_capacity(rows.len());
    for row in &rows {
        let mut object = Map::new();
        for (index, column) in row.columns().iter().enumerate() {
            object.insert(column.name().to_string(), cell(row, index)?);
        }
        out.push(object);
    }
    Ok(out)
}

/// Runs the statements in ONE transaction; any error rolls everything back.
/// Returns the rows affected by each statement.
pub async fn run_tx(pool: &SqlitePool, stmts: &[Stmt]) -> Result<Vec<u64>, String> {
    if stmts.iter().any(|stmt| forbidden(&stmt.sql)) {
        return Err("forbidden_table".to_string());
    }
    let mut tx = pool.begin().await.map_err(|e| db_error(&e))?;
    let mut affected = Vec::with_capacity(stmts.len());
    for stmt in stmts {
        let result = bind_all(
            sqlx::query(sqlx::AssertSqlSafe(stmt.sql.clone())),
            &stmt.params,
        )?
        .execute(&mut *tx)
        .await
        .map_err(|e| db_error(&e))?;
        affected.push(result.rows_affected());
    }
    tx.commit().await.map_err(|e| db_error(&e))?;
    Ok(affected)
}

#[tauri::command]
pub async fn db_query(
    state: tauri::State<'_, Db>,
    sql: String,
    params: Vec<Value>,
) -> Result<Rows, String> {
    let _open = state.enter().await?;
    query(&state.pool(), &sql, &params).await
}

#[tauri::command]
pub async fn db_tx(state: tauri::State<'_, Db>, stmts: Vec<Stmt>) -> Result<Vec<u64>, String> {
    let _open = state.enter().await?;
    run_tx(&state.pool(), &stmts).await
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    async fn memory_pool() -> SqlitePool {
        let dir = std::env::temp_dir().join(format!(
            "azm-desk-db-{}-{}",
            std::process::id(),
            uuid_like()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        open(&dir.join("t.db")).await.unwrap()
    }

    fn uuid_like() -> u128 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    }

    fn stmt(sql: &str, params: Vec<Value>) -> Stmt {
        Stmt {
            sql: sql.to_string(),
            params,
        }
    }

    #[test]
    fn utc_stamps_are_calendar_correct() {
        assert_eq!(utc_stamp(0), "19700101-000000");
        assert_eq!(utc_stamp(1_765_300_000), "20251209-170640");
        assert_eq!(utc_stamp(951_782_400), "20000229-000000");
        assert_eq!(utc_stamp(1_798_761_599), "20261231-235959");
    }

    #[test]
    fn migrations_are_idempotent() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            migrate(&pool).await.unwrap();
            let rows = query(
                &pool,
                "SELECT version FROM _migrations ORDER BY version",
                &[],
            )
            .await
            .unwrap();
            assert_eq!(rows.len(), MIGRATIONS.len());
            // (staff_pins is off limits to `query`: ask the pool directly.)
            let tables: i64 = sqlx::query_scalar(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name IN ('customers','outbox','desk_meta','staff_pins','settings','staff_events')",
            )
            .fetch_one(&pool)
            .await
            .unwrap();
            assert_eq!(tables, 6);
        });
    }

    #[test]
    fn a_database_from_w0_is_adopted() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            sqlx::raw_sql(MIGRATIONS[0].2).execute(&pool).await.unwrap();
            migrate(&pool).await.unwrap();
            assert_eq!(
                query(&pool, "SELECT count(*) AS n FROM _migrations", &[])
                    .await
                    .unwrap()[0]["n"],
                json!(MIGRATIONS.len())
            );
        });
    }

    #[test]
    fn tx_rolls_back_on_error_without_leaking_values() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            let secret = "super-secret-value";
            let stmts = [
                stmt(
                    "INSERT INTO desk_meta (key, value) VALUES (?, ?)",
                    vec![json!("a"), json!(secret)],
                ),
                stmt(
                    "INSERT INTO desk_meta (key, value) VALUES (?, ?)",
                    vec![json!("a"), json!(secret)],
                ),
            ];
            let error = run_tx(&pool, &stmts).await.unwrap_err();
            assert_eq!(error, "unique");
            assert!(!error.contains(secret));
            let rows = query(
                &pool,
                "SELECT * FROM desk_meta WHERE key <> 'min_binary'",
                &[],
            )
            .await
            .unwrap();
            assert!(rows.is_empty(), "nothing is written");
            // The pool still works afterwards.
            let ok = run_tx(
                &pool,
                &[stmt(
                    "INSERT INTO desk_meta (key, value) VALUES (?, ?)",
                    vec![json!("b"), json!("c")],
                )],
            )
            .await
            .unwrap();
            assert_eq!(ok, vec![1]);
        });
    }

    #[test]
    fn deferred_foreign_keys_are_checked_at_commit() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            let bad = stmt(
                "INSERT INTO check_in_voids (id, created_at, tx_id, check_in_id, reason) VALUES ('v', 1, 't', 'missing', 'r')",
                vec![],
            );
            assert_eq!(run_tx(&pool, &[bad]).await.unwrap_err(), "foreign_key");
            assert!(query(&pool, "SELECT 1 FROM check_in_voids", &[])
                .await
                .unwrap()
                .is_empty());
        });
    }

    #[test]
    fn query_rejects_writes() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            for sql in [
                "INSERT INTO desk_meta (key, value) VALUES ('a', 'b')",
                "DELETE FROM desk_meta",
                "PRAGMA writable_schema = 1",
                "  -- select\n DROP TABLE desk_meta",
                "/* select */ UPDATE desk_meta SET value = 'x'",
                "",
            ] {
                assert_eq!(
                    query(&pool, sql, &[]).await.unwrap_err(),
                    "read_only",
                    "{sql}"
                );
            }
            assert!(is_read_only("  SeLeCt 1"));
            assert!(is_read_only("-- c\nWITH x AS (SELECT 1) SELECT * FROM x"));
        });
    }

    #[test]
    fn query_only_blocks_writes_hidden_behind_select_or_with() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            run_tx(
                &pool,
                &[stmt(
                    "INSERT INTO desk_meta (key, value) VALUES ('keep', 'me')",
                    vec![],
                )],
            )
            .await
            .unwrap();
            for sql in [
                "WITH x AS (SELECT 1) DELETE FROM desk_meta",
                "SELECT 1; DELETE FROM desk_meta",
            ] {
                assert!(query(&pool, sql, &[]).await.is_err(), "{sql}");
            }
            let rows = query(&pool, "SELECT value FROM desk_meta WHERE key = 'keep'", &[])
                .await
                .unwrap();
            assert_eq!(rows.len(), 1);
            // query_only is off again: normal writes still work afterwards.
            run_tx(
                &pool,
                &[stmt(
                    "INSERT INTO desk_meta (key, value) VALUES ('after', 'ok')",
                    vec![],
                )],
            )
            .await
            .unwrap();
        });
    }

    #[test]
    fn file_and_settings_statements_are_refused() {
        for sql in [
            "ATTACH DATABASE 'x.db' AS x",
            "detach x",
            "VACUUM INTO 'copy.db'",
            "PRAGMA foreign_keys = OFF",
            "SELECT load_extension('evil')",
            "INSERT INTO desk_meta (key, value) VALUES ('a', 'b'); PRAGMA query_only = OFF",
        ] {
            assert!(forbidden(sql), "{sql}");
        }
        for sql in [
            "SELECT * FROM desk_meta",
            "SELECT attached_at FROM customers",
            "INSERT INTO desk_meta (key, value) VALUES ('vacuumed', 'no')",
        ] {
            assert!(!forbidden(sql), "{sql}");
        }
    }

    #[test]
    fn the_pin_table_is_off_limits_to_the_webview() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            for sql in [
                "SELECT * FROM staff_pins",
                "select hash from STAFF_PINS",
                "SELECT * FROM \"staff_pins\"",
                "SELECT * FROM [staff_pins]",
                "SELECT * FROM `staff_pins`",
                "WITH x AS (SELECT hash FROM main.staff_pins) SELECT * FROM x",
            ] {
                assert_eq!(
                    query(&pool, sql, &[]).await.unwrap_err(),
                    "forbidden_table",
                    "{sql}"
                );
            }
            for sql in [
                "INSERT INTO staff_pins (staff_id, hash) VALUES ('a', 'b')",
                "UPDATE \"Staff_Pins\" SET failed = 0",
                "DELETE FROM staff_pins",
            ] {
                let stmts = [
                    stmt(
                        "INSERT INTO desk_meta (key, value) VALUES ('x', 'y')",
                        vec![],
                    ),
                    stmt(sql, vec![]),
                ];
                assert_eq!(
                    run_tx(&pool, &stmts).await.unwrap_err(),
                    "forbidden_table",
                    "{sql}"
                );
            }
            // Nothing from the refused batch was written.
            assert!(query(
                &pool,
                "SELECT * FROM desk_meta WHERE key <> 'min_binary'",
                &[]
            )
            .await
            .unwrap()
            .is_empty());
        });
    }

    #[test]
    fn values_round_trip_with_their_types() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            let hostile = "x'); DROP TABLE desk_meta; --";
            run_tx(
                &pool,
                &[stmt(
                    "INSERT INTO desk_meta (key, value) VALUES (?, ?)",
                    vec![json!("k"), json!(hostile)],
                )],
            )
            .await
            .unwrap();
            let rows = query(
                &pool,
                "SELECT value, 7 AS i, 1.5 AS r, NULL AS n FROM desk_meta WHERE key = ?",
                &[json!("k")],
            )
            .await
            .unwrap();
            assert_eq!(rows[0]["value"], json!(hostile));
            assert_eq!(rows[0]["i"], json!(7));
            assert_eq!(rows[0]["r"], json!(1.5));
            assert_eq!(rows[0]["n"], Value::Null);
            let blob = query(&pool, "SELECT x'00' AS b", &[]).await.unwrap_err();
            assert_eq!(blob, "unsupported_type");
            assert_eq!(
                query(&pool, "SELECT ?", &[json!([1])]).await.unwrap_err(),
                "bad_param"
            );
        });
    }

    #[test]
    fn migrate_stores_the_highest_min_binary_and_never_lowers_it() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            assert_eq!(min_binary(&pool).await, MIN_BINARY);
            let stored = |pool: &SqlitePool| {
                let pool = pool.clone();
                async move {
                    sqlx::query_scalar::<_, String>(
                        "SELECT value FROM desk_meta WHERE key = 'min_binary'",
                    )
                    .fetch_one(&pool)
                    .await
                    .unwrap()
                }
            };
            assert_eq!(stored(&pool).await, MIN_BINARY);
            // A newer build raised it: an older build opening the database keeps it.
            sqlx::query("UPDATE desk_meta SET value = '99.1.0' WHERE key = 'min_binary'")
                .execute(&pool)
                .await
                .unwrap();
            migrate(&pool).await.unwrap();
            assert_eq!(stored(&pool).await, "99.1.0");
            assert_eq!(min_binary(&pool).await, "99.1.0");
            // A lower or odd stored value is replaced by this build's.
            for odd in ["0.0.1", "garbage", ""] {
                sqlx::query("UPDATE desk_meta SET value = ? WHERE key = 'min_binary'")
                    .bind(odd)
                    .execute(&pool)
                    .await
                    .unwrap();
                migrate(&pool).await.unwrap();
                assert_eq!(stored(&pool).await, MIN_BINARY, "{odd:?}");
            }
        });
    }

    fn state_with_pool(pool: SqlitePool) -> Db {
        let dir = std::env::temp_dir().join(format!("azm-desk-fence-{}", uuid_like()));
        std::fs::create_dir_all(&dir).unwrap();
        Db::new(pool, dir.join("t.db"), dir)
    }

    #[test]
    fn after_closing_every_command_gets_closing() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            let db = state_with_pool(pool);
            assert!(db.enter().await.is_ok());
            db.close_for_update().await;
            assert_eq!(db.enter().await.err().as_deref(), Some("closing"));
            assert_eq!(db.enter().await.err().as_deref(), Some("closing"));
            assert!(db.pool().is_closed(), "the pool is closed");
        });
    }

    #[test]
    fn the_fence_waits_for_calls_in_flight() {
        tauri::async_runtime::block_on(async {
            let pool = memory_pool().await;
            migrate(&pool).await.unwrap();
            let db = std::sync::Arc::new(state_with_pool(pool));
            let finished = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
            // A call in flight: holds the shared guard for a while.
            let open = db.enter().await.unwrap();
            let closer = {
                let (db, finished) = (db.clone(), finished.clone());
                tauri::async_runtime::spawn(async move {
                    db.close_for_update().await;
                    finished.store(true, std::sync::atomic::Ordering::SeqCst);
                })
            };
            // Give the closer every chance to run: it must still be waiting.
            for _ in 0..20 {
                tauri::async_runtime::spawn(async {}).await.unwrap();
            }
            assert!(
                !finished.load(std::sync::atomic::Ordering::SeqCst),
                "closed too early"
            );
            assert!(!db.pool().is_closed());
            drop(open);
            closer.await.unwrap();
            assert!(finished.load(std::sync::atomic::Ordering::SeqCst));
            assert!(db.enter().await.is_err());
        });
    }
}
