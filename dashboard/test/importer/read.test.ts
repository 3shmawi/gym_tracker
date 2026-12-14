import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { readAccess } from '../../src/importer/read';
import { readAccessFile } from '../../src/importer/readClient';
import { MAX_FILE_BYTES } from '../../src/importer/source';
import { fixture } from './fixtures';

describe('readAccess', () => {
  it('reads the .accdb fixture: tables, columns and rows', () => {
    const r = readAccess(fixture('gym_small.accdb'));
    if (!r.ok) throw new Error(r.code);
    expect(r.tables.map((t) => t.rows.length).sort((a, b) => a - b)).toEqual([30, 58, 87]);
    for (const t of r.tables) expect(t.columns.length).toBeGreaterThan(1);
  });

  it('reads the older .mdb fixture the same way', () => {
    const a = readAccess(fixture('gym_small.accdb'));
    const b = readAccess(fixture('gym_small.mdb'));
    if (!a.ok || !b.ok) throw new Error('read failed');
    expect(b.tables.map((t) => t.rows.length)).toEqual(a.tables.map((t) => t.rows.length));
  });

  it('names the failures: password, not an Access file, empty, too big, damaged', () => {
    expect(readAccess(fixture('gym_password.accdb'))).toEqual({ ok: false, code: 'password' });
    expect(readAccess(fixture('not_access.accdb'))).toEqual({ ok: false, code: 'not_access' });
    expect(readAccess(new Uint8Array(0))).toEqual({ ok: false, code: 'empty' });
    expect(readAccess(new Uint8Array(MAX_FILE_BYTES + 1))).toEqual({ ok: false, code: 'too_big' });
    const damaged = fixture('gym_small.accdb').slice(0, 20_000);
    const r = readAccess(damaged);
    expect(r.ok).toBe(false);
    if (!r.ok) expect(['corrupt', 'empty']).toContain(r.code);
  });

  it('hostile bytes never throw', () => {
    const noise = new Uint8Array(5000);
    for (let i = 0; i < noise.length; i += 1) noise[i] = (i * 31 + 7) % 256;
    const head = fixture('gym_small.accdb').slice(0, 64);
    noise.set(head);
    expect(() => readAccess(noise)).not.toThrow();
    expect(readAccess(noise).ok).toBe(false);
  });
});

describe('readAccessFile (window side)', () => {
  it('refuses an empty or oversized file before reading it', async () => {
    let read = 0;
    const file = (size: number): Pick<File, 'size' | 'arrayBuffer'> => ({
      size,
      arrayBuffer: () => {
        read += 1;
        return Promise.resolve(new ArrayBuffer(0));
      },
    });
    expect(await readAccessFile(file(0))).toEqual({ ok: false, code: 'empty' });
    expect(await readAccessFile(file(MAX_FILE_BYTES + 1))).toEqual({ ok: false, code: 'too_big' });
    expect(read).toBe(0);
  });
});

describe('the importer stays local', () => {
  const dir = join(process.cwd(), 'src', 'importer');
  const files = readdirSync(dir).filter((f) => f.endsWith('.ts'));
  it('has no network, HTML injection or storage calls', () => {
    expect(files.length).toBeGreaterThan(5);
    for (const f of files) {
      const text = readFileSync(join(dir, f), 'utf8');
      for (const banned of ['fetch(', 'XMLHttpRequest', 'WebSocket', 'sendBeacon', 'innerHTML', 'localStorage', 'sessionStorage', 'eval(', 'posthog']) {
        expect(text.includes(banned), `${f} contains ${banned}`).toBe(false);
      }
    }
  });
});
