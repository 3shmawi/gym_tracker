// What the desk shell shows (docs/designs/gym_desk.md §6.2, §6.10, §6.3):
// the sync chip, the banners (numbers only: the UI writes the words), and the
// mode. `shellState` is pure; `loadShellInput` reads the meta that `sync.ts`
// keeps, so the banners also work offline.
import type { StatusResult } from './api';
import type { PinApi } from './pin';
import type { DeskStore } from './store';
import type { SyncStatus } from './sync';

export const MINUTE_MS = 60_000;
export const HOUR_MS = 3_600_000;
export const DAY_MS = 86_400_000;

export const TRIAL_DAYS = 14;
/** The desk clock may differ from the server's by this much before the banner shows. */
export const CLOCK_TOLERANCE_MS = 5 * MINUTE_MS;
export const NOT_SYNCED_AFTER_MS = 24 * HOUR_MS;
export const NO_BACKUP_AFTER_MS = 7 * DAY_MS;

export type PairingStep = 'code' | 'owner_pin' | 'restore' | 'done';

// ---------------------------------------------------------------------------
// Meta kept from `status`

/** Meta keys read by `isReadOnlyMeta`. */
export const READ_ONLY_META_KEYS = ['desk_id', 'desk_state', 'license', 'paired_at'] as const;

const toNumber = (value: string | null | undefined): number | null => {
  if (value === null || value === undefined || value === '') return null;
  const n = Number(value);
  return Number.isFinite(n) ? n : null;
};

/** Only a `perpetual` license lifts the trial; `none`, `trial` and "never heard" run the 14 days. */
const licensed = (license: string | null | undefined): boolean => license === 'perpetual';

/** The first moment the trial no longer allows writes, or null when the desk is not on trial. */
function trialEnd(license: string | null | undefined, pairedAt: number | null): number | null {
  if (licensed(license) || pairedAt === null) return null;
  return pairedAt + TRIAL_DAYS * DAY_MS;
}

/** Revoked, or trial over: no writes. An unpaired desk is not read-only. */
export function isReadOnlyMeta(meta: Partial<Record<string, string>>, now: number): boolean {
  if (meta.desk_id === undefined) return false;
  if (meta.desk_state === 'revoked') return true;
  const end = trialEnd(meta.license, toNumber(meta.paired_at));
  return end !== null && now >= end;
}

/**
 * Keeps what `status` said, so the shell works offline: `desk_state`,
 * `license`, `cloud_until` (empty = none), `server_offset` (server time minus
 * the desk clock at receipt, ms) and `checked_at`.
 */
export function recordStatus(store: DeskStore, status: StatusResult, localNow: number): Promise<void> {
  return store.setMetaMany({
    desk_state: status.desk_state,
    license: status.license ?? '',
    cloud_until: status.cloud_until ?? '',
    server_offset: String(status.server_time - localNow),
    checked_at: String(localNow),
  });
}

/** A `push` 401 that says the key is dead. */
export function recordRevoked(store: DeskStore): Promise<void> {
  return store.setMeta('desk_state', 'revoked');
}

// ---------------------------------------------------------------------------
// Daily integrity check

const pad = (n: number): string => String(n).padStart(2, '0');

