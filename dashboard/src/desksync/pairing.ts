import { DeskApiError, type DeskApi, type PairResult } from './api';
import { restoreFromCloud, type RestoreDeps, type RestoreStep } from './backup';
import { newDeskKey, sha256Hex } from './deskKey';
import type { PairingStep } from './deskState';
import { uuidv7 } from './ids';
import { normalizePin, type PinApi } from './pin';
import type { Secrets } from './secrets';
import { PERMISSIONS } from './staff';
import type { DeskStore } from './store';

export class PairingError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.name = 'PairingError';
    this.code = code;
  }
}

/** True once this PC has been paired (a desk id is stored). */
export async function isPaired(store: DeskStore): Promise<boolean> {
  return (await store.getMeta('desk_id')) !== null;
}

/**
 * Pairs this PC with a gym: the desk makes its own key and saves it FIRST, then
 * trades the 8-character code and the key's SHA-256 for the backup keyring
 * (kept in Credential Manager) and records the desk in `desk_meta`. The key
 * never crosses the network, and a retry after a lost answer finishes the same
 * pairing (docs/designs/desk_safe_pairing.md). Refuses when already paired.
 * The code and the keys are never logged.
 */
export async function pair(deps: { api: DeskApi; secrets: Secrets; store: DeskStore; clock?: () => number }, code: string, deviceName: string): Promise<void> {
  if (await isPaired(deps.store)) throw new PairingError('already_paired');
  // Reading first proves the credential store works before the one-time code is
  // spent; a key left by an unfinished attempt is reused.
  let key = await deps.secrets.get('desk_key');
  if (key === null) {
    key = newDeskKey();
    await deps.secrets.set('desk_key', key);
  }
  let result: PairResult;
  try {
    result = await deps.api.pair(code, deviceName, await sha256Hex(key));
  } catch (error: unknown) {
    if (!(error instanceof DeskApiError) || error.code !== 'key_in_use') throw error;
    // The key belongs to an old desk (a wiped install): make a new one, once.
    await deps.secrets.delete('desk_key');
    key = newDeskKey();
    await deps.secrets.set('desk_key', key);
    result = await deps.api.pair(code, deviceName, await sha256Hex(key));
  }
  // A server without key_hash support (before migration 0049 deployed) made its own
  // key and returned it: that one is the desk's key then.
  if (typeof result.desk_key === 'string' && result.desk_key !== key) await deps.secrets.set('desk_key', result.desk_key);
  await deps.secrets.set('backup_keys', JSON.stringify(result.keys));
  const { store } = deps;
  await store.setMeta('gym_id', result.gym.id);
  await store.setMeta('gym_name', result.gym.name);
  await store.setMeta('pulled_through', '0');
  await store.setMeta('paired_at', String((deps.clock ?? Date.now)()));
  // The desk id is written last: it is the "paired" marker.
  await store.setMeta('desk_id', result.desk_id);
}

// ---------------------------------------------------------------------------
// The whole first-run flow (docs/designs/gym_desk.md §6.2, §6.7)

export type { PairingStep };

/** Codes the UI translates. `bad_pin` is checked before the one-time code is spent. */
export type PairingCode = 'code_unknown' | 'code_expired' | 'code_used' | 'throttled' | 'offline' | 'bad_pin' | 'error';

const SERVER_CODES: ReadonlySet<string> = new Set(['code_unknown', 'code_expired', 'code_used', 'throttled']);

/**
 * A safe name for an unexpected failure: the Rust commands reject with fixed
 * snake_case codes (`secret_store`, `db_error`, …), API errors carry a code, and
 * anything else is reduced to its error name.
 */
export function failureCode(error: unknown): string {
  if (typeof error === 'string') return /^[a-z][a-z0-9_]{0,39}$/.test(error) ? error : 'string';
  if (error instanceof DeskApiError) return `api_${String(error.status)}_${/^[a-z][a-z0-9_]{0,39}$/.test(error.code) ? error.code : 'other'}`;
  if (error instanceof PairingError) return error.code;
  if (error instanceof Error) return /^[A-Za-z]{1,40}$/.test(error.name) ? error.name : 'Error';
  return typeof error;
}

