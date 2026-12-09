//! The desk database's schema, applied in order. Add a new numbered file in
//! `migrations/` and list it here; never edit a migration that has shipped.

use tauri_plugin_sql::{Migration, MigrationKind};

/// `(version, description, sql)`.
pub const MIGRATIONS: &[(i64, &str, &str)] = &[(
    1,
    "desk_meta",
    include_str!("../migrations/0001_desk_meta.sql"),
)];

pub fn plugin_migrations() -> Vec<Migration> {
    MIGRATIONS
        .iter()
        .map(|&(version, description, sql)| Migration {
            version,
            description,
            sql,
            kind: MigrationKind::Up,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_start_at_one_and_increase() {
        let mut previous = 0;
        for &(version, _, sql) in MIGRATIONS {
            assert!(version > previous, "versions must strictly increase");
            assert!(!sql.trim().is_empty());
            previous = version;
        }
        assert_eq!(MIGRATIONS[0].0, 1);
    }

    #[test]
    fn plugin_gets_every_migration() {
        assert_eq!(plugin_migrations().len(), MIGRATIONS.len());
    }
}
