//! The desk database's schema, applied in order by `db::migrate`. Add a new
//! numbered file in `migrations/` and list it here; never edit a migration
//! that has shipped.

/// The lowest desk version that can safely use a database this build has
/// migrated (docs/designs/desk_releases.md 6.8). It only changes together with
/// a migration the previous binary cannot use; `dashboard/scripts/check_migrations.mjs`
/// lints new migrations for that. The release workflow publishes it in
/// `desk-release.json` (`--release-info`).
pub const MIN_BINARY: &str = "0.1.0";

/// The higher of two desk versions (`X.Y.Z`): `stored` (if it parses) or
/// `own`. A value that does not parse never wins.
pub fn higher_binary(stored: Option<&str>, own: &str) -> String {
    let parse = |text: &str| semver::Version::parse(text).ok();
    match (stored.and_then(parse), parse(own)) {
        (Some(a), Some(b)) if a > b => a.to_string(),
        _ => own.to_string(),
    }
}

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
    (
        8,
        "report_indexes",
        include_str!("../migrations/0008_report_indexes.sql"),
    ),
    (
        9,
        "reminders_inactive",
        include_str!("../migrations/0009_reminders_inactive.sql"),
    ),
    (
        10,
        "member_requests",
        include_str!("../migrations/0010_member_requests.sql"),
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

    #[test]
    fn the_higher_binary_wins_and_odd_values_never_do() {
        assert_eq!(higher_binary(None, "0.1.0"), "0.1.0");
        assert_eq!(higher_binary(Some("0.2.0"), "0.1.0"), "0.2.0");
        assert_eq!(higher_binary(Some("0.1.0"), "0.2.0"), "0.2.0");
        assert_eq!(higher_binary(Some("1.10.0"), "1.9.0"), "1.10.0");
        for odd in ["", "x", "1.2", "1.2.3.4", "-1.0.0"] {
            assert_eq!(higher_binary(Some(odd), "0.1.0"), "0.1.0", "{odd:?}");
        }
    }
}
