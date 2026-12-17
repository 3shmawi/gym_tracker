// Shared setup for the desk UI tests: a paired in-memory desk (node:sqlite),
// the fake PIN and backup commands, and small helpers to type and click.
import { render, type ComponentChildren } from 'preact';
import { act } from 'preact/test-utils';
import type { DeskDeps } from '../src/desk/deps';
import type { BackupCommands, CopyKind, LocalCopy } from '../src/desksync/backup';
import { createCustomer } from '../src/desksync/customers';
import type { DeskCtx } from '../src/desksync/ctx';
import { addDays, businessDate } from '../src/desksync/days';
import { savePackage } from '../src/desksync/packages';
import { loadSettings } from '../src/desksync/settings';
import { PERMISSIONS, StaffSession } from '../src/desksync/staff';
import { sellSubscription } from '../src/desksync/subscriptions';
import { ctxOf } from '../src/desk/pageEnv';
import { DeskStore } from '../src/desksync/store';
import { Syncer } from '../src/desksync/sync';
import { DeskApiError, type DoorCodeCheckResult, type DoorCodeRotateResult, type RequestDecideInput } from '../src/desksync/api';
import { I18nContext, makeI18n } from '../src/i18n';
import type { Lang } from '../src/core/prefs';
import { fakeCamera, fakePhotos, type FakeCamera, type FakePhotos } from './desksync/fakePhotos';
import { fakeUpdateCommands, type FakeUpdates } from './desksync/fakeUpdates';
import { Updater, type UpdateStatus } from '../src/desksync/updates';
import { fakePin } from './desksync/fakePin';
import { id } from './desksync/fixtures';
import { nodeSqliteDb } from './desksync/nodeDb';

export const OWNER = id(1);
export const ANA = id(2);
export const OWNER_PIN = '123456';
export const ANA_PIN = '111111';
export const COPY: LocalCopy = { name: '1765300000000.azmbak', at: 1_765_300_000_000, bytes: 11_744_051 };

export interface Rig {
  deps: DeskDeps;
  store: DeskStore;
  pin: ReturnType<typeof fakePin>;
  backup: BackupCommands & { restored: string[]; restoredKinds: (CopyKind | undefined)[]; made: number; failRestore: boolean };
  copied: string[];
  db: ReturnType<typeof nodeSqliteDb>;
  photos: FakePhotos;
  camera: FakeCamera;
  whatsapp: { calls: { digits: string; text: string }[]; fail: boolean };
  /** The door check-in QR calls: the codes asked about, what to answer, an error to answer instead. */
  door: { checks: string[]; rotates: number; current: string | null; made: string; error: DeskApiError | null };
  saved: { calls: { barcode: string; pngBase64: string }[]; fail: boolean };
  /** What `request_decide` was asked, and an error to answer instead. */
  decisions: { calls: RequestDecideInput[]; error: DeskApiError | null };
  /** The Rust update commands, scripted; `updater` runs on them (not started: tests call it). */
  updates: FakeUpdates;
  updater: Updater;
}

export function fakeBackupCommands(copies: LocalCopy[] = [], preUpdate: LocalCopy[] = []): Rig['backup'] {
  const calls = { restored: [] as string[], kinds: [] as (CopyKind | undefined)[], made: 0, failRestore: false };
  const info = { key_id: 'k', snapshot_seq: 0, snapshot_pulled_through: 0, at: 1_765_300_000_000 };
  return {
    get restored() {
      return calls.restored;
    },
    get restoredKinds() {
      return calls.kinds;
    },
    get made() {
      return calls.made;
    },
    get failRestore() {
      return calls.failRestore;
    },
    set failRestore(value: boolean) {
      calls.failRestore = value;
    },
    snapshotMake: () => Promise.reject(new Error('unused')),
    take: () => Promise.reject(new Error('unused')),
    restoreSnapshot: () => Promise.reject(new Error('unused')),
    localMake: () => {
      calls.made += 1;
      return Promise.resolve({ ...info, bytes: 10, name: COPY.name, extra_failed: false });
    },
    localList: (kind) => Promise.resolve(kind === 'pre_update' ? preUpdate : copies),
    localRestore: (name, kind) => {
      if (calls.failRestore) return Promise.reject(new Error('bad_format'));
      calls.restored.push(name);
      calls.kinds.push(kind);
      return Promise.resolve({ snapshot_seq: 0, snapshot_pulled_through: 0, snapshot_at: 0 });
    },
  };
}

export interface RigOptions {
  /** Paired with an owner and Ana, restore done (default) or a blank PC. */
  paired?: boolean;
  copies?: LocalCopy[];
  /** Copies made right before an update installed. */
  preUpdate?: LocalCopy[];
  /** What `update_status` starts with. */
  update?: Partial<UpdateStatus>;
  license?: string;
  pairedAt?: number;
  meta?: Record<string, string>;
}

