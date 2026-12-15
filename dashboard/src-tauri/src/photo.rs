//! Member photos on the PC (docs/designs/gym_desk.md, "Photos").
//!
//! Each photo is one small JPEG in `<app data>/photos/<uuid>.jpg`. The
//! webview only ever sends an id and bytes: this module builds every path
//! itself from a validated id, so no path traversal is possible. Errors are
//! short codes: never an id, a path or bytes.

use crate::db::Db;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

/// A saved photo is at most this big (the webview aims at 80 KB).
pub const MAX_PHOTO_BYTES: usize = 200_000;
const EXT: &str = ".jpg";
const ID_LEN: usize = 36;
/// Magic of the packed container used for local backup copies.
const PACK_MAGIC: &[u8; 6] = b"AZMPH1";

static COUNTER: AtomicU64 = AtomicU64::new(0);

/// True for a lowercase UUID text: 36 chars, hex digits and dashes at 8-13-18-23.
pub fn valid_id(id: &str) -> bool {
    id.len() == ID_LEN
        && id.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_digit() || (b'a'..=b'f').contains(&b),
        })
}

/// A JPEG starts with `FF D8 FF`.
pub fn valid_bytes(bytes: &[u8]) -> bool {
    !bytes.is_empty() && bytes.len() <= MAX_PHOTO_BYTES && bytes.starts_with(&[0xFF, 0xD8, 0xFF])
}

pub fn photos_dir(dir: &Path) -> PathBuf {
    dir.join("photos")
}

fn path_of(dir: &Path, id: &str) -> Result<PathBuf, String> {
    if !valid_id(id) {
        return Err("bad_id".to_string());
    }
    Ok(photos_dir(dir).join(format!("{id}{EXT}")))
}

fn io(_: std::io::Error) -> String {
    "io".to_string()
}

pub fn save(dir: &Path, id: &str, bytes: &[u8]) -> Result<(), String> {
    let target = path_of(dir, id)?;
    if !valid_bytes(bytes) {
        return Err("bad_photo".to_string());
    }
    let folder = photos_dir(dir);
    std::fs::create_dir_all(&folder).map_err(io)?;
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let part = folder.join(format!("{id}.{n}.part"));
    let result = std::fs::write(&part, bytes)
        .and_then(|()| std::fs::rename(&part, &target))
        .map_err(io);
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    result
}

pub fn read(dir: &Path, id: &str) -> Result<Vec<u8>, String> {
    let target = path_of(dir, id)?;
    std::fs::read(target).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            "not_found".to_string()
        } else {
            "io".to_string()
        }
    })
}

/// A missing photo is fine.
pub fn delete(dir: &Path, id: &str) -> Result<(), String> {
    let target = path_of(dir, id)?;
    match std::fs::remove_file(target) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(io(e)),
    }
}

/// The ids of the photos on disk (well-named files only), sorted.
pub fn list(dir: &Path) -> Vec<String> {
    let Ok(entries) = std::fs::read_dir(photos_dir(dir)) else {
        return Vec::new();
    };
    let mut out: Vec<String> = entries
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            let id = name.strip_suffix(EXT)?;
            (valid_id(id) && entry.metadata().ok()?.is_file()).then(|| id.to_string())
        })
        .collect();
    out.sort();
    out
}

/// Packs every photo: `AZMPH1`, then per photo the 36-byte id, a u32 LE
/// length and the bytes.
pub fn pack(dir: &Path) -> Vec<u8> {
    let mut out = PACK_MAGIC.to_vec();
    for id in list(dir) {
        let Ok(bytes) = read(dir, &id) else { continue };
        if !valid_bytes(&bytes) {
            continue;
        }
        let Ok(len) = u32::try_from(bytes.len()) else {
            continue;
        };
        out.extend_from_slice(id.as_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&bytes);
    }
    out
}

/// Parses a packed container. Any malformed part fails the whole thing.
pub fn unpack(packed: &[u8]) -> Result<Vec<(String, Vec<u8>)>, String> {
    let mut rest = packed
        .strip_prefix(PACK_MAGIC.as_slice())
        .ok_or_else(|| "bad_format".to_string())?;
    let mut out = Vec::new();
    while !rest.is_empty() {
        if rest.len() < ID_LEN + 4 {
            return Err("bad_format".to_string());
        }
        let (id, tail) = rest.split_at(ID_LEN);
        let id = std::str::from_utf8(id).map_err(|_| "bad_format".to_string())?;
        if !valid_id(id) {
            return Err("bad_format".to_string());
        }
        let (len, tail) = tail.split_at(4);
        let len = u32::from_le_bytes([len[0], len[1], len[2], len[3]]) as usize;
        if len > tail.len() || !valid_bytes(&tail[..len]) {
            return Err("bad_format".to_string());
        }
        let (bytes, tail) = tail.split_at(len);
        out.push((id.to_string(), bytes.to_vec()));
        rest = tail;
    }
    Ok(out)
}

/// Replaces the contents of the photos folder with `photos`.
pub fn replace_all(dir: &Path, photos: &[(String, Vec<u8>)]) -> Result<(), String> {
    for id in list(dir) {
        delete(dir, &id)?;
    }
    for (id, bytes) in photos {
        save(dir, id, bytes)?;
    }
    Ok(())
}

// The commands are async only to hold the update fence (`Db::enter`): once an
// update is installing they answer `closing`.
#[tauri::command]
pub async fn photo_save(
    db: tauri::State<'_, Db>,
    id: String,
    bytes: Vec<u8>,
) -> Result<(), String> {
    let _open = db.enter().await?;
    save(db.dir(), &id, &bytes)
}

