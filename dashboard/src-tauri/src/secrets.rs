//! Secrets (the desk key and the backup keyring) live in the OS credential
//! store: Windows Credential Manager on the desk, the login keychain in a Mac
//! debug build (`npm run desk:app`). Only the two names below
//! are allowed; values are never logged and never put in an error.

use keyring_core::{Entry, Error};
use std::sync::OnceLock;

/// Credential Manager target prefix.
pub const SERVICE: &str = "com.mohager.azm.desk";

/// The only secret names the webview may touch.
pub const ALLOWED: &[&str] = &["desk_key", "backup_keys"];

fn check(name: &str) -> Result<(), String> {
    if ALLOWED.contains(&name) {
        Ok(())
    } else {
        Err("unknown_secret".to_string())
    }
}

/// Installs the platform store once: Windows Credential Manager, or the macOS
/// login keychain (debug builds for testing; the desk ships on Windows).
/// Elsewhere every secret call fails with `secret_store`.
fn store_ready() -> bool {
    static READY: OnceLock<bool> = OnceLock::new();
    *READY.get_or_init(|| {
        #[cfg(windows)]
        {
            match windows_native_keyring_store::Store::new() {
                Ok(store) => {
                    keyring_core::set_default_store(store);
                    true
                }
                Err(_) => false,
            }
        }
        #[cfg(target_os = "macos")]
        {
            match apple_native_keyring_store::keychain::Store::new() {
                Ok(store) => {
                    keyring_core::set_default_store(store);
                    true
                }
                Err(_) => false,
            }
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        {
            false
        }
    })
}

fn entry(name: &str) -> Result<Entry, String> {
    check(name)?;
    if !store_ready() {
        return Err("secret_store".to_string());
    }
    Entry::new(SERVICE, name).map_err(|_| "secret_store".to_string())
}

pub fn get(name: &str) -> Result<Option<String>, String> {
    match entry(name)?.get_password() {
        Ok(value) => Ok(Some(value)),
        Err(Error::NoEntry) => Ok(None),
        Err(_) => Err("secret_store".to_string()),
    }
}

pub fn set(name: &str, value: &str) -> Result<(), String> {
    entry(name)?
        .set_password(value)
        .map_err(|_| "secret_store".to_string())
}

pub fn delete(name: &str) -> Result<(), String> {
    match entry(name)?.delete_credential() {
        Ok(()) | Err(Error::NoEntry) => Ok(()),
        Err(_) => Err("secret_store".to_string()),
    }
}

#[tauri::command]
pub fn secret_get(name: String) -> Result<Option<String>, String> {
    get(&name)
}

#[tauri::command]
pub fn secret_set(name: String, value: String) -> Result<(), String> {
    set(&name, &value)
}

#[tauri::command]
pub fn secret_delete(name: String) -> Result<(), String> {
    delete(&name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_two_names_are_allowed() {
        assert!(check("desk_key").is_ok());
        assert!(check("backup_keys").is_ok());
        for name in ["", "DESK_KEY", "desk_key ", "owner_pin", "../desk_key", "a"] {
            assert_eq!(check(name).unwrap_err(), "unknown_secret", "{name}");
            assert_eq!(get(name).unwrap_err(), "unknown_secret");
            assert_eq!(set(name, "x").unwrap_err(), "unknown_secret");
            assert_eq!(delete(name).unwrap_err(), "unknown_secret");
        }
    }
}
