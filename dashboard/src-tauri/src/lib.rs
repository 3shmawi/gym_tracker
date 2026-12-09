//! Azm Desk: the Tauri shell of the captain dashboard (docs/features/desk.md).

pub mod migrations;
pub mod smoke;

pub fn run() {
    tauri::Builder::default()
        .plugin(
            tauri_plugin_sql::Builder::default()
                .add_migrations("sqlite:azm_desk.db", migrations::plugin_migrations())
                .build(),
        )
        .run(tauri::generate_context!())
        .expect("error while running Azm Desk");
}
