// An in-memory stand-in for the Rust PIN commands (`src-tauri/src/pin.rs`):
// the same codes and lockout ladder, plaintext PINs. The real hashing and
// the ladder are tested in Rust.
import type { PinApi, PinCheck } from '../../src/desksync/pin';

export interface FakePin extends PinApi {
  pins: Map<string, { pin: string; failed: number; lockedUntil: number | null; level: number }>;
  now: number;
  calls: string[];
  integrityResult: 'ok' | 'corrupt';
}

const LOCKS = [60_000, 300_000, 1_800_000];

export function fakePin(now = 1_000_000): FakePin {
  const fake: FakePin = {
    pins: new Map(),
    now,
    calls: [],
    integrityResult: 'ok',
    set(staffId, pin, ownerPin) {
      fake.calls.push('set');
      if (!/^[0-9]{6}$/.test(pin)) return Promise.reject(new Error('bad_pin'));
      const owner = fake.pins.get('owner');
      if (owner === undefined && staffId !== 'owner') return Promise.reject(new Error('owner_first'));
      if (owner !== undefined && owner.pin !== ownerPin) return Promise.reject(new Error('owner_pin_wrong'));
      fake.pins.set(staffId, { pin, failed: 0, lockedUntil: null, level: 0 });
      return Promise.resolve();
    },
    verify(staffId, pin): Promise<PinCheck> {
      fake.calls.push('verify');
      const row = fake.pins.get(staffId);
      // Tauri rejects with the Rust error code, a plain string.
      // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
      if (row === undefined) return Promise.reject('no_pin');
      if (row.lockedUntil !== null && fake.now < row.lockedUntil) return Promise.resolve({ ok: false, locked_until: row.lockedUntil, tries_left: 0, newly_locked: false });
      if (row.pin === pin) {
        row.failed = 0;
        row.level = 0;
        row.lockedUntil = null;
        return Promise.resolve({ ok: true, locked_until: null, tries_left: 5, newly_locked: false });
      }
      row.failed += 1;
      if (row.failed >= 5) {
        row.lockedUntil = fake.now + (LOCKS[Math.min(row.level, 2)] ?? 0);
        row.level += 1;
        row.failed = 0;
        return Promise.resolve({ ok: false, locked_until: row.lockedUntil, tries_left: 0, newly_locked: true });
      }
      return Promise.resolve({ ok: false, locked_until: null, tries_left: 5 - row.failed, newly_locked: false });
    },
    has: (staffId) => Promise.resolve(fake.pins.has(staffId)),
    clear(staffId) {
      fake.pins.delete(staffId);
      return Promise.resolve();
    },
    integrity: () => Promise.resolve(fake.integrityResult),
  };
  return fake;
}