export async function makeRig(options: RigOptions = {}): Promise<Rig> {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  const pin = fakePin(Date.now());
  const backup = fakeBackupCommands(options.copies ?? [], options.preUpdate ?? []);
  const copied: string[] = [];
  if (options.paired !== false) {
    const insert = (rowId: string, name: string, role: string, permissions: string[]) =>
      db.tx([
        {
          sql: 'INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES (?, 1, ?, ?, ?, ?, ?, 1, 1)',
          params: [rowId, rowId, `tx-${rowId}`, name, role, JSON.stringify(permissions)],
        },
      ]);
    await insert(OWNER, 'Owner', 'owner', [...PERMISSIONS]);
    await insert(ANA, 'Ana', 'staff', ['sell']);
    await store.setMetaMany({
      desk_id: 'desk',
      gym_name: 'Iron Gym',
      paired_at: String(options.pairedAt ?? Date.now() - 86_400_000),
      license: options.license ?? 'perpetual',
      restore_done: '1',
      owner_staff_id: OWNER,
      last_push_at: String(Date.now()),
      last_pull_at: String(Date.now()),
      last_local_copy_at: String(Date.now()),
      ...options.meta,
    });
    await pin.set('owner', OWNER_PIN);
    await pin.set(ANA, ANA_PIN, OWNER_PIN);
  }
  const api = {
    push: () => Promise.resolve({ server_time: 1, chain_seq: 0, results: [] }),
    pull: () => Promise.resolve({ rows: [], through: 0 }),
    status: () => Promise.reject(new DeskApiError(0, 'network')),
  };
  const photos = fakePhotos();
  const camera = fakeCamera();
  const syncer = new Syncer({ store, api });
  const saved: { calls: { barcode: string; pngBase64: string }[]; fail: boolean } = { calls: [], fail: false };
  const whatsapp: { calls: { digits: string; text: string }[]; fail: boolean } = { calls: [], fail: false };
  const decisions: { calls: RequestDecideInput[]; error: DeskApiError | null } = { calls: [], error: null };
  // `current` is the code the fake server knows (null: the gym has none); a rotate makes `made` the current one.
  const door: Rig['door'] = { checks: [], rotates: 0, current: null, made: 'MMMMMMMMMMMMMMMM', error: null };
  const updates = fakeUpdateCommands(options.update);
  const updater = new Updater({ commands: updates });
  const deps: DeskDeps = {
    store,
    syncer,
    backup,
    updates: updater,
    photos,
    camera,
    pin,
    staff: new StaffSession({ store, pin }),
    completePairing: () => Promise.resolve(),
    pair: () => Promise.resolve(),
    restoreCloud: () => Promise.resolve(),
    appVersion: () => Promise.resolve('0.1.0'),
    print: () => undefined,
    requestDecide: (input) => {
      if (decisions.error !== null) return Promise.reject(decisions.error);
      decisions.calls.push(input);
      return Promise.resolve({ ok: true });
    },
    doorCodeCheck: (code): Promise<DoorCodeCheckResult> => {
      if (door.error !== null) return Promise.reject(door.error);
      door.checks.push(code);
      if (door.current === null) return Promise.resolve({ match: false, none: true });
      return Promise.resolve({ match: code === door.current });
    },
    doorCodeRotate: (): Promise<DoorCodeRotateResult> => {
      if (door.error !== null) return Promise.reject(door.error);
      door.rotates += 1;
      door.current = door.made;
      return Promise.resolve({ code: door.made, rotated_at: new Date().toISOString() });
    },
    linkCode: () => Promise.resolve({ code: 'K7QMR2', expires_at: new Date(Date.now() + 86_400_000).toISOString() }),
    openWhatsapp: (digits, text) => {
      if (whatsapp.fail) return Promise.reject(new Error('open_failed'));
      whatsapp.calls.push({ digits, text });
      return Promise.resolve();
    },
    saveCardImage: (barcode, pngBase64) => {
      if (saved.fail) return Promise.reject(new Error('write_failed'));
      saved.calls.push({ barcode, pngBase64 });
      return Promise.resolve(`azm-card-${barcode}.png`);
    },
    copyText: (text) => {
      copied.push(text);
      return Promise.resolve();
    },
  };
  return { deps, store, pin, backup, copied, db, photos, camera, whatsapp, saved, decisions, door, updates, updater };
}

let host: HTMLElement | null = null;

export function mount(): void {
  host = document.createElement('div');
  document.body.appendChild(host);
}

export function unmount(): void {
  if (host === null) return;
  const el = host;
  // Inside act(): Preact runs the effects it queued for after paint now, not on a
  // timer that would fire after the test environment is gone.
  void act(() => {
    render(null, el);
  });
  host.remove();
  host = null;
}

export const root = (): HTMLElement => {
  if (host === null) throw new Error('not mounted');
  return host;
};

export const text = (): string => root().textContent;

