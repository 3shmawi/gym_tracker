//! Azm Desk: the Tauri shell of the captain dashboard (docs/features/desk.md).

pub mod backup;
pub mod chain;
pub mod db;
pub mod migrations;
pub mod photo;
pub mod pin;
pub mod release;
pub mod secrets;
pub mod smoke;
pub mod whatsapp;

use tauri::Manager;

pub fn run() {
    let context = tauri::generate_context!();
    // `--release-info <file>`: for the release workflow, no window (the
    // release exe has no console, so the answer goes to a file).
    let args: Vec<String> = std::env::args().collect();
    if let Some(index) = args.iter().position(|a| a == "--release-info") {
        let code = match args.get(index + 1) {
            Some(path) => release::write(path, &context.package_info().version.to_string()),
            None => 2,
        };
        std::process::exit(code);
    }
    tauri::Builder::default()
        .setup(|app| {
            let dir = app.path().app_data_dir()?;
            std::fs::create_dir_all(&dir)?;
            backup::clean_tmp(&dir);
            let path = dir.join("azm_desk.db");
            let pool = tauri::async_runtime::block_on(async {
                let pool = db::open(&path).await?;
                db::migrate(&pool).await?;
                Ok::<_, String>(pool)
            })?;
            app.manage(db::Db::new(pool, path, dir));
            app.manage(backup::Held::default());
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            db::db_query,
            db::db_tx,
            pin::pin_set,
            pin::pin_verify,
            pin::pin_has,
            pin::pin_clear,
            pin::db_integrity_check,
            secrets::secret_get,
            secrets::secret_set,
            secrets::secret_delete,
            backup::backup_snapshot_make,
            backup::backup_take,
            backup::backup_restore_snapshot,
            backup::backup_local_make,
            backup::backup_local_list,
            backup::backup_local_restore,
            photo::photo_save,
            photo::photo_read,
            photo::photo_delete,
            photo::photo_list,
            whatsapp::open_whatsapp,
        ])
        .run(context)
        .expect("error while running Azm Desk");
}
