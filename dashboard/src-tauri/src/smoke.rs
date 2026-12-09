//! `azm-desk --smoke`: opens a throw-away SQLite file, applies every
//! migration, writes and reads one row, and exits 0 (or 1). CI runs it on the
//! built binary; it opens no window and touches no real data.

use crate::migrations::MIGRATIONS;
use sqlx::sqlite::{SqliteConnectOptions, SqlitePoolOptions};
use sqlx::Row;

pub fn run() -> i32 {
    let dir = std::env::temp_dir().join(format!("azm-desk-smoke-{}", std::process::id()));
    let result = std::fs::create_dir_all(&dir)
        .map_err(|e| format!("io: {:?}", e.kind()))
        .and_then(|()| tauri::async_runtime::block_on(check(&dir.join("smoke.db"))));
    let _ = std::fs::remove_dir_all(&dir);
    match result {
        Ok(()) => 0,
        Err(kind) => {
            eprintln!("smoke test failed: {kind}");
            1
        }
    }
}

async fn check(path: &std::path::Path) -> Result<(), String> {
    let options = SqliteConnectOptions::new()
        .filename(path)
        .create_if_missing(true);
    let pool = SqlitePoolOptions::new()
        .max_connections(1)
        .connect_with(options)
        .await
        .map_err(|_| "open".to_string())?;
    for &(_, _, sql) in MIGRATIONS {
        sqlx::raw_sql(sql)
            .execute(&pool)
            .await
            .map_err(|_| "migrate".to_string())?;
    }
    sqlx::query("INSERT INTO desk_meta (key, value) VALUES ('smoke', 'ok')")
        .execute(&pool)
        .await
        .map_err(|_| "insert".to_string())?;
    let row = sqlx::query("SELECT value FROM desk_meta WHERE key = 'smoke'")
        .fetch_one(&pool)
        .await
        .map_err(|_| "select".to_string())?;
    let value: String = row.try_get("value").map_err(|_| "read".to_string())?;
    pool.close().await;
    if value == "ok" {
        Ok(())
    } else {
        Err("mismatch".to_string())
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn smoke_passes() {
        assert_eq!(super::run(), 0);
    }
}
