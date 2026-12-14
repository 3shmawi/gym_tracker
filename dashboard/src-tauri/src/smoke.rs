//! `azm-desk --smoke`: opens a throw-away SQLite file, applies every
//! migration with the shared runner, writes one sale tx (customer, product,
//! sale, sale line, stock move, payment) as rows plus outbox ops with a hash
//! chain, then verifies the chain from GENESIS and the row counts. Exits 0
//! (or 1). CI runs it on the built binary; it opens no window and touches no
//! real data.
//!
//! Two more modes serve the release workflow (.github/workflows/desk-release.yml):
//! `--smoke-keep <dir>` makes a database in `<dir>` holding one sale, and
//! `--smoke-upgrade <dir>` opens it with this binary (migrate, verify the
//! chain, add one more sale, verify again). The workflow runs keep with the
//! previous build, upgrade with the new one, and upgrade again with the
//! previous one on the migrated database (the downgrade check).

use crate::backup::{self, Keyring};
use crate::chain::{op_hash, GENESIS};
use crate::db::{self, Db, Stmt};
use serde_json::{json, Value};
use sqlx::SqlitePool;
use std::path::Path;

const TX: &str = "0194a1b2-0000-7000-8000-0000000000f1";
/// Each further sale of `--smoke-upgrade` has its own tx, ids (offset by this
/// much per sale) and barcode.
const SECOND_OFFSET: u32 = 100;
const STAFF: &str = "0194a1b2-0000-7000-8000-0000000000a1";

pub fn run() -> i32 {
    let dir = std::env::temp_dir().join(format!("azm-desk-smoke-{}", std::process::id()));
    let result = std::fs::create_dir_all(&dir)
        .map_err(|e| format!("io: {:?}", e.kind()))
        .and_then(|()| tauri::async_runtime::block_on(check(&dir)));
    let _ = std::fs::remove_dir_all(&dir);
    match result {
        Ok(()) => 0,
        Err(kind) => {
            eprintln!("smoke test failed: {kind}");
            1
        }
    }
}

fn id(n: u32) -> String {
    format!("0194a1b2-0000-7000-8000-{n:012x}")
}

/// One sale: ids are fixed, the money adds up (2 x 5000 = 10000, paid cash).
fn sale_ops(offset: u32, tx: &str, barcode: &str) -> Vec<(&'static str, Value)> {
    let common = |n: u32| json!({"id": id(offset + n), "created_at": 1_765_300_000_000_i64 + i64::from(offset + n), "staff_id": STAFF, "tx_id": tx});
    let with = |n: u32, extra: Value| {
        let mut row = common(n);
        let map = row.as_object_mut().expect("object");
        for (k, v) in extra.as_object().expect("object") {
            map.insert(k.clone(), v.clone());
        }
        row
    };
    vec![
        (
            "customers",
            with(
                1,
                json!({"name": "Mona", "phone": null, "barcode": barcode, "source": "desk", "updated_at": 1_765_300_000_000_i64}),
            ),
        ),
        (
            "products",
            with(
                2,
                json!({"name": "Water", "barcode": null, "price": 5000, "cost": null, "low_stock_level": null, "active": 1, "updated_at": 1_765_300_000_000_i64}),
            ),
        ),
        (
            "sales",
            with(
                3,
                json!({"customer_id": id(offset + 1), "kind": "sale", "void_of": null, "on_credit": 0, "cash_session_id": null, "business_date": "2026-12-09"}),
            ),
        ),
        (
            "sale_lines",
            with(
                4,
                json!({"sale_id": id(offset + 3), "product_id": id(offset + 2), "qty": 2, "unit_price": 5000, "discount": 0, "agreed_price": 10000}),
            ),
        ),
        (
            "stock_moves",
            with(
                5,
                json!({"product_id": id(offset + 2), "qty": -2, "kind": "sale", "unit_cost": null, "sale_id": id(offset + 3)}),
            ),
        ),
        (
            "payments",
            with(
                6,
                json!({"customer_id": id(offset + 1), "kind": "payment", "amount": 10000, "method": "cash", "subscription_id": null, "sale_id": id(offset + 3), "refund_of": null, "cash_session_id": null, "business_date": "2026-12-09", "source": "desk"}),
            ),
        ),
    ]
}

