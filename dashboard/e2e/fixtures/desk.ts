// The Azm Desk (Tauri) build in a browser: `window.__TAURI_INTERNALS__.invoke`
// (what `@tauri-apps/api/core` calls) is backed by an in-memory fake of the desk
// commands that runs in this Node process: node:sqlite with the app's own
// migrations, the fake PIN and backup commands of the unit tests, and an
// in-memory credential store. The Edge Function `desk_api` and the Storage
// PUT are answered by `page.route`. No network, no real project, no keys.
import { expect, test as base, type Page, type Route } from '@playwright/test';
import { fakeBackup, type FakeBackup } from '../../test/desksync/fakeBackup';
import { fakePin, type FakePin } from '../../test/desksync/fakePin';
import { nodeSqliteDb } from '../../test/desksync/nodeDb';
import { createCustomer } from '../../src/desksync/customers';
import type { Actor } from '../../src/desksync/ctx';
import { addDays, businessDate } from '../../src/desksync/days';
import { uuidv7 } from '../../src/desksync/ids';
import { savePackage } from '../../src/desksync/packages';
import { loadSettings } from '../../src/desksync/settings';
import { DeskStore } from '../../src/desksync/store';
import { sellSubscription } from '../../src/desksync/subscriptions';
import { ar } from '../../src/i18n/ar';
import { en } from '../../src/i18n/en';

export { expect };
export type Lang = 'en' | 'ar';
export type Theme = 'light' | 'dark';

export const SUPABASE = 'https://abcdefghijklmnopqrst.supabase.co';
export const OWNER_PIN = '246810';
export const ANA_PIN = '111111';
export const CODE = 'K7QMR2X9';
const OWNER_ID = '0194a1b2-0000-7000-8000-000000000001';
const ANA_ID = '0194a1b2-0000-7000-8000-000000000002';

const strings = { en, ar } as const;
/** The desk's own message for a key, with {placeholders} filled (digits as the app writes them). */
export function dk(lang: Lang, key: keyof typeof en, values: Record<string, string | number> = {}): string {
  let text: string = strings[lang][key];
  for (const [name, value] of Object.entries(values)) text = text.replaceAll(`{${name}}`, String(value));
  return text;
}

interface ApiCall {
  route: string;
  body: Record<string, unknown>;
}

export interface Seed {
  license?: string;
  /** ms before now. */
  pairedAgo?: number;
  meta?: Record<string, string>;
  /** Local copies on this PC (made through the fake backup commands). */
  copies?: number;
  /** Refused txs in the outbox (a customer row with a name that must never be reported). */
  refused?: number;
  integrity?: 'ok' | 'corrupt';
}

export class DeskFake {
  readonly db = nodeSqliteDb();
  readonly pin: FakePin = fakePin(Date.now());
  readonly backup: FakeBackup = fakeBackup(this.db, () => Date.now());
  readonly secrets = new Map<string, string>();
  readonly calls: ApiCall[] = [];
  /** What `desk_api/pair` answers, or an error. */
  pairError: { status: number; error: string } | null = null;
  /** What `desk_api/status` says. */
  status: Record<string, unknown> = { desk_state: 'active', license: 'perpetual', cloud_until: null, needs_full_upload: false, keys: [], unseen_alerts: 0 };
  /** Turns the network off for the desk API (the browser stays "online"). */
  apiDown = false;
  /** Local reads whose SQL matches this fail (a page's "could not load" state). */
  failReads: RegExp | null = null;

  /** Paired desk with an owner and Ana (staff), restore done. */
  async seed(options: Seed = {}): Promise<void> {
    const now = Date.now();
    const insert = (id: string, name: string, role: string, permissions: string[]) =>
      this.db.tx([
        {
          sql: 'INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES (?, 1, ?, ?, ?, ?, ?, 1, 1)',
          params: [id, id, `tx-${id}`, name, role, JSON.stringify(permissions)],
        },
      ]);
    await insert(OWNER_ID, 'Owner', 'owner', ['sell', 'subscribe', 'check_in_override', 'void', 'discount_over_limit', 'expenses', 'cash', 'stock', 'reports']);
    await insert(ANA_ID, 'Ana', 'staff', ['sell']);
    const meta: Record<string, string> = {
      desk_id: '0194a1b2-0000-7000-8000-0000000000d0',
      gym_id: '0194a1b2-0000-7000-8000-0000000000b0',
      gym_name: 'Iron Gym',
      pulled_through: '0',
      paired_at: String(now - (options.pairedAgo ?? 86_400_000)),
      license: options.license ?? 'perpetual',
      restore_done: '1',
      owner_staff_id: OWNER_ID,
      last_push_at: String(now),
      last_pull_at: String(now),
      last_snapshot_at: String(now),
      last_local_copy_at: String(now),
      ...options.meta,
    };
    // `status` rewrites these meta keys at the first sync run, so the server says the same.
    this.status = { ...this.status, license: meta.license, desk_state: meta.desk_state ?? 'active' };
    await this.db.tx(Object.entries(meta).map(([key, value]) => ({ sql: 'INSERT INTO desk_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value', params: [key, value] })));
    this.secrets.set('desk_key', 'k'.repeat(43));
    await this.pin.set('owner', OWNER_PIN);
    await this.pin.set(ANA_ID, ANA_PIN, OWNER_PIN);
    for (let i = 0; i < (options.copies ?? 0); i += 1) {
      await this.backup.localMake();
      await new Promise((resolve) => setTimeout(resolve, 3)); // copy names are the time in ms
    }
    for (let n = 1; n <= (options.refused ?? 0); n += 1) {
      this.db.raw.exec(
        `INSERT INTO outbox (seq, tx_id, "table", action, "row", prev_hash, hash, created_at, sent_at, status, code) VALUES (${n}, 'tx${n}', 'customers', 'insert', '{"name":"Secret Person"}', '${'a'.repeat(64)}', '${'b'.repeat(64)}', 1, 2, 'rejected', 'amount_over_limit')`,
      );
    }
    if (options.integrity === 'corrupt') this.pin.integrityResult = 'corrupt';
  }