/** The local calendar day, `yyyy-mm-dd`. */
export function localDay(now: number): string {
  const d = new Date(now);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

export type Integrity = 'ok' | 'corrupt';

/**
 * Runs `db_integrity_check` at the first start of each local day (or when
 * [force] is set, after a repair) and remembers the day and the result in
 * meta, so repair mode survives a restart. If the meta cannot be written the
 * answer is still returned.
 */
export async function checkIntegrity(deps: { store: DeskStore; pin: Pick<PinApi, 'integrity'> }, now: number, force = false): Promise<Integrity> {
  const { store, pin } = deps;
  const today = localDay(now);
  try {
    const [day, last] = await Promise.all([store.getMeta('integrity_day'), store.getMeta('integrity_result')]);
    if (!force && day === today && (last === 'ok' || last === 'corrupt')) return last;
  } catch {
    // An unreadable meta table is itself a reason to run the check.
  }
  const result = await pin.integrity();
  try {
    await store.setMetaMany({ integrity_day: today, integrity_result: result });
  } catch {
    // Corrupt files may refuse writes.
  }
  return result;
}

// ---------------------------------------------------------------------------
// The shell state

export type ChipKind = 'synced' | 'sending' | 'offline' | 'error';
export interface Chip {
  kind: ChipKind;
  pending: number;
}

export type Banner =
  | { kind: 'retired' }
  | { kind: 'revoked' }
  | { kind: 'clock_wrong'; hours: number; minutes: number; ahead: boolean }
  | { kind: 'no_backup'; days: number }
  | { kind: 'not_synced'; hours: number; pending: number }
  | { kind: 'cloud_ended' }
  | { kind: 'offline'; pending: number }
  | { kind: 'trial'; daysLeft: number }
  | { kind: 'trial_over' };

export type Mode = 'normal' | 'read_only' | 'repair' | 'unpaired' | 'pairing';

export interface ShellInput {
  pairingStep: PairingStep;
  integrity: Integrity;
  /** `active` / `retired` / `revoked`, or null before the first `status`. */
  deskState: string | null;
  license: string | null;
  /** Cloud's end (UTC ms), or null. */
  cloudUntil: number | null;
  /** Server time minus the desk clock when `status` last answered (ms). */
  serverOffset: number | null;
  pairedAt: number | null;
  /** Unsent ops. */
  pending: number;
  /** The network is up (`navigator.onLine`) and the last run did not fail on the network. */
  online: boolean;
  /** Last good push or pull (UTC ms). */
  lastSyncOkAt: number | null;
  /** The last run failed with something other than the network. */
  syncFailed: boolean;
  /** Txs the server rejected or blocked. */
  refused: number;
  lastSnapshotAt: number | null;
  lastLocalCopyAt: number | null;
}

export interface ShellState {
  chip: Chip;
  banners: Banner[];
  mode: Mode;
}

const maxOf = (...values: (number | null)[]): number | null => {
  const known = values.filter((v): v is number => v !== null);
  return known.length === 0 ? null : Math.max(...known);
};

function chipOf(input: ShellInput): Chip {
  const { pending } = input;
  if (input.syncFailed || input.refused > 0) return { kind: 'error', pending };
  if (!input.online) return { kind: 'offline', pending };
  if (pending > 0) return { kind: 'sending', pending };
  return { kind: 'synced', pending };
}

function modeOf(input: ShellInput, now: number): Mode {
  if (input.pairingStep === 'code') return 'unpaired';
  if (input.pairingStep !== 'done') return 'pairing';
  if (input.integrity === 'corrupt') return 'repair';
  if (input.deskState === 'revoked') return 'read_only';
  const end = trialEnd(input.license, input.pairedAt);
  return end !== null && now >= end ? 'read_only' : 'normal';
}

/** Pure: the chip, the banners (most important first) and the mode, at [now]. */
export function shellState(input: ShellInput, now: number): ShellState {
  const chip = chipOf(input);
  const banners: Banner[] = [];

  if (input.deskState === 'retired') banners.push({ kind: 'retired' });
  if (input.deskState === 'revoked') banners.push({ kind: 'revoked' });

  const offset = input.serverOffset;
  if (offset !== null && Math.abs(offset) > CLOCK_TOLERANCE_MS) {
    const totalMinutes = Math.floor(Math.abs(offset) / MINUTE_MS);
    banners.push({ kind: 'clock_wrong', hours: Math.floor(totalMinutes / 60), minutes: totalMinutes % 60, ahead: offset < 0 });
  }

  const lastBackup = maxOf(input.lastSnapshotAt, input.lastLocalCopyAt) ?? input.pairedAt;
  if (lastBackup !== null && now - lastBackup >= NO_BACKUP_AFTER_MS) {
    banners.push({ kind: 'no_backup', days: Math.floor((now - lastBackup) / DAY_MS) });
  }

  const lastSync = input.lastSyncOkAt ?? input.pairedAt;
  const notSynced = lastSync !== null && now - lastSync >= NOT_SYNCED_AFTER_MS;
  if (notSynced) banners.push({ kind: 'not_synced', hours: Math.floor((now - lastSync) / HOUR_MS), pending: input.pending });

  if (input.cloudUntil !== null && input.cloudUntil < now) banners.push({ kind: 'cloud_ended' });

  if (chip.kind === 'offline' && !notSynced) banners.push({ kind: 'offline', pending: input.pending });

  const end = trialEnd(input.license, input.pairedAt);
  if (end !== null) {
    if (now >= end) banners.push({ kind: 'trial_over' });
    else banners.push({ kind: 'trial', daysLeft: Math.ceil((end - now) / DAY_MS) });
  }

  return { chip, banners, mode: modeOf(input, now) };
}

/** Errors that are not a fault of the desk: Cloud ended, or the server asked us to slow down. */
const NOT_A_FAULT = new Set(['cloud_expired', 'throttled', 'rate_limited']);

/** Reads the meta and the outbox into the pure input. [step] comes from `pairingStep`. */
export async function loadShellInput(deps: { store: DeskStore; sync: SyncStatus; step: PairingStep; online: boolean }): Promise<ShellInput> {
  const { store, sync } = deps;
  const rows = await store.read<{ key: string; value: string }>(
    "SELECT key, value FROM desk_meta WHERE key IN ('desk_state', 'license', 'cloud_until', 'server_offset', 'paired_at', 'last_push_at', 'last_pull_at', 'last_snapshot_at', 'last_local_copy_at', 'integrity_result')",
  );
  const meta = Object.fromEntries(rows.map((r) => [r.key, r.value]));
  const cloud = meta.cloud_until === undefined || meta.cloud_until === '' ? null : Date.parse(meta.cloud_until);
  const refused = await store.read<{ n: number }>("SELECT count(*) AS n FROM outbox WHERE status IN ('rejected', 'blocked')");
  const networkDown = sync.state === 'offline';
  return {
    pairingStep: deps.step,
    integrity: meta.integrity_result === 'corrupt' ? 'corrupt' : 'ok',
    deskState: meta.desk_state ?? null,
    license: meta.license === undefined || meta.license === '' ? null : meta.license,
    cloudUntil: cloud !== null && Number.isFinite(cloud) ? cloud : null,
    serverOffset: toNumber(meta.server_offset),
    pairedAt: toNumber(meta.paired_at),
    pending: sync.pending,
    online: deps.online && !networkDown,
    lastSyncOkAt: maxOf(toNumber(meta.last_push_at), toNumber(meta.last_pull_at)),
    syncFailed: sync.lastError !== null && !networkDown && !NOT_A_FAULT.has(sync.lastError),
    refused: refused[0]?.n ?? 0,
    lastSnapshotAt: toNumber(meta.last_snapshot_at),
    lastLocalCopyAt: toNumber(meta.last_local_copy_at),
  };
}
