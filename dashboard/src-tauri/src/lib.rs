//! Azm Desk: the Tauri shell of the captain dashboard (docs/features/desk.md).

pub mod chain;
pub mod db;
pub mod migrations;
pub mod secrets;
pub mod smoke;

use tauri::Manager;

pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            let dir = app.path().app_data_dir()?;
            std::fs::create_dir_all(&dir)?;
            let pool = tauri::async_runtime::block_on(async {
                let pool = db::open(&dir.join("azm_desk.db")).await?;
                db::migrate(&pool).await?;
                Ok::<_, String>(pool)
            })?;
            app.manage(db::Db(pool));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            db::db_query,
            db::db_tx,
            secrets::secret_get,
            secrets::secret_set,
            secrets::secret_delete,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Azm Desk");
}
