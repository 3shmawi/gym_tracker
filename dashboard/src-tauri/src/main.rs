// No console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    if std::env::args().any(|a| a == "--smoke") {
        std::process::exit(azm_desk_lib::smoke::run());
    }
    azm_desk_lib::run();
}