export async function show(node: ComponentChildren, lang: Lang = 'en'): Promise<void> {
  await act(() => {
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, root());
  });
  await settle();
}

/** Lets promises (node:sqlite is synchronous underneath) and effects finish. */
/** Preact runs effects after paint (a 100 ms fallback outside `act`): each round flushes one level of effect → promise → render. */
export const settle = async (): Promise<void> => {
  for (let i = 0; i < 6; i += 1) await act(() => new Promise((resolve) => setTimeout(resolve, 2)));
};

export async function press(key: string, target: EventTarget = document.body): Promise<void> {
  await act(() => {
    target.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
  });
  await settle();
}

export async function typeDigits(digits: string): Promise<void> {
  for (const digit of Array.from(digits)) await press(digit);
}

export function button(name: string | RegExp): HTMLButtonElement {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('button')).find((b) => {
    const label = b.getAttribute('aria-label') ?? b.textContent;
    return typeof name === 'string' ? label === name || b.textContent.trim().startsWith(name) : name.test(label);
  });
  if (found === undefined) throw new Error(`no button ${String(name)}`);
  return found;
}

export async function click(el: HTMLElement): Promise<void> {
  await act(() => {
    el.click();
  });
  await settle();
}

export async function fill(input: HTMLInputElement, value: string): Promise<void> {
  await act(() => {
    input.value = value;
    input.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await settle();
}

// The type parameter only names what the test expects to find (like querySelector's own).
// eslint-disable-next-line @typescript-eslint/no-unnecessary-type-parameters
export function q<T extends Element = HTMLElement>(selector: string): T {
  const el = root().querySelector<T>(selector);
  if (el === null) throw new Error(`missing ${selector}`);
  return el;
}

/** Picks a person on the lock screen and types their PIN. */
export async function signIn(name: string, pin: string): Promise<void> {
  const radio = Array.from(root().querySelectorAll<HTMLInputElement>('input[type=radio][name=dk-staff]')).find((r) => r.closest('label')?.textContent.includes(name) === true);
  if (radio === undefined) throw new Error(`no staff ${name}`);
  await click(radio);
  await typeDigits(pin);
  await press('Enter');
}

/** The whole page as markup text (attributes included), to prove a secret is nowhere in it. */
export const domDump = (): string => new XMLSerializer().serializeToString(document.body);

// ---- W2b-1: a gym with members, and helpers for the check-in screen ----

const ownerRow = { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [...PERMISSIONS], active: true };
const packageIds = new WeakMap<DeskStore, Map<string, string>>();

export const ctxFor = (rig: Rig): DeskCtx => ctxOf(rig.deps);

/** Today in the gym's zone (what the desk calls "today"). */
export async function gymToday(rig: Rig): Promise<string> {
  return businessDate(ctxFor(rig), await loadSettings(rig.store));
}

export interface MemberOptions {
  phone?: string;
  /** Start of the subscription, days from today (negative: in the past). Omitted: no subscription. */
  start?: number;
  days?: number;
  sessions?: number;
  /** Piastres paid on the spot. */
  pay?: number;
  pkg?: string;
}

/** A member (and optionally one subscription), written like the real screens do. */
export async function addMember(rig: Rig, name: string, options: MemberOptions = {}): Promise<{ id: string; barcode: string; subscriptionId: string | null }> {
  const ctx = ctxFor(rig);
  const actor = { staff: ownerRow };
  const made = await createCustomer(ctx, actor, options.phone === undefined ? { name } : { name, phone: options.phone });
  if (options.start === undefined) return { ...made, subscriptionId: null };
  const pkgName = options.pkg ?? `Plan ${options.days ?? 30}${options.sessions === undefined ? '' : `/${options.sessions}`}`;
  const cache = packageIds.get(rig.store) ?? new Map<string, string>();
  packageIds.set(rig.store, cache);
  let packageId = cache.get(pkgName);
  if (packageId === undefined) {
    packageId = await savePackage(ctx, actor, { name: pkgName, days: options.days ?? 30, list_price: 50_000, ...(options.sessions === undefined ? {} : { sessions: options.sessions }) });
    cache.set(pkgName, packageId);
  }
  const startDate = addDays(await gymToday(rig), options.start);
  const sold = await sellSubscription(ctx, actor, {
    customerId: made.id,
    packageId,
    startDate,
    discount: 0,
    ...(options.pay === undefined ? {} : { payment: { amount: options.pay, method: 'cash' } }),
  });
  return { ...made, subscriptionId: sold.subscriptionId };
}

/** Types into the scan field and submits it (a scanner: text, then Enter). */
export async function scan(value: string): Promise<void> {
  const input = q<HTMLInputElement>('input[data-scan]');
  await fill(input, value);
  await act(() => {
    input.form?.requestSubmit();
  });
  await settle();
}

export const rowsOf = (rig: Rig, sql: string): Promise<Record<string, unknown>[]> => rig.store.read<Record<string, unknown>>(sql);