  /**
   * Test-only stand-in for the sale screen (W2b-2): a member, optionally with one
   * subscription, written through the desk's own functions (so every row passes
   * the same rules and the same outbox chain). Call after `seed()`, before or
   * after the page opens.
   */
  async member(name: string, options: { phone?: string; start?: number; days?: number; sessions?: number; pay?: number } = {}): Promise<{ id: string; barcode: string }> {
    const store = new DeskStore(this.db);
    const ctx = { store, clock: () => Date.now(), newId: uuidv7 };
    const actor: Actor = { staff: { id: OWNER_ID, name: 'Owner', role: 'owner', permissions: [], active: true } };
    const made = await createCustomer(ctx, actor, options.phone === undefined ? { name } : { name, phone: options.phone });
    if (options.start === undefined) return made;
    const packageId = await savePackage(ctx, actor, { name: `Plan ${uuidv7().slice(-6)}`, days: options.days ?? 30, list_price: 50_000, ...(options.sessions === undefined ? {} : { sessions: options.sessions }) });
    await sellSubscription(ctx, actor, {
      customerId: made.id,
      packageId,
      startDate: addDays(businessDate(ctx, await loadSettings(store)), options.start),
      discount: 0,
      ...(options.pay === undefined ? {} : { payment: { amount: options.pay, method: 'cash' } }),
    });
    return made;
  }

  /** Test-only: the same, for a member that was added through the screen (found by card number). */
  async sellTo(barcode: string, options: { start?: number; days?: number } = {}): Promise<void> {
    const rows = await this.db.query<{ id: string }>('SELECT id FROM customers WHERE barcode = ?', [barcode]);
    const id = rows[0]?.id;
    if (id === undefined) throw new Error(`no member ${barcode}`);
    const store = new DeskStore(this.db);
    const ctx = { store, clock: () => Date.now(), newId: uuidv7 };
    const actor: Actor = { staff: { id: OWNER_ID, name: 'Owner', role: 'owner', permissions: [], active: true } };
    const packageId = await savePackage(ctx, actor, { name: `Plan ${uuidv7().slice(-6)}`, days: options.days ?? 30, list_price: 50_000 });
    await sellSubscription(ctx, actor, { customerId: id, packageId, startDate: addDays(businessDate(ctx, await loadSettings(store)), options.start ?? 0), discount: 0 });
  }