fn to_param(value: &Value) -> Value {
    value.clone()
}

/// The statements of one tx: each row, its outbox op, and the chain tip.
/// `prev` and `first_seq` continue an existing chain (GENESIS and 1 for the
/// first tx).
fn stmts(
    ops: &[(&'static str, Value)],
    tx: &str,
    mut prev: String,
    first_seq: usize,
) -> Result<Vec<Stmt>, String> {
    let mut out = Vec::new();
    for (index, (table, row)) in ops.iter().enumerate() {
        let seq = i64::try_from(first_seq + index).map_err(|_| "seq")?;
        let map = row.as_object().ok_or("row")?;
        let columns: Vec<String> = map.keys().map(|k| format!("\"{k}\"")).collect();
        let marks = vec!["?"; map.len()].join(", ");
        out.push(Stmt {
            sql: format!(
                "INSERT INTO \"{table}\" ({}) VALUES ({marks})",
                columns.join(", ")
            ),
            params: map.values().map(to_param).collect(),
        });
        let hash = op_hash(&prev, tx, seq, table, "insert", row)?;
        out.push(Stmt {
            sql: "INSERT INTO outbox (seq, tx_id, \"table\", action, \"row\", prev_hash, hash, created_at) \
                  VALUES (?, ?, ?, 'insert', ?, ?, ?, ?)"
                .to_string(),
            params: vec![
                json!(seq),
                json!(tx),
                json!(table),
                json!(row.to_string()),
                json!(prev),
                json!(hash),
                json!(1_765_300_000_000_i64),
            ],
        });
        prev = hash;
    }
    out.push(Stmt {
        sql: "INSERT OR REPLACE INTO desk_meta (key, value) VALUES ('chain_seq', ?), ('chain_hash', ?)"
            .to_string(),
        params: vec![json!((first_seq + ops.len() - 1).to_string()), json!(prev)],
    });
    Ok(out)
}

async fn count(pool: &SqlitePool, table: &str) -> Result<i64, String> {
    let rows = db::query(pool, &format!("SELECT count(*) AS n FROM \"{table}\""), &[]).await?;
    rows[0]["n"].as_i64().ok_or_else(|| "count".to_string())
}

async fn new_db(path: &Path, dir: &Path) -> Result<Db, String> {
    let pool = db::open(path).await?;
    db::migrate(&pool).await?;
    Ok(Db::new(pool, path.to_path_buf(), dir.to_path_buf()))
}

async fn check(dir: &Path) -> Result<(), String> {
    let path = dir.join("smoke.db");
    let live = new_db(&path, dir).await?;
    let pool = live.pool();
    db::migrate(&pool).await?; // idempotent

    let ops = sale_ops(0, TX, "A00000001");
    db::run_tx(&pool, &stmts(&ops, TX, GENESIS.to_string(), 1)?).await?;

    for (table, _) in &ops {
        if count(&pool, table).await? != 1 {
            return Err(format!("rows: {table}"));
        }
    }
    verify_chain(&pool, 6).await?;

    // A tx with a broken reference must roll back whole.
    let bad = [Stmt {
        sql: "INSERT INTO check_in_voids (id, created_at, tx_id, check_in_id, reason) VALUES ('v', 1, 't', 'none', 'r')".to_string(),
        params: vec![],
    }];
    if db::run_tx(&pool, &bad).await.is_ok() || count(&pool, "check_in_voids").await? != 0 {
        return Err("rollback".to_string());
    }

    backup_round_trip(&live, dir).await?;
    live.pool().close().await;
    Ok(())
}

/// Verifies the whole outbox chain from GENESIS: `total` ops, consecutive
/// seq, every link and hash, and the tip stored in `desk_meta`. Returns the tip.
async fn verify_chain(pool: &SqlitePool, total: usize) -> Result<String, String> {
    if count(pool, "outbox").await? != i64::try_from(total).map_err(|_| "total")? {
        return Err("outbox count".to_string());
    }
    let rows = db::query(
        pool,
        "SELECT seq, tx_id, \"table\" AS tbl, action, \"row\" AS body, prev_hash, hash FROM outbox ORDER BY seq",
        &[],
    )
    .await?;
    let mut prev = GENESIS.to_string();
    for (index, row) in rows.iter().enumerate() {
        let text = |key: &str| row[key].as_str().ok_or_else(|| format!("column {key}"));
        let seq = row["seq"].as_i64().ok_or("seq")?;
        if seq != i64::try_from(index + 1).map_err(|_| "seq")? || text("prev_hash")? != prev {
            return Err("chain link".to_string());
        }
        let body: Value = serde_json::from_str(text("body")?).map_err(|_| "row json")?;
        let hash = op_hash(
            &prev,
            text("tx_id")?,
            seq,
            text("tbl")?,
            text("action")?,
            &body,
        )?;
        if hash != text("hash")? {
            return Err("chain hash".to_string());
        }
        prev = hash;
    }
    let tip = db::query(
        pool,
        "SELECT value FROM desk_meta WHERE key = 'chain_hash'",
        &[],
    )
    .await?;
    if tip.first().and_then(|r| r["value"].as_str()) != Some(prev.as_str()) {
        return Err("chain tip".to_string());
    }
    Ok(prev)
}

/// `--smoke-keep <dir>`: a database in `dir` with one sale, left on disk.
pub fn keep(dir: &str) -> i32 {
    report(tauri::async_runtime::block_on(keep_check(Path::new(dir))))
}

/// `--smoke-upgrade <dir>`: opens the database `--smoke-keep` made (maybe
/// with an older binary), migrates it, verifies the chain, adds one more sale
/// and verifies again. It works on a database of any number of sales, so the
/// downgrade run (the previous binary on a newer database) passes too.
pub fn upgrade(dir: &str) -> i32 {
    report(tauri::async_runtime::block_on(upgrade_check(Path::new(
        dir,
    ))))
}

fn report(result: Result<(), String>) -> i32 {
    match result {
        Ok(()) => 0,
        Err(kind) => {
            eprintln!("smoke test failed: {kind}");
            1
        }
    }
}

async fn keep_check(dir: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dir).map_err(|e| format!("io: {:?}", e.kind()))?;
    let path = dir.join("smoke.db");
    if path.exists() {
        return Err("database exists".to_string());
    }
    let live = new_db(&path, dir).await?;
    let pool = live.pool();
    let ops = sale_ops(0, TX, "A00000001");
    db::run_tx(&pool, &stmts(&ops, TX, GENESIS.to_string(), 1)?).await?;
    verify_chain(&pool, 6).await?;
    pool.close().await;
    Ok(())
}

async fn upgrade_check(dir: &Path) -> Result<(), String> {
    let path = dir.join("smoke.db");
    if !path.exists() {
        return Err("no database".to_string());
    }
    let live = new_db(&path, dir).await?; // migrates what is missing
    let pool = live.pool();
    // Every earlier run (keep, an upgrade, a downgrade run) left one sale of
    // six ops: this run adds the next one.
    let ops_so_far = usize::try_from(count(&pool, "outbox").await?).map_err(|_| "count")?;
    if ops_so_far < 6 || ops_so_far % 6 != 0 {
        return Err("outbox count".to_string());
    }
    let sales = ops_so_far / 6;
    let tip = verify_chain(&pool, ops_so_far).await?;
    for table in ["customers", "products", "sales", "payments"] {
        if count(&pool, table).await? != i64::try_from(sales).map_err(|_| "count")? {
            return Err(format!("rows: {table}"));
        }
    }
    let n = u32::try_from(sales).map_err(|_| "count")?;
    let tx = format!("0194a1b2-0000-7000-8000-{:012x}", 0xf1 + u64::from(n));
    let ops = sale_ops(SECOND_OFFSET * n, &tx, &format!("A{:08}", n + 1));
    db::run_tx(&pool, &stmts(&ops, &tx, tip, ops_so_far + 1)?).await?;
    verify_chain(&pool, ops_so_far + 6).await?;
    for table in ["customers", "products", "sales", "payments"] {
        if count(&pool, table).await? != i64::from(n) + 1 {
            return Err(format!("rows after the new sale: {table}"));
        }
    }
    pool.close().await;
    Ok(())
}

/// Meta keys a copy or a restore adds or changes on purpose.
fn skipped(key: &str, snapshot: bool) -> bool {
    key.starts_with("snapshot_")
        || matches!(key, "local_restore" | "pulled_through" | "pull_include_own")
        || (snapshot && matches!(key, "restore_step" | "chain_seq" | "chain_hash"))
}

/// Every table of `pool` as sorted, serialized rows (desk_meta without the
/// keys a copy changes).
async fn dump(pool: &SqlitePool, snapshot: bool) -> Result<Vec<(String, Vec<String>)>, String> {
    let tables = db::query(
        pool,
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
        &[],
    )
    .await?;
    let mut out = Vec::new();
    for table in &tables {
        let name = table["name"].as_str().ok_or("table name")?;
        let rows = if name == "staff_pins" {
            // The webview may not read this table: compare everything but
            // the hash, straight from the pool.
            let pins: Vec<(String, i64, Option<i64>, i64)> =
                sqlx::query_as("SELECT staff_id, failed, locked_until, lock_level FROM staff_pins")
                    .fetch_all(pool)
                    .await
                    .map_err(|_| "pins".to_string())?;
            pins.into_iter()
                .map(|(id, failed, until, level)| {
                    let mut row = serde_json::Map::new();
                    row.insert(
                        "row".to_string(),
                        Value::from(format!("{id}{failed}{until:?}{level}")),
                    );
                    row
                })
                .collect()
        } else {
            db::query(pool, &format!("SELECT * FROM \"{name}\""), &[]).await?
        };
        let mut lines: Vec<String> = rows
            .iter()
            .filter(|row| {
                name != "desk_meta" || !skipped(row["key"].as_str().unwrap_or_default(), snapshot)
            })
            .map(|row| Value::Object(row.clone()).to_string())
            .collect();
        lines.sort();
        out.push((name.to_string(), lines));
    }
    Ok(out)
}

/// Makes a copy with a fixed test key and restores it into a second
/// database through the same code as the app, in both restore modes; every
/// table must come back row by row.
async fn backup_round_trip(live: &Db, dir: &Path) -> Result<(), String> {
    let keys = Keyring::from_pairs(vec![("smoke-key".to_string(), [42_u8; 32])]);
    let (sealed, info) = backup::make_copy(live, &keys).await?;
    if info.snapshot_seq != 6 || info.key_id != "smoke-key" {
        return Err("copy info".to_string());
    }
    let expected_local = dump(&live.pool(), false).await?;
    let expected_snapshot = dump(&live.pool(), true).await?;
    for (mode, expected) in [("local", expected_local), ("snapshot", expected_snapshot)] {
        let sub = dir.join(format!("restore-{mode}"));
        std::fs::create_dir_all(&sub).map_err(|_| "io")?;
        let target = new_db(&sub.join("smoke.db"), &sub).await?;
        let restored = if mode == "local" {
            let backups = sub.join("backups");
            std::fs::create_dir_all(&backups).map_err(|_| "io")?;
            std::fs::write(backups.join("1765300000000.azmbak"), &sealed).map_err(|_| "io")?;
            backup::restore_local(&target, &backups, "1765300000000.azmbak", &keys).await?
        } else {
            backup::restore_snapshot(&target, &sealed, &keys).await?
        };
        if restored.snapshot_seq != 6 {
            return Err(format!("restore info: {mode}"));
        }
        if dump(&target.pool(), mode == "snapshot").await? != expected {
            return Err(format!("restore differs: {mode}"));
        }
        target.pool().close().await;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    #[test]
    fn smoke_passes() {
        assert_eq!(super::run(), 0);
    }

    /// keep, then upgrade twice (the second is the "older binary on a newer
    /// database" run): each adds one sale to the same chain.
    #[test]
    fn keep_then_upgrade_then_upgrade_again() {
        let dir = std::env::temp_dir().join(format!("azm-desk-keep-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let path = dir.to_str().unwrap();
        assert_eq!(super::upgrade(path), 1, "no database yet");
        assert_eq!(super::keep(path), 0);
        assert_eq!(super::keep(path), 1, "never overwrites a database");
        assert_eq!(super::upgrade(path), 0);
        assert_eq!(super::upgrade(path), 0);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
