//! `azm-desk --release-info <file>`: what the release workflow needs to know
//! about a build, written to a file because the release exe has no console
//! (`windows_subsystem = "windows"`). The workflow checks that `version` is
//! the version it injected, and compares `migrations` with the previous
//! release's (no migration may disappear or change once shipped).
//! docs/designs/desk_releases.md 6.3.

use crate::migrations::{MIGRATIONS, MIN_BINARY};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

/// Bumped when a new `--smoke-*` mode is added: a release whose info has
/// `smoke_modes >= 1` can be driven by the upgrade and downgrade checks.
const SMOKE_MODES: u32 = 1;

/// SHA-256 of a migration with CRLF read as LF, so a Windows checkout with
/// `autocrlf` hashes like a Linux one (dashboard/scripts/check_migrations.mjs
/// does the same).
fn migration_hash(sql: &str) -> String {
    let normalized = sql.replace("\r\n", "\n");
    Sha256::digest(normalized.as_bytes())
        .iter()
        .fold(String::new(), |mut out, byte| {
            out.push_str(&format!("{byte:02x}"));
            out
        })
}

/// The release info of this build.
pub fn info(version: &str) -> Value {
    let migrations: Vec<Value> = MIGRATIONS
        .iter()
        .map(|&(number, _, sql)| json!({"version": number, "sha256": migration_hash(sql)}))
        .collect();
    json!({
        "version": version,
        "min_binary": MIN_BINARY,
        "smoke_modes": SMOKE_MODES,
        "migrations": migrations,
    })
}

/// Writes the info to `path`. Returns the process exit code.
pub fn write(path: &str, version: &str) -> i32 {
    match std::fs::write(path, format!("{}\n", info(version))) {
        Ok(()) => 0,
        Err(_) => 1,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_every_migration_with_a_sha256() {
        let value = info("1.2.3");
        assert_eq!(value["version"], "1.2.3");
        assert_eq!(value["min_binary"], MIN_BINARY);
        assert_eq!(value["smoke_modes"], 1);
        let list = value["migrations"].as_array().unwrap();
        assert_eq!(list.len(), MIGRATIONS.len());
        for (entry, &(number, _, _)) in list.iter().zip(MIGRATIONS) {
            assert_eq!(entry["version"], number);
            let hash = entry["sha256"].as_str().unwrap();
            assert_eq!(hash.len(), 64);
            assert!(hash
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)));
        }
    }

    #[test]
    fn crlf_and_lf_hash_the_same() {
        assert_eq!(migration_hash("a\r\nb\r\n"), migration_hash("a\nb\n"));
        assert_ne!(migration_hash("a\nb\n"), migration_hash("a\nc\n"));
        // Known value: SHA-256("abc").
        assert_eq!(
            migration_hash("abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[test]
    fn writes_the_file() {
        let path =
            std::env::temp_dir().join(format!("azm-release-info-{}.json", std::process::id()));
        assert_eq!(write(path.to_str().unwrap(), "0.1.0"), 0);
        let text = std::fs::read_to_string(&path).unwrap();
        let _ = std::fs::remove_file(&path);
        let parsed: Value = serde_json::from_str(&text).unwrap();
        assert_eq!(parsed["version"], "0.1.0");
        assert_eq!(write("/nonexistent-dir-azm/x.json", "0.1.0"), 1);
    }

    #[test]
    fn min_binary_is_a_plain_version() {
        let parts: Vec<&str> = MIN_BINARY.split('.').collect();
        assert_eq!(parts.len(), 3);
        assert!(parts.iter().all(|p| p.parse::<u32>().is_ok()));
    }
}
