// Snapshots, local copies and the Cloud restore (docs/designs/gym_desk.md §6.7).
// The files are made, sealed and opened in Rust (`src-tauri/src/backup.rs`):
// the backup keys never cross into the webview. This module decides WHEN, moves
// the sealed bytes to and from Storage, and walks the restore steps.
import { invoke } from '@tauri-apps/api/core';
import { DeskApiError, type DeskApi, type StatusResult } from './api';
import type { Secrets } from './secrets';
import type { DeskStore } from './store';

/** What a copy holds (no secrets, no row data). */
export interface CopyInfo {
  key_id: string;
  snapshot_seq: number;
  snapshot_pulled_through: number;
  at: number;
  bytes: number;
}

export interface SnapshotMade extends CopyInfo {
  /** Hands the sealed bytes over once: `take(token)`. */
  token: string;
}

export interface LocalMade extends CopyInfo {
  name: string;
  /** The optional extra folder could not be written (the main copy was). */
  extra_failed: boolean;
}

/** Which local copy a command means: the daily ones, or those made right before an update (never a path). */
export type CopyKind = 'daily' | 'pre_update';

export interface LocalCopy {
  name: string;
  at: number;
  bytes: number;
  /** Pre-update copies: the version the update was going to install. */
  update_to?: string;
}

export interface RestoreInfo {
  snapshot_seq: number;
  snapshot_pulled_through: number;
  snapshot_at: number;
}

/** The Rust commands. Errors are short codes (`unknown_key`, `bad_format`, …). */
export interface BackupCommands {
  snapshotMake(): Promise<SnapshotMade>;
  take(token: string): Promise<Uint8Array>;
  restoreSnapshot(sealed: Uint8Array): Promise<RestoreInfo>;
  localMake(): Promise<LocalMade>;
  localList(kind?: CopyKind): Promise<LocalCopy[]>;
  localRestore(name: string, kind?: CopyKind): Promise<RestoreInfo>;
}

export function tauriBackup(): BackupCommands {
  return {
    snapshotMake: () => invoke<SnapshotMade>('backup_snapshot_make'),
    take: async (token) => new Uint8Array(await invoke<ArrayBuffer>('backup_take', { token })),
    restoreSnapshot: (sealed) => invoke<RestoreInfo>('backup_restore_snapshot', sealed),
    localMake: () => invoke<LocalMade>('backup_local_make'),
    localList: (kind) => invoke<LocalCopy[]>('backup_local_list', { kind }),
    localRestore: (name, kind) => invoke<RestoreInfo>('backup_local_restore', { name, kind }),
  };
}

// ---------------------------------------------------------------------------
// When

const HOUR_MS = 3_600_000;
/** At cash close, a snapshot is due when the last one is older than this. */
export const CASH_CLOSE_MIN_AGE_MS = 20 * HOUR_MS;
/** After a failed backup the next try waits this long. */
export const RETRY_AFTER_MS = 10 * 60_000;

/** The latest 03:00 (local time) at or before [now]. */
function latestBoundary(now: number): number {
  const day = new Date(now);
  day.setHours(3, 0, 0, 0);
  if (day.getTime() > now) day.setDate(day.getDate() - 1);
  return day.getTime();
}

/**
 * A snapshot is due once per business day: at the first run after 03:00 local
 * time, when the last one is older than that 03:00. At cash close it is also
 * due when the last one is more than 20 h old (`atCashClose`; cash.ts sets
 * `cash_close_pending` and sync.ts reads it). Before 03:00 the business day is still yesterday's.
 */
export function snapshotDue(now: number, lastAt: number | null, atCashClose = false): boolean {
  if (lastAt === null) return true;
  if (atCashClose && now - lastAt > CASH_CLOSE_MIN_AGE_MS) return true;
  return lastAt < latestBoundary(now);
}

/** A local copy is due once per local calendar day. */
export function localCopyDue(now: number, lastAt: number | null): boolean {
  if (lastAt === null) return true;
  const midnight = new Date(now);
  midnight.setHours(0, 0, 0, 0);
  return lastAt < midnight.getTime();
}

// ---------------------------------------------------------------------------
// Local copies and snapshot upload

export interface BackupDeps {
  store: DeskStore;
  backup: BackupCommands;
  api: Pick<DeskApi, 'snapshotPutUrl' | 'snapshotGetUrl'>;
  fetch?: typeof fetch;
  clock?: () => number;
}

/** Makes a local copy now and records its time. Throws the Rust error code. */
export async function makeLocalCopy(deps: Pick<BackupDeps, 'store' | 'backup'>): Promise<LocalMade> {
  const made = await deps.backup.localMake();
  await deps.store.setMeta('last_local_copy_at', String(made.at));
  return made;
}

export type UploadResult = 'uploaded' | 'cloud_expired';

/**
 * `backup_snapshot_make` → signed upload URL → PUT. The PUT mirrors
 * supabase-js `uploadToSignedUrl` for a raw body: the token is in the URL, and
 * `x-upsert`, `cache-control` and `content-type` are the headers it sends.
 * A 402 (Cloud expired) is skipped quietly: local copies continue.
 */
