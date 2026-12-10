import { invoke } from '@tauri-apps/api/core';

/** The answer of `pin_verify` (`src-tauri/src/pin.rs`). */
export interface PinCheck {
  ok: boolean;
  locked_until: number | null;
  tries_left: number;
  newly_locked: boolean;
}

/**
 * The Rust PIN commands. Hashes never reach the webview; errors are short
 * codes (`bad_pin`, `owner_first`, `owner_pin_wrong`, `locked`, `no_pin`, ...).
 */
export interface PinApi {
  set(staffId: string, pin: string, ownerPin?: string): Promise<void>;
  verify(staffId: string, pin: string): Promise<PinCheck>;
  has(staffId: string): Promise<boolean>;
  clear(staffId: string, ownerPin: string): Promise<void>;
  /** `PRAGMA integrity_check`. */
  integrity(): Promise<'ok' | 'corrupt'>;
}

export function tauriPin(): PinApi {
  return {
    set: (staffId, pin, ownerPin) => invoke<undefined>('pin_set', { staffId, pin, ownerPin: ownerPin ?? null }),
    verify: (staffId, pin) => invoke<PinCheck>('pin_verify', { staffId, pin }),
    has: (staffId) => invoke<boolean>('pin_has', { staffId }),
    clear: (staffId, ownerPin) => invoke<undefined>('pin_clear', { staffId, ownerPin }),
    integrity: () => invoke<'ok' | 'corrupt'>('db_integrity_check'),
  };
}

const ARABIC_INDIC = 0x0660;
const EASTERN_ARABIC_INDIC = 0x06f0;

/**
 * Maps Arabic-Indic (٠-٩) and Eastern Arabic-Indic (۰-۹) digits to ASCII.
 * Rust accepts ASCII digits only: the UI calls this on what the person types.
 */
export function normalizePin(input: string): string {
  return Array.from(input, (ch) => {
    const code = ch.codePointAt(0) ?? 0;
    if (code >= ARABIC_INDIC && code <= ARABIC_INDIC + 9) return String(code - ARABIC_INDIC);
    if (code >= EASTERN_ARABIC_INDIC && code <= EASTERN_ARABIC_INDIC + 9) return String(code - EASTERN_ARABIC_INDIC);
    return ch;
  }).join('');
}
