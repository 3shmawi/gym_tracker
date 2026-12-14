// The Rust command `open_whatsapp` (src-tauri/src/whatsapp.rs): opens
// `https://wa.me/<digits>?text=<encoded>` in the default browser. The webview
// sends only the digits and the plain message; Rust validates both and builds
// the URL. Errors are short codes (`bad_number`, `bad_text`, `too_long`,
// `unsupported`, `open_failed`). Never log the arguments.
import { invoke } from '@tauri-apps/api/core';

export type OpenWhatsapp = (digits: string, text: string) => Promise<void>;

export function tauriOpenWhatsapp(): OpenWhatsapp {
  return (digits, text) => invoke<undefined>('open_whatsapp', { digits, text });
}
