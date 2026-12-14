// No console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    if std::env::args().any(|a| a == "--smoke") {
        std::process::exit(azm_desk_lib::smoke::run());
    }
    // Release workflow modes (src/smoke.rs): a database in <dir> with one
    // sale, and the same database opened and extended by another build.
    let args: Vec<String> = std::env::args().collect();
    for (flag, run) in [
        ("--smoke-keep", azm_desk_lib::smoke::keep as fn(&str) -> i32),
        ("--smoke-upgrade", azm_desk_lib::smoke::upgrade),
    ] {
        if let Some(index) = args.iter().position(|a| a == flag) {
            std::process::exit(args.get(index + 1).map_or(2, |dir| run(dir)));
        }
    }
    azm_desk_lib::run();
}
