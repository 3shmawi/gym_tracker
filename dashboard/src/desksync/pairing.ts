import type { DeskApi } from './api';
import type { Secrets } from './secrets';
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
 * Pairs this PC with a gym: trades the 8-character code for the desk key and
 * the backup keyring (kept in Credential Manager) and records the desk in
 * `desk_meta`. Refuses when already paired. The code and the keys are never
 * logged.
 */
export async function pair(deps: { api: DeskApi; secrets: Secrets; store: DeskStore; clock?: () => number }, code: string, deviceName: string): Promise<void> {
  if (await isPaired(deps.store)) throw new PairingError('already_paired');
  const result = await deps.api.pair(code, deviceName);
  await deps.secrets.set('desk_key', result.desk_key);
  await deps.secrets.set('backup_keys', JSON.stringify(result.keys));
  const { store } = deps;
  await store.setMeta('gym_id', result.gym.id);
  await store.setMeta('gym_name', result.gym.name);
  await store.setMeta('pulled_through', '0');
  await store.setMeta('paired_at', String((deps.clock ?? Date.now)()));
  // The desk id is written last: it is the "paired" marker.
  await store.setMeta('desk_id', result.desk_id);
}
