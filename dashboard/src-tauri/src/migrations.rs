//! The desk database's schema, applied in order by `db::migrate`. Add a new
//! numbered file in `migrations/` and list it here; never edit a migration
//! that has shipped.

/// The lowest desk version that can safely use a database this build has
/// migrated (docs/designs/desk_releases.md 6.8). It only changes together with
/// a migration the previous binary cannot use; `dashboard/scripts/check_migrations.mjs`
/// lints new migrations for that. The release workflow publishes it in
/// `desk-release.json` (`--release-info`).
pub const MIN_BINARY: &str = "0.1.0";

/// `(version, description, sql)`.
pub const MIGRATIONS: &[(i64, &str, &str)] = &[
    (
        1,
        "desk_meta",
        include_str!("../migrations/0001_desk_meta.sql"),
    ),
    (
        2,
        "desk_tables",
        include_str!("../migrations/0002_desk_tables.sql"),
    ),
    (
        3,
        "staff_pins_lock",
        include_str!("../migrations/0003_staff_pins_lock.sql"),
    ),
    (
        4,
        "desk_indexes",
        include_str!("../migrations/0004_desk_indexes.sql"),
    ),
    (
        5,
        "photo_queue",
        include_str!("../migrations/0005_photo_queue.sql"),
    ),
    (
        6,
        "checkin_source",
        include_str!("../migrations/0006_checkin_source.sql"),
    ),
    (
        7,
        "reminders",
        include_str!("../migrations/0007_reminders.sql"),
    ),
];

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
}
