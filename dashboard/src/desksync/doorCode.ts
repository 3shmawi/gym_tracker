// The door check-in QR on the desk (docs/designs/desk_door_code.md). The gym's check-in
// code hangs on the wall as a QR, so it is not a strong secret: its only job is "you are
// in the gym". The desk keeps it in `desk_meta` (SQLite, this PC only, never in the
// keyring, a log, Sentry or analytics) and shows the same QR on the check-in screen.
// The server still stores only the code's HMAC; it is asked whether a typed code is the
// current one (`door_code_check`) and for a new one (`door_code_rotate`).
import { DeskApiError, type DeskApi } from './api';
import { requireOwner, type Actor } from './ctx';
import type { DeskStore } from './store';

/** `desk_meta` keys. */
export const DOOR_CODE_META = 'door_code';
export const DOOR_OPEN_META = 'door_panel_open';
export const DOOR_CHECKED_META = 'door_code_checked_at';

/** The saved code is asked about again at most this often (ms). */
export const DOOR_RECHECK_MS = 10 * 60 * 1000;

const ALPHABET_CODE = /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$/;
const PREFIX = /^azm-checkin:/i;

/**
 * The 16 characters of a check-in code from what was typed or scanned: the bare code or
 * `azm-checkin:<code>`, trimmed, upper-cased, in the alphabet the server makes codes from
 * (no 0, 1, I, L, O). `null` for anything else.
 */
export function parseDoorCode(input: string): string | null {
  if (typeof input !== 'string' || input.length > 64) return null;
  const code = input.trim().replace(PREFIX, '').trim().toUpperCase();
  return ALPHABET_CODE.test(code) ? code : null;
}

export type DoorCodeFailure = 'invalid' | 'mismatch' | 'none' | 'offline' | 'throttled' | 'not_active' | 'failed';

/** A short code the screen turns into a sentence. Never carries the code. */
export class DoorCodeError extends Error {
  readonly reason: DoorCodeFailure;
  constructor(reason: DoorCodeFailure) {
    super(reason);
    this.name = 'DoorCodeError';
    this.reason = reason;
  }
}

function failureOf(error: unknown): DoorCodeError {
  if (error instanceof DoorCodeError) return error;
  if (!(error instanceof DeskApiError)) return new DoorCodeError('failed');
  if (error.status === 0 || error.status >= 500) return new DoorCodeError('offline');
  if (error.status === 429) return new DoorCodeError('throttled');
  if (error.status === 403) return new DoorCodeError('not_active');
  return new DoorCodeError('failed');
}

type CheckApi = Pick<DeskApi, 'doorCodeCheck'>;
type RotateApi = Pick<DeskApi, 'doorCodeRotate'>;

/** The saved code, or null. */
export async function loadDoorCode(store: Pick<DeskStore, 'getMeta'>): Promise<string | null> {
  const saved = await store.getMeta(DOOR_CODE_META);
  return saved !== null && ALPHABET_CODE.test(saved) ? saved : null;
}

/** Saves a code (and the time it was known to be current); the panel opens on it. */
async function keep(store: DeskStore, code: string, at: number): Promise<void> {
  await store.setMetaMany({ [DOOR_CODE_META]: code, [DOOR_CHECKED_META]: String(at) });
}

/**
 * "I have the printed code" (owner): the typed or scanned text is checked here and by the
 * server; only a code that is the gym's current one is saved.
 */
export async function saveDoorCode(deps: { store: DeskStore; api: CheckApi; clock?: () => number }, actor: Actor, input: string): Promise<void> {
  requireOwner(actor);
  const code = parseDoorCode(input);
  if (code === null) throw new DoorCodeError('invalid');
  let answer;
  try {
    answer = await deps.api.doorCodeCheck(code);
  } catch (error: unknown) {
    throw failureOf(error);
  }
  if (!answer.match) throw new DoorCodeError(answer.none === true ? 'none' : 'mismatch');
  await keep(deps.store, code, (deps.clock ?? Date.now)());
}

/** "Make a new code" (owner): the printed QR at the door stops working; the new code is saved here. */
export async function createDoorCode(deps: { store: DeskStore; api: RotateApi; clock?: () => number }, actor: Actor): Promise<void> {
  requireOwner(actor);
  let made;
  try {
    made = await deps.api.doorCodeRotate();
  } catch (error: unknown) {
    throw failureOf(error);
  }
  const code = parseDoorCode(made.code);
  if (code === null) throw new DoorCodeError('failed');
  await keep(deps.store, code, (deps.clock ?? Date.now)());
}

export type DoorRecheck = 'ok' | 'changed' | 'skipped';

/**
 * Asks the server whether the saved code is still the current one (at most once per
 * [DOOR_RECHECK_MS]). `changed`: the owner made a new one elsewhere, the saved code is
 * removed. Offline, throttled or any other failure leaves it alone (`skipped`).
 */
export async function recheckDoorCode(deps: { store: DeskStore; api: CheckApi; clock?: () => number }, code: string): Promise<DoorRecheck> {
  const now = (deps.clock ?? Date.now)();
  const last = Number(await deps.store.getMeta(DOOR_CHECKED_META));
  if (Number.isFinite(last) && last > 0 && now - last >= 0 && now - last < DOOR_RECHECK_MS) return 'skipped';
  let answer;
  try {
    answer = await deps.api.doorCodeCheck(code);
  } catch {
    return 'skipped';
  }
  if (answer.match) {
    await deps.store.setMeta(DOOR_CHECKED_META, String(now));
    return 'ok';
  }
  await deps.store.deleteMeta(DOOR_CODE_META);
  await deps.store.deleteMeta(DOOR_CHECKED_META);
  return 'changed';
}

/** Whether the QR panel was left open on the check-in screen. */
export async function loadDoorPanelOpen(store: Pick<DeskStore, 'getMeta'>): Promise<boolean> {
  return (await store.getMeta(DOOR_OPEN_META)) === '1';
}

export async function setDoorPanelOpen(store: Pick<DeskStore, 'setMeta'>, open: boolean): Promise<void> {
  await store.setMeta(DOOR_OPEN_META, open ? '1' : '0');
}
