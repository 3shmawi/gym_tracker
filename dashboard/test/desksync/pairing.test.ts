import { describe, expect, it, vi } from 'vitest';
import type { DeskApi, PairResult } from '../../src/desksync/api';
import { DeskApiError } from '../../src/desksync/api';
import { newDeskKey, sha256Hex } from '../../src/desksync/deskKey';
import { failureCode, isPaired, pair, PairingError } from '../../src/desksync/pairing';
import { DeskStore } from '../../src/desksync/store';
import { memorySecrets } from './memorySecrets';
import { nodeSqliteDb } from './nodeDb';

const result: PairResult = {
  desk_id: '0194a1b2-0000-7000-8000-0000000000d0',
  keys: [{ key_id: 'k1', key: 'secret-backup-key' }],
  gym: { id: '0194a1b2-0000-7000-8000-0000000000b0', name: 'Iron Gym' },
  has_snapshot: false,
};

function setup(answer: () => Promise<PairResult>) {
  const calls: [string, string][] = [];
  const hashes: string[] = [];
  const secrets = memorySecrets();
  // The key must already be saved when the server is called, and match the hash sent.
  const savedFirst: boolean[] = [];
  const api = {
    pair: async (code: string, name: string, keyHash: string) => {
      calls.push([code, name]);
      hashes.push(keyHash);
      savedFirst.push(secrets.values.has('desk_key') && keyHash === (await sha256Hex(secrets.values.get('desk_key') ?? '')));
      return answer();
    },
  } as unknown as DeskApi;
  return { api, calls, hashes, savedFirst, secrets, store: new DeskStore(nodeSqliteDb()) };
}

describe('pairing', () => {
  it('stores the keys in the secret store and the desk in meta', async () => {
    const { api, calls, savedFirst, secrets, store } = setup(() => Promise.resolve(result));
    expect(await isPaired(store)).toBe(false);
    await pair({ api, secrets, store, clock: () => 42 }, 'ABCD1234', 'Front PC');
    expect(calls).toEqual([['ABCD1234', 'Front PC']]);
    expect(savedFirst).toEqual([true]);
    expect(secrets.values.get('desk_key')).toMatch(/^[A-Za-z0-9_-]{43}$/);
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

  it('keeps the key but nothing else when the server refuses the code', async () => {
    const { api, secrets, store } = setup(() => Promise.reject(new DeskApiError(404, 'code_unknown')));
    await expect(pair({ api, secrets, store }, 'ZZZZZZZZ', 'PC')).rejects.toMatchObject({ code: 'code_unknown' });
    expect([...secrets.values.keys()]).toEqual(['desk_key']);
    expect(await isPaired(store)).toBe(false);
  });

  it('reuses an existing key without saving a new one', async () => {
    const { api, hashes, secrets, store } = setup(() => Promise.resolve(result));
    secrets.values.set('desk_key', 'x'.repeat(43));
    const set = vi.spyOn(secrets, 'set');
    await pair({ api, secrets, store }, 'ABCD1234', 'PC');
    expect(set.mock.calls.map((c) => c[0])).toEqual(['backup_keys']);
    expect(hashes).toEqual([await sha256Hex('x'.repeat(43))]);
  });

  it('keeps the key after a lost answer and the retry sends the same hash', async () => {
    let attempt = 0;
    const { api, hashes, secrets, store } = setup(() => (attempt++ === 0 ? Promise.reject(new DeskApiError(0, 'offline')) : Promise.resolve(result)));
    await expect(pair({ api, secrets, store }, 'ABCD1234', 'PC')).rejects.toMatchObject({ status: 0 });
    const key = secrets.values.get('desk_key');
    expect(key).toBeDefined();
    expect(await isPaired(store)).toBe(false);
    await pair({ api, secrets, store }, 'ABCD1234', 'PC');
    expect(hashes).toHaveLength(2);
    expect(hashes[1]).toBe(hashes[0]);
    expect(secrets.values.get('desk_key')).toBe(key);
    expect(await isPaired(store)).toBe(true);
  });

  it('makes a new key once when the server says key_in_use', async () => {
    let attempt = 0;
    const { api, hashes, savedFirst, secrets, store } = setup(() => (attempt++ === 0 ? Promise.reject(new DeskApiError(409, 'key_in_use')) : Promise.resolve(result)));
    secrets.values.set('desk_key', 'o'.repeat(43));
    await pair({ api, secrets, store }, 'ABCD1234', 'PC');
    expect(hashes).toHaveLength(2);
    expect(hashes[1]).not.toBe(hashes[0]);
    expect(secrets.values.get('desk_key')).not.toBe('o'.repeat(43));
    expect(hashes[1]).toBe(await sha256Hex(secrets.values.get('desk_key') ?? ''));
    expect(savedFirst).toEqual([true, true]);
    expect(await isPaired(store)).toBe(true);
  });

  it('gives up after two key_in_use in a row', async () => {
    const { api, hashes, secrets, store } = setup(() => Promise.reject(new DeskApiError(409, 'key_in_use')));
    await expect(pair({ api, secrets, store }, 'ABCD1234', 'PC')).rejects.toMatchObject({ code: 'key_in_use' });
    expect(hashes).toHaveLength(2);
    expect(await isPaired(store)).toBe(false);
  });

  it('makes a 43-character base64url key', () => {
    for (let i = 0; i < 20; i++) expect(newDeskKey()).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(newDeskKey()).not.toBe(newDeskKey());
  });

  it('does not spend the one-time code when the secret store is missing', async () => {
    const { api, calls, secrets, store } = setup(() => Promise.resolve(result));
    secrets.get = () => Promise.reject(new Error('secret_store'));
    await expect(pair({ api, secrets, store }, 'ABCD1234', 'Mac')).rejects.toThrow('secret_store');
    expect(calls).toEqual([]);
    expect(await isPaired(store)).toBe(false);
  });
});

describe('failureCode', () => {
  it('names a failure by a fixed code, never its message or data', () => {
    expect(failureCode('secret_store')).toBe('secret_store');
    expect(failureCode('key ABCDEF1234 leaked')).toBe('string');
    expect(failureCode(new DeskApiError(500, 'error'))).toBe('api_500_error');
    expect(failureCode(new TypeError('01012345678 is not a function'))).toBe('TypeError');
    expect(failureCode(42)).toBe('number');
  });
});

describe('pair against an older server', () => {
  it('keeps the key the server made when it returns one', async () => {
    const serverKey = 's'.repeat(43);
    const { api, secrets, store } = setup(() => Promise.resolve({ ...result, desk_key: serverKey }));
    await pair({ api, secrets, store }, 'ABCD1234', 'Front PC');
    expect(secrets.values.get('desk_key')).toBe(serverKey);
  });
});
