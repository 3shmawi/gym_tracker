//! `save_card_image`: writes the member card PNG (made in the webview) to the user's Downloads
//! folder and answers the file name only.
//!
//! The webview sends the member's barcode (reduced here to a safe file-name part) and the PNG as
//! base64. The folder is always the OS Downloads folder, never a path from JS. The file is created
//! with `create_new`, so nothing is overwritten (`-2`, `-3`... instead). Errors are fixed words
//! (`too_large`, `not_png`, `no_downloads`, `write_failed`); nothing here logs a path or a name.

use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use std::fs::OpenOptions;
use std::io::Write;
use std::path::Path;
use tauri::{AppHandle, Manager};

/// The decoded PNG is at most this big.
pub const MAX_BYTES: usize = 5 * 1024 * 1024;
const PNG_SIGNATURE: [u8; 8] = [0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a];
/// The base64 text of `MAX_BYTES` is never longer than this (checked before decoding).
const MAX_BASE64: usize = MAX_BYTES / 3 * 4 + 8;
const MAX_NAME_PART: usize = 32;
const MAX_NUMBER: u32 = 99;

/// `A-Z a-z 0-9 -` only, at most 32 characters; empty becomes `member`.
pub fn sanitize_barcode(barcode: &str) -> String {
    let clean: String = barcode
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-')
        .take(MAX_NAME_PART)
        .collect();
    if clean.is_empty() {
        "member".to_string()
    } else {
        clean
    }
}

/// `azm-card-<part>.png`, or `azm-card-<part>-<n>.png` for n >= 2.
pub fn file_name(part: &str, n: u32) -> String {
    if n <= 1 {
        format!("azm-card-{part}.png")
    } else {
        format!("azm-card-{part}-{n}.png")
    }
}

/// Decodes and checks the PNG: `too_large` or `not_png`.
pub fn decode_png(png_base64: &str) -> Result<Vec<u8>, String> {
    if png_base64.len() > MAX_BASE64 {
        return Err("too_large".to_string());
    }
    let bytes = STANDARD
        .decode(png_base64.as_bytes())
        .map_err(|_| "not_png".to_string())?;
    if bytes.len() > MAX_BYTES {
        return Err("too_large".to_string());
    }
    if !bytes.starts_with(&PNG_SIGNATURE) {
        return Err("not_png".to_string());
    }
    Ok(bytes)
}

/// Writes `bytes` into `dir` under the first free name; answers the file name.
pub fn write_unique(dir: &Path, part: &str, bytes: &[u8]) -> Result<String, String> {
    for n in 1..=MAX_NUMBER {
        let name = file_name(part, n);
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(dir.join(&name))
        {
            Ok(mut file) => {
                return match file.write_all(bytes).and_then(|()| file.flush()) {
                    Ok(()) => Ok(name),
                    Err(_) => {
                        drop(file);
                        let _ = std::fs::remove_file(dir.join(&name));
                        Err("write_failed".to_string())
                    }
                };
            }
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(_) => return Err("write_failed".to_string()),
        }
    }
    Err("write_failed".to_string())
}

/// The whole job for a given folder (testable without an app).
pub fn save_in(dir: &Path, barcode: &str, png_base64: &str) -> Result<String, String> {
    let bytes = decode_png(png_base64)?;
    write_unique(dir, &sanitize_barcode(barcode), &bytes)
}

#[tauri::command]
pub fn save_card_image(
    app: AppHandle,
    barcode: String,
    png_base64: String,
) -> Result<String, String> {
    let dir = app
        .path()
        .download_dir()
        .map_err(|_| "no_downloads".to_string())?;
    if !dir.is_dir() {
        return Err("no_downloads".to_string());
    }
    save_in(&dir, &barcode, &png_base64)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn png_b64(extra: usize) -> String {
        let mut bytes = PNG_SIGNATURE.to_vec();
        bytes.extend(std::iter::repeat(7u8).take(extra));
        STANDARD.encode(bytes)
    }

    fn temp_dir(tag: &str) -> std::path::PathBuf {
        let dir = std::env::temp_dir().join(format!("azm-card-test-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn the_name_part_keeps_only_safe_characters() {
        assert_eq!(sanitize_barcode("AZ-1234"), "AZ-1234");
        assert_eq!(sanitize_barcode("../..\\a b/c:d*?\"<>|"), "abcd");
        assert_eq!(sanitize_barcode("أحمد"), "member");
        assert_eq!(sanitize_barcode(""), "member");
        assert_eq!(sanitize_barcode(&"a".repeat(80)).len(), 32);
        assert_eq!(file_name("x", 1), "azm-card-x.png");
        assert_eq!(file_name("x", 3), "azm-card-x-3.png");
    }

    #[test]
    fn checks_size_and_signature() {
        assert!(decode_png(&png_b64(10)).is_ok());
        assert_eq!(decode_png("not base64 !!"), Err("not_png".to_string()));
        assert_eq!(
            decode_png(&STANDARD.encode(b"GIF89a-not-a-png")),
            Err("not_png".to_string())
        );
        assert_eq!(decode_png(""), Err("not_png".to_string()));
        assert!(decode_png(&png_b64(MAX_BYTES - 8)).is_ok());
        assert_eq!(
            decode_png(&png_b64(MAX_BYTES - 7)),
            Err("too_large".to_string())
        );
        assert_eq!(
            decode_png(&"A".repeat(MAX_BASE64 + 1)),
            Err("too_large".to_string())
        );
    }

    #[test]
    fn numbers_the_files_and_never_overwrites() {
        let dir = temp_dir("num");
        let data = png_b64(4);
        assert_eq!(save_in(&dir, "AZ-1", &data).unwrap(), "azm-card-AZ-1.png");
        assert_eq!(save_in(&dir, "AZ-1", &data).unwrap(), "azm-card-AZ-1-2.png");
        assert_eq!(save_in(&dir, "AZ-1", &data).unwrap(), "azm-card-AZ-1-3.png");
        assert_eq!(save_in(&dir, "../x", &data).unwrap(), "azm-card-x.png");
        let first = std::fs::read(dir.join("azm-card-AZ-1.png")).unwrap();
        assert!(first.starts_with(&PNG_SIGNATURE));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn stops_after_99_and_refuses_bad_input_without_writing() {
        let dir = temp_dir("max");
        let data = png_b64(1);
        for n in 1..=MAX_NUMBER {
            std::fs::write(dir.join(file_name("m", n)), b"x").unwrap();
        }
        assert_eq!(save_in(&dir, "m", &data), Err("write_failed".to_string()));
        assert_eq!(save_in(&dir, "n", "AAAA"), Err("not_png".to_string()));
        assert!(!dir.join("azm-card-n.png").exists());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_missing_folder_is_a_write_failure_without_a_path() {
        let dir = std::env::temp_dir().join("azm-card-test-missing-dir-xyz");
        let error = save_in(&dir, "m", &png_b64(1)).unwrap_err();
        assert_eq!(error, "write_failed");
    }
}
