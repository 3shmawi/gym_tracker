import { describe, expect, it } from 'vitest';
import type { DeskApi, PairResult } from '../../src/desksync/api';
import { DeskApiError } from '../../src/desksync/api';
import { isPaired, pair, PairingError } from '../../src/desksync/pairing';
import { DeskStore } from '../../src/desksync/store';
import { memorySecrets } from './memorySecrets';
import { nodeSqliteDb } from './nodeDb';

const result: PairResult = {
  desk_id: '0194a1b2-0000-7000-8000-0000000000d0',
  desk_key: 'k'.repeat(43),
  keys: [{ key_id: 'k1', key: 'secret-backup-key' }],
  gym: { id: '0194a1b2-0000-7000-8000-0000000000b0', name: 'Iron Gym' },
  has_snapshot: false,
};

function setup(answer: () => Promise<PairResult>) {
  const calls: [string, string][] = [];
  const api = { pair: (code: string, name: string) => (calls.push([code, name]), answer()) } as unknown as DeskApi;
  return { api, calls, secrets: memorySecrets(), store: new DeskStore(nodeSqliteDb()) };
}

describe('pairing', () => {
  it('stores the keys in the secret store and the desk in meta', async () => {
    const { api, calls, secrets, store } = setup(() => Promise.resolve(result));
    expect(await isPaired(store)).toBe(false);
    await pair({ api, secrets, store, clock: () => 42 }, 'ABCD1234', 'Front PC');
    expect(calls).toEqual([['ABCD1234', 'Front PC']]);
    expect(secrets.values.get('desk_key')).toBe(result.desk_key);
    expect(JSON.parse(secrets.values.get('backup_keys') ?? '')).toEqual(result.keys);
    expect(await store.getMeta('desk_id')).toBe(result.desk_id);
    expect(await store.getMeta('gym_id')).toBe(result.gym.id);
    expect(await store.getMeta('gym_name')).toBe('Iron Gym');
    expect(await store.getMeta('pulled_through')).toBe('0');
    expect(await store.getMeta('paired_at')).toBe('42');
    expect(await isPaired(store)).toBe(true);
    // Secrets never go into the database.
    const dump = JSON.stringify(await store.getMeta('desk_key')) + JSON.stringify(await store.getMeta('backup_keys'));
    expect(dump).not.toContain('secret');
  });

  it('refuses when already paired, without calling the server', async () => {
    const { api, calls, secrets, store } = setup(() => Promise.resolve(result));
    await pair({ api, secrets, store }, 'ABCD1234', 'Front PC');
    await expect(pair({ api, secrets, store }, 'EFGH5678', 'Other')).rejects.toBeInstanceOf(PairingError);
    expect(calls).toHaveLength(1);
  });

  it('keeps nothing when the server refuses the code', async () => {
    const { api, secrets, store } = setup(() => Promise.reject(new DeskApiError(404, 'code_unknown')));
    await expect(pair({ api, secrets, store }, 'ZZZZZZZZ', 'PC')).rejects.toMatchObject({ code: 'code_unknown' });
    expect(secrets.values.size).toBe(0);
    expect(await isPaired(store)).toBe(false);
  });

  it('does not spend the one-time code when the secret store is missing', async () => {
    const { api, calls, secrets, store } = setup(() => Promise.resolve(result));
    secrets.get = () => Promise.reject(new Error('secret_store'));
    await expect(pair({ api, secrets, store }, 'ABCD1234', 'Mac')).rejects.toThrow('secret_store');
    expect(calls).toEqual([]);
    expect(await isPaired(store)).toBe(false);
  });
});