/** Maps any failure of the flow to a stable code (never the message: it may carry data). */
export function pairingCode(error: unknown): PairingCode {
  if (error instanceof PairingError && (error.code === 'bad_pin' || SERVER_CODES.has(error.code) || error.code === 'offline')) return error.code as PairingCode;
  if (error instanceof DeskApiError) {
    if (error.status === 0) return 'offline';
    return SERVER_CODES.has(error.code) ? (error.code as PairingCode) : 'error';
  }
  if (error === 'bad_pin') return 'bad_pin';
  return 'error';
}

/**
 * Where the first-run flow continues, from what is stored: `code` (not paired),
 * `owner_pin` (paired, no owner PIN yet), `restore` (restore or the owner row
 * unfinished), `done`.
 */
export async function pairingStep(deps: { store: DeskStore; pin: Pick<PinApi, 'has'> }): Promise<PairingStep> {
  const { store, pin } = deps;
  if (!(await isPaired(store))) return 'code';
  if (!(await pin.has('owner'))) return 'owner_pin';
  if ((await store.getMeta('restore_step')) !== null || (await store.getMeta('restore_done')) !== '1' || (await store.getMeta('owner_staff_id')) === null) return 'restore';
  return 'done';
}

export type PairingProgress = 'pair' | 'owner_pin' | Exclude<RestoreStep, 'done'> | 'owner_row' | 'done';

export interface CompletePairingDeps extends RestoreDeps {
  api: DeskApi;
  secrets: Secrets;
  pin: PinApi;
}

export interface CompletePairingInput {
  code: string;
  deviceName: string;
  ownerPin: string;
  /** The owner's display name (an i18n string chosen by the UI). */
  ownerName: string;
  onProgress?: (step: PairingProgress) => void;
}

/**
 * Pair → owner PIN → restore from Cloud → make sure an owner `desk_staff` row
 * exists → remember it as `owner_staff_id`. Resumable: call it again after a
 * restart (the `code` is then not needed or used) and it continues where
 * `pairingStep` says. The PIN is checked before the one-time code is spent.
 * Throws `PairingError` with a `PairingCode`.
 */
export async function completePairing(deps: CompletePairingDeps, input: CompletePairingInput): Promise<void> {
  const { store, pin } = deps;
  const progress = input.onProgress ?? (() => undefined);
  try {
    const ownerPin = normalizePin(input.ownerPin);
    const step = await pairingStep({ store, pin });
    if (step === 'code') {
      if (!/^\d{6}$/.test(ownerPin)) throw new PairingError('bad_pin');
      progress('pair');
      await pair(deps, input.code, input.deviceName);
    }
    if (!(await pin.has('owner'))) {
      if (!/^\d{6}$/.test(ownerPin)) throw new PairingError('bad_pin');
      progress('owner_pin');
      await pin.set('owner', ownerPin);
    }
    if ((await store.getMeta('restore_done')) !== '1' || (await store.getMeta('restore_step')) !== null) {
      await restoreFromCloud(deps, (restoreStep) => {
        if (restoreStep !== 'done') progress(restoreStep);
      });
      await store.setMeta('restore_done', '1');
    }
    progress('owner_row');
    await store.setMeta('owner_staff_id', await ensureOwnerRow(store, input.ownerName, (deps.clock ?? Date.now)()));
    progress('done');
  } catch (error: unknown) {
    const code = pairingCode(error);
    // "error" hides the cause on screen: say which part failed in the console,
    // as a fixed code only (never a message, a key or the pairing code).
    if (code === 'error') console.warn('Azm Desk: pairing failed:', failureCode(error));
    throw new PairingError(code);
  }
}

/** The id of the owner `desk_staff` row; creates it (a synced op) only when the restore brought none. */
async function ensureOwnerRow(store: DeskStore, name: string, now: number): Promise<string> {
  const existing = await store.read<{ id: string }>("SELECT id FROM desk_staff WHERE role = 'owner' ORDER BY created_at, id LIMIT 1");
  const found = existing[0];
  if (found !== undefined) return found.id;
  const id = uuidv7();
  await store.write([
    {
      table: 'desk_staff',
      action: 'insert',
      row: { id, staff_id: id, name, role: 'owner', permissions: JSON.stringify([...PERMISSIONS]), active: 1, updated_at: now },
    },
  ]);
  return id;
}
