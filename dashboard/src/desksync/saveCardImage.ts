// The Rust command `save_card_image` (src-tauri/src/card_image.rs): writes the card PNG to the
// Downloads folder and answers the file name only. The webview never sends a path. Errors are
// short codes (`too_large`, `not_png`, `no_downloads`, `write_failed`).
import { invoke } from '@tauri-apps/api/core';

export type SaveCardImage = (barcode: string, pngBase64: string) => Promise<string>;

export function tauriSaveCardImage(): SaveCardImage {
  return (barcode, pngBase64) => invoke<string>('save_card_image', { barcode, pngBase64 });
}