#[tauri::command]
pub async fn photo_read(
    db: tauri::State<'_, Db>,
    id: String,
) -> Result<tauri::ipc::Response, String> {
    let _open = db.enter().await?;
    read(db.dir(), &id).map(tauri::ipc::Response::new)
}

#[tauri::command]
pub async fn photo_delete(db: tauri::State<'_, Db>, id: String) -> Result<(), String> {
    let _open = db.enter().await?;
    delete(db.dir(), &id)
}

#[tauri::command]
pub async fn photo_list(db: tauri::State<'_, Db>) -> Result<Vec<String>, String> {
    let _open = db.enter().await?;
    Ok(list(db.dir()))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ID: &str = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b";
    const ID2: &str = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c";

    fn temp_dir() -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "azm-desk-photo-{}-{}",
            std::process::id(),
            COUNTER.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn jpeg(extra: u8) -> Vec<u8> {
        vec![0xFF, 0xD8, 0xFF, 0xE0, extra, 1, 2, 3]
    }

    #[test]
    fn ids_must_be_lowercase_uuid_text() {
        assert!(valid_id(ID));
        for bad in [
            "",
            "../x",
            "../../etc/passwd",
            "0190A1B2-C3D4-7E5F-8A9B-0C1D2E3F4A5B",
            "0190a1b2c3d47e5f8a9b0c1d2e3f4a5b0000",
            "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5",
            "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5bb",
            "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5g",
            "0190a1b2/c3d4-7e5f-8a9b-0c1d2e3f4a5b",
        ] {
            assert!(!valid_id(bad), "{bad}");
        }
    }

    #[test]
    fn bad_ids_never_touch_disk() {
        let dir = temp_dir();
        for bad in ["../x", "a/b", ""] {
            assert_eq!(save(&dir, bad, &jpeg(0)).unwrap_err(), "bad_id");
            assert_eq!(read(&dir, bad).unwrap_err(), "bad_id");
            assert_eq!(delete(&dir, bad).unwrap_err(), "bad_id");
        }
        assert!(!photos_dir(&dir).exists());
    }

    #[test]
    fn only_jpeg_bytes_of_a_sane_size_are_saved() {
        let dir = temp_dir();
        assert_eq!(save(&dir, ID, &[]).unwrap_err(), "bad_photo");
        assert_eq!(
            save(&dir, ID, b"\x89PNG\r\n\x1a\n").unwrap_err(),
            "bad_photo"
        );
        assert_eq!(save(&dir, ID, &[0xFF, 0xD8]).unwrap_err(), "bad_photo");
        let mut big = jpeg(0);
        big.resize(MAX_PHOTO_BYTES + 1, 7);
        assert_eq!(save(&dir, ID, &big).unwrap_err(), "bad_photo");
        big.truncate(MAX_PHOTO_BYTES);
        save(&dir, ID, &big).unwrap();
        assert!(list(&dir).contains(&ID.to_string()));
    }

    #[test]
    fn save_read_list_delete() {
        let dir = temp_dir();
        assert_eq!(read(&dir, ID).unwrap_err(), "not_found");
        assert!(list(&dir).is_empty());
        save(&dir, ID, &jpeg(1)).unwrap();
        save(&dir, ID2, &jpeg(2)).unwrap();
        assert_eq!(read(&dir, ID).unwrap(), jpeg(1));
        assert_eq!(list(&dir), vec![ID.to_string(), ID2.to_string()]);
        // No temp file is left behind, and strays are not listed.
        std::fs::write(photos_dir(&dir).join("notes.txt"), b"x").unwrap();
        assert_eq!(list(&dir).len(), 2);
        let parts = std::fs::read_dir(photos_dir(&dir))
            .unwrap()
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().ends_with(".part"))
            .count();
        assert_eq!(parts, 0);
        delete(&dir, ID).unwrap();
        delete(&dir, ID).unwrap();
        assert_eq!(read(&dir, ID).unwrap_err(), "not_found");
        assert_eq!(list(&dir), vec![ID2.to_string()]);
    }

    #[test]
    fn pack_and_unpack_round_trip() {
        let dir = temp_dir();
        save(&dir, ID, &jpeg(1)).unwrap();
        save(&dir, ID2, &jpeg(2)).unwrap();
        let packed = pack(&dir);
        assert_eq!(&packed[..6], b"AZMPH1");
        let photos = unpack(&packed).unwrap();
        assert_eq!(
            photos,
            vec![(ID.to_string(), jpeg(1)), (ID2.to_string(), jpeg(2))]
        );
        assert!(unpack(&pack(&temp_dir())).unwrap().is_empty());
    }

    #[test]
    fn a_malformed_container_is_rejected() {
        let dir = temp_dir();
        save(&dir, ID, &jpeg(1)).unwrap();
        let packed = pack(&dir);
        assert!(unpack(b"").is_err());
        assert!(unpack(b"NOTPACKED").is_err());
        assert!(unpack(&packed[..packed.len() - 1]).is_err());
        let mut bad_id = packed.clone();
        bad_id[6] = b'/';
        assert!(unpack(&bad_id).is_err());
        let mut not_jpeg = packed;
        let first = not_jpeg.len() - jpeg(1).len();
        not_jpeg[first] = 0;
        assert!(unpack(&not_jpeg).is_err());
    }

    #[test]
    fn replace_all_swaps_the_folder_contents() {
        let dir = temp_dir();
        save(&dir, ID, &jpeg(1)).unwrap();
        replace_all(&dir, &[(ID2.to_string(), jpeg(2))]).unwrap();
        assert_eq!(list(&dir), vec![ID2.to_string()]);
    }
}
