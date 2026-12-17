//! Azm Desk: the Tauri shell of the captain dashboard (docs/features/desk.md).

pub mod backup;
pub mod card_image;
pub mod chain;
pub mod db;
pub mod migrations;
pub mod photo;
pub mod pin;
pub mod release;
pub mod secrets;
pub mod smoke;
pub mod update;
pub mod whatsapp;

use tauri::Manager;

pub fn run() {
    #[allow(unused_mut)] // only the self-update test build changes it
    let mut context = tauri::generate_context!();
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
    // The self-update test (docs/designs/desk_releases.md 6.10): no window, and
    // the marker file the CI waits for. This mode does not exist in a release build.
    #[cfg(feature = "update-selftest")]
    let selftest = update::selftest::marker(&args, "--self-update-test")
        .map(|marker| (marker, false))
        .or_else(|| {
            update::selftest::marker(&args, "--self-update-test-refuse")
                .map(|marker| (marker, true))
        });
    #[cfg(feature = "update-selftest")]
    if selftest.is_some() {
        context.config_mut().app.windows.clear();
    }
    tauri::Builder::default()
        // The updater plugin is used from Rust only (src/update.rs): its own
        // commands answer nothing to the webview, whose capability is exactly
        // `core:default`.
        .plugin(tauri_plugin_updater::Builder::new().build())
        .setup(move |app| {
            let dir = app.path().app_data_dir()?;
            std::fs::create_dir_all(&dir)?;
            backup::clean_tmp(&dir);
            let path = dir.join("azm_desk.db");
            let pool = tauri::async_runtime::block_on(async {
                let pool = db::open(&path).await?;
                db::migrate(&pool).await?;
                Ok::<_, String>(pool)
            })?;
            app.manage(db::Db::new(pool, path, dir.clone()));
            app.manage(backup::Held::default());
            update::init(app, &dir);
            #[cfg(feature = "update-selftest")]
            if let Some((marker, refuse)) = &selftest {
                update::selftest::spawn(app.handle().clone(), marker.clone(), *refuse);
            }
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
            card_image::save_card_image,
            update::update_status,
            update::update_check,
            update::update_download,
            update::update_install,
            update::update_take_outcome,
        ])
        .run(context)
        .expect("error while running Azm Desk");
}