  /** Installs the Tauri bridge, the language/theme and the API routes on [page]. */
  async install(page: Page, lang: Lang = 'ar', theme: Theme = 'light'): Promise<void> {
    await page.exposeFunction('__deskInvoke', async (cmd: string, args: Record<string, unknown>) => {
      try {
        return { ok: true, value: await this.invoke(cmd, args) };
      } catch (error: unknown) {
        return { ok: false, error: error instanceof Error ? error.message : String(error) };
      }
    });
    await page.addInitScript(
      ([language, scheme]) => {
        window.localStorage.setItem('azm.dashboard.prefs.v1', JSON.stringify({ lang: language, theme: scheme }));
        const bridge = window as unknown as { __deskInvoke: (cmd: string, args: unknown) => Promise<{ ok: boolean; value?: unknown; error?: string }> };
        (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__ = {
          transformCallback: () => 0,
          invoke: async (cmd: string, args: unknown) => {
            const sent = args instanceof Uint8Array ? Array.from(args) : args;
            const answer = await bridge.__deskInvoke(cmd, sent);
            // eslint-disable-next-line @typescript-eslint/only-throw-error
            if (!answer.ok) throw answer.error;
            return cmd === 'backup_take' ? new Uint8Array(answer.value as number[]).buffer : answer.value;
          },
        };
      },
      [lang, theme] as const,
    );
    await page.route(`${SUPABASE}/functions/v1/desk_api/*`, (route) => this.api(route));
    await page.route(`${SUPABASE}/storage/v1/object/**`, (route) => route.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: '{}' }));
  }

  private async invoke(cmd: string, args: Record<string, unknown>): Promise<unknown> {
    const text = (name: string): string => String(args[name]);
    switch (cmd) {
      case 'db_query':
        if (this.failReads?.test(text('sql')) === true) throw new Error('read_failed');
        return this.db.query(text('sql'), args.params as never);
      case 'db_tx':
        return this.db.tx(args.stmts as never);
      case 'secret_get':
        return this.secrets.get(text('name')) ?? null;
      case 'secret_set':
        this.secrets.set(text('name'), text('value'));
        return undefined;
      case 'secret_delete':
        this.secrets.delete(text('name'));
        return undefined;
      case 'pin_set':
        return this.pin.set(text('staffId'), text('pin'), typeof args.ownerPin === 'string' ? args.ownerPin : undefined);
      case 'pin_verify':
        return this.pin.verify(text('staffId'), text('pin'));
      case 'pin_has':
        return this.pin.has(text('staffId'));
      case 'pin_clear':
        return this.pin.clear(text('staffId'), text('ownerPin'));
      case 'db_integrity_check':
        return this.pin.integrity();
      case 'backup_snapshot_make':
        return this.backup.snapshotMake();
      case 'backup_take':
        return Array.from(await this.backup.take(text('token')));
      case 'backup_local_make':
        return this.backup.localMake();
      case 'backup_local_list':
        return this.backup.localList();
      case 'backup_local_restore':
        return this.backup.localRestore(text('name'));
      case 'plugin:app|version':
        return '0.1.0-e2e';
      default:
        throw new Error(`unknown_command ${cmd}`);
    }
  }

  private async api(route: Route): Promise<void> {
    const request = route.request();
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers: { ...cors, 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' } });
    const name = request.url().split('/').pop() ?? '';
    const body = (request.postDataJSON() ?? {}) as Record<string, unknown>;
    this.calls.push({ route: name, body });
    const reply = (status: number, json: unknown) => route.fulfill({ status, contentType: 'application/json', headers: cors, body: JSON.stringify(json) });
    if (this.apiDown) return route.abort('internetdisconnected');
    switch (name) {
      case 'pair':
        if (this.pairError !== null) return reply(this.pairError.status, { ok: false, error: this.pairError.error });
        return reply(200, {
          ok: true,
          desk_id: '0194a1b2-0000-7000-8000-0000000000d0',
          desk_key: 'k'.repeat(43),
          keys: [{ key_id: 'k1', key: btoa('mock-key') }],
          gym: { id: '0194a1b2-0000-7000-8000-0000000000b0', name: 'Iron Gym' },
          has_snapshot: false,
        });
      case 'status':
        return reply(200, { ok: true, server_time: Date.now(), ...this.status });
      case 'push': {
        const txs = (body.txs ?? []) as { tx_id: string }[];
        return reply(200, { ok: true, server_time: Date.now(), chain_seq: 0, results: txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
      }
      case 'pull':
        return reply(200, { ok: true, rows: [], through: 0 });
      case 'snapshot_get_url':
        return reply(404, { ok: false, error: 'none' });
      case 'snapshot_put_url':
        return reply(200, { ok: true, url: `${SUPABASE}/storage/v1/object/upload/sign/desk-snapshots/x?token=t`, path: 'x' });
      default:
        return reply(404, { ok: false, error: 'not_found' });
    }
  }
}

const cors = { 'access-control-allow-origin': '*' };

export const test = base.extend<{ desk: DeskFake }>({
  // eslint-disable-next-line no-empty-pattern -- Playwright requires a destructured first argument
  desk: async ({}, use) => {
    await use(new DeskFake());
  },
});

/** Opens the desk in [page] (Tauri bridge installed) and waits for the first screen. */
export async function openDesk(page: Page, desk: DeskFake, lang: Lang = 'ar', theme: Theme = 'light'): Promise<void> {
  await page.setViewportSize({ width: 1366, height: 768 });
  await desk.install(page, lang, theme);
  await page.goto('/');
}

/** Picks [name] on the lock screen or the F12 dialog and types the PIN on the keyboard. */
export async function signInAs(page: Page, name: string, pin: string): Promise<void> {
  await page.getByRole('radio', { name: new RegExp(name) }).check({ force: true });
  await page.keyboard.type(pin);
  await page.keyboard.press('Enter');
}

/** Sign in with a correct PIN and wait for the shell: its shortcuts (F2, F3, ...) exist only once it is up. */
export async function signInReady(page: Page, name: string, pin: string): Promise<void> {
  await signInAs(page, name, pin);
  await page.locator('.dk-who').waitFor();
}