export async function uploadSnapshot(deps: BackupDeps): Promise<UploadResult> {
  const made = await deps.backup.snapshotMake();
  const bytes = await deps.backup.take(made.token);
  let url: string;
  try {
    ({ url } = await deps.api.snapshotPutUrl({ bytes: bytes.length }));
  } catch (error: unknown) {
    if (error instanceof DeskApiError && error.status === 402) return 'cloud_expired';
    throw error;
  }
  let response: Response;
  try {
    response = await (deps.fetch ?? ((...args) => fetch(...args)))(url, {
      method: 'PUT',
      headers: { 'x-upsert': 'false', 'cache-control': 'max-age=3600', 'content-type': 'application/octet-stream' },
      body: bytes as BodyInit,
    });
  } catch {
    throw new DeskApiError(0, 'network');
  }
  if (!response.ok) throw new DeskApiError(response.status, 'upload_failed');
  await deps.store.setMeta('last_snapshot_at', String((deps.clock ?? Date.now)()));
  return 'uploaded';
}

/**
 * Stores backup keys the desk does not have yet (a rotation after another desk
 * was retired). The keyring is `[{key_id, key}]`, oldest first, as `pair`
 * returns it; the Rust side uses the last one to seal. Returns the status.
 */
export async function syncKeys(api: { status: (deskId: string) => Promise<StatusResult> }, secrets: Secrets, deskId: string): Promise<StatusResult> {
  const status = await api.status(deskId);
  if (status.keys.length > 0) {
    const next = JSON.stringify(status.keys);
    if ((await secrets.get('backup_keys')) !== next) await secrets.set('backup_keys', next);
  }
  return status;
}

// ---------------------------------------------------------------------------
// Restore

export type RestoreStep = 'download' | 'renumber' | 'pull' | 'done';
const STEPS: readonly string[] = ['download', 'renumber', 'pull'];

export class RestoreError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.name = 'RestoreError';
    this.code = code;
  }
}

export interface RestoreDeps extends BackupDeps {
  /** One pull with `include_own` until caught up (`Syncer.pullForRestore`). */
  pull: () => Promise<void>;
  /** Fetches new backup keys; called once when a snapshot's key is unknown. */
  refreshKeys?: () => Promise<void>;
}

/** True when this PC has no data of its own yet (nothing written, nothing queued). */
export async function isFreshDesk(store: DeskStore): Promise<boolean> {
  return (await store.tip()).seq === 0 && (await store.pendingCount()) === 0;
}

/**
 * Restores a new PC from the Cloud snapshot (§6.7), after pairing. Resumable:
 * `desk_meta.restore_step` (`download` → `renumber` → `pull` → done) says where
 * to continue after an interruption. Every step is idempotent.
 */
export async function restoreFromCloud(deps: RestoreDeps, onProgress: (step: RestoreStep) => void = () => undefined): Promise<void> {
  const { store } = deps;
  const stored = await store.getMeta('restore_step');
  let step: string;
  if (stored !== null && STEPS.includes(stored)) {
    step = stored;
  } else {
    if (stored !== null || !(await isFreshDesk(store))) throw new RestoreError('not_empty');
    step = 'download';
    await store.setMeta('restore_step', step);
  }

  if (step === 'download') {
    onProgress('download');
    step = await download(deps);
  }
  if (step === 'renumber') {
    onProgress('renumber');
    await store.renumberUnsent(); // sets restore_step = pull
  }
  onProgress('pull');
  await deps.pull();
  await store.deleteMeta('restore_step');
  onProgress('done');
}

/** Returns the next step: `renumber` after a snapshot, `pull` when there is none. */
async function download(deps: RestoreDeps): Promise<string> {
  const { store, backup, api } = deps;
  let url: string;
  try {
    ({ url } = await api.snapshotGetUrl());
  } catch (error: unknown) {
    if (error instanceof DeskApiError && error.status === 404 && error.code === 'none') {
      // No snapshot: everything comes back by pulling from 0.
      await store.setMetaMany({ pulled_through: '0', pull_include_own: '1', restore_step: 'pull' });
      return 'pull';
    }
    throw error;
  }
  let response: Response;
  try {
    response = await (deps.fetch ?? ((...args) => fetch(...args)))(url);
  } catch {
    throw new DeskApiError(0, 'network');
  }
  if (!response.ok) throw new RestoreError('download_failed');
  const bytes = new Uint8Array(await response.arrayBuffer());
  try {
    await backup.restoreSnapshot(bytes);
  } catch (error: unknown) {
    if (error !== 'unknown_key' || deps.refreshKeys === undefined) throw error;
    await deps.refreshKeys();
    await backup.restoreSnapshot(bytes);
  }
  return 'renumber'; // Rust set restore_step = renumber inside the restored file
}

/** Restores a local copy (same PC). The next sync run sends `local_restore` and pulls with `include_own`. */
export function restoreFromLocal(backup: Pick<BackupCommands, 'localRestore'>, name: string, kind?: CopyKind): Promise<RestoreInfo> {
  return kind === undefined ? backup.localRestore(name) : backup.localRestore(name, kind);
}
