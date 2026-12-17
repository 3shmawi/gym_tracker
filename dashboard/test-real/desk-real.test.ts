// The desk's real client code against the REAL local Supabase stack: real
// database (all migrations), real Auth, real `desk_api` Edge Function. The
// vitest and Playwright desk tests use a fake server, so a disagreement
// between desk and server (a pairing bug once slipped through) could not show
// up there. Run by the `desk-real` CI job and by hand: docs/features/desk.md → Tests.
//
// It needs the LOCAL stack's public dev keys (`supabase status -o env`), never a
// real project's. Without them the whole file is skipped.
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { DeskApi, DeskApiError } from '../src/desksync/api';
import { checkInByBarcode } from '../src/desksync/checkin';
import type { Actor, DeskCtx } from '../src/desksync/ctx';
import { createCustomer } from '../src/desksync/customers';
import { localDate } from '../src/desksync/days';
import { newDeskKey, sha256Hex } from '../src/desksync/deskKey';
import { uuidv7 } from '../src/desksync/ids';
import { savePackage } from '../src/desksync/packages';
import { completePairing, isPaired, pairingStep, type CompletePairingDeps } from '../src/desksync/pairing';
import { addProduct } from '../src/desksync/products';
import { sellProducts } from '../src/desksync/sales';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { DeskStore } from '../src/desksync/store';
import { sellSubscription } from '../src/desksync/subscriptions';
import { Syncer } from '../src/desksync/sync';
import { fakeBackup } from '../test/desksync/fakeBackup';
import { fakePin } from '../test/desksync/fakePin';
import { memorySecrets } from '../test/desksync/memorySecrets';
import { nodeSqliteDb } from '../test/desksync/nodeDb';

const URL = process.env.SUPABASE_URL ?? '';
const ANON_KEY = process.env.SUPABASE_ANON_KEY ?? '';
const SERVICE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY ?? '';
const configured = URL !== '' && ANON_KEY !== '' && SERVICE_KEY !== '';
if (!configured) {
  process.stderr.write('desk-real: skipped. Set SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY to the local stack (supabase status -o env).\n');
}

const PASSWORD = 'Desk-real-e2e-pass-1';
const OWNER_PIN = '123456';
const RUN = `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;

const clientOptions = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } } as const;

/** Throws the Supabase error (its message) or returns the data. */
function must<T>(result: { data: T; error: { message: string } | null }, what: string): NonNullable<T> {
  if (result.error !== null) throw new Error(`${what}: ${result.error.message}`);
  if (result.data === null || result.data === undefined) throw new Error(`${what}: no data`);
  return result.data;
}

/** One table row read through PostgREST (untyped client): the columns we select. */
type Rows<T> = T[];

interface Owner {
  gymId: string;
  /** Signed in with the publishable (anon) key, like the owner web. */
  client: SupabaseClient;
}

/** A gym with a signed-in owner: what the owner web has before it asks for a pairing code. */
async function makeOwner(admin: SupabaseClient, label: string): Promise<Owner> {
  const email = `desk-real-${label}-${RUN}@example.test`;
  const created = await admin.auth.admin.createUser({ email, password: PASSWORD, email_confirm: true });
  if (created.error !== null) throw new Error(`create user: ${created.error.message}`);
  const userId = created.data.user.id;
  const gym = must(await admin.from('gyms').insert({ name: `Real Gym ${label} ${RUN}`.slice(0, 60) }).select('id').single(), 'create gym');
  const person = must(await admin.from('people').insert({ auth_user_id: userId, display_name: `Owner ${label}` }).select('id').single(), 'create person');
  must(
    await admin
      .from('memberships')
      .insert({ gym_id: gym.id, person_id: person.id, display_name: `Owner ${label}`, role: 'owner', status: 'active', joined_at: new Date().toISOString() })
      .select('id')
      .single(),
    'create membership',
  );
  const client = createClient(URL, ANON_KEY, clientOptions);
  const signedIn = await client.auth.signInWithPassword({ email, password: PASSWORD });
  if (signedIn.error !== null) throw new Error(`owner sign in: ${signedIn.error.message}`);
  return { gymId: String(gym.id), client };
}

async function pairingCode(owner: Owner): Promise<string> {
  const answer = must(await owner.client.rpc('desk_pairing_create', { p_gym_id: owner.gymId }), 'desk_pairing_create') as { code?: unknown };
  if (typeof answer.code !== 'string') throw new Error('desk_pairing_create: no code');
  return answer.code;
}

interface Desk {
  db: ReturnType<typeof nodeSqliteDb>;
  store: DeskStore;
  secrets: ReturnType<typeof memorySecrets>;
  api: DeskApi;
  syncer: Syncer;
  deps: CompletePairingDeps;
  ctx: DeskCtx;
}

/** One PC: its own SQLite, credential store and PIN store, talking to the real server. */
function makeDesk(): Desk {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  const secrets = memorySecrets();
  const api = new DeskApi({ supabaseUrl: URL, getKey: () => secrets.get('desk_key') });
  const syncer = new Syncer({ store, api });
  const deps: CompletePairingDeps = { api, secrets, store, backup: fakeBackup(db), pin: fakePin(), pull: () => syncer.pullForRestore() };
  return { db, store, secrets, api, syncer, deps, ctx: { store, clock: Date.now, newId: uuidv7 } };
}

/** The first-run flow as the pairing screen runs it: code, owner PIN, restore from Cloud, owner row. */
function pairDesk(desk: Desk, code: string, deviceName: string): Promise<void> {
  return completePairing(desk.deps, { code, deviceName, ownerPin: OWNER_PIN, ownerName: 'Owner' });
}

async function ownerActor(desk: Desk): Promise<Actor> {
  const id = await desk.store.getMeta('owner_staff_id');
  if (id === null) throw new Error('the desk has no owner row');
  const staff: StaffRow = { id, name: 'Owner', role: 'owner', permissions: [...PERMISSIONS], active: true };
  return { staff };
}

async function syncOnce(desk: Desk): Promise<void> {
  await desk.syncer.runOnce();
  const status = desk.syncer.getStatus();
  expect({ state: status.state, lastError: status.lastError, pending: status.pending }).toEqual({ state: 'idle', lastError: null, pending: 0 });
}

async function expectApiError(promise: Promise<unknown>, status: number, code: string): Promise<void> {
  const error = await promise.then(
    () => null,
    (e: unknown) => e,
  );
  expect(error).toBeInstanceOf(DeskApiError);
  expect({ status: (error as DeskApiError).status, code: (error as DeskApiError).code }).toEqual({ status, code });
}

describe.skipIf(!configured)('desk against the real Supabase stack and desk_api', () => {
  // Not created without keys (an empty URL throws, and the describe body runs even when skipped).
  const admin = configured ? createClient(URL, SERVICE_KEY, clientOptions) : (null as unknown as SupabaseClient);
  const shared = {
    gymA: null as unknown as Owner,
    gymB: null as unknown as Owner,
    code1: '',
    desk1: null as unknown as Desk,
    desk2: null as unknown as Desk,
    deskIds: { one: '', two: '' },
    customerId: '',
    barcode: '',
    subscriptionId: '',
    saleId: '',
    checkInId: '',
  };

  it('step 1: the owner signs up, has a gym and asks for a pairing code', async () => {
    shared.gymA = await makeOwner(admin, 'A');
    shared.code1 = await pairingCode(shared.gymA);
    expect(shared.code1).toMatch(/^[A-Z0-9]{8}$/);
  });

  it('step 2: desk 1 pairs with the code and PIN; its key works (status answers ok)', async () => {
    const desk = makeDesk();
    shared.desk1 = desk;
    expect(await pairingStep({ store: desk.store, pin: desk.deps.pin })).toBe('code');
    await pairDesk(desk, shared.code1, 'Front PC');
    expect(await isPaired(desk.store)).toBe(true);
    expect(await pairingStep({ store: desk.store, pin: desk.deps.pin })).toBe('done');
    expect(await desk.store.getMeta('gym_id')).toBe(shared.gymA.gymId);
    const deskId = await desk.store.getMeta('desk_id');
    expect(deskId).not.toBeNull();
    shared.deskIds.one = deskId ?? '';
    expect(await desk.secrets.get('desk_key')).not.toBeNull();

    const status = await desk.api.status(shared.deskIds.one);
    expect(status.desk_state).toBe('active');

    const registered = must(await admin.from('gym_desks').select('id, status').eq('gym_id', shared.gymA.gymId), 'gym_desks') as Rows<{ id: string; status: string }>;
    expect(registered).toEqual([{ id: shared.deskIds.one, status: 'active' }]);
  });

  it('step 3: desk 1 adds a member, a subscription, a sale and a check-in, then syncs; the rows are on the server', async () => {
    const { ctx } = shared.desk1;
    const owner = await ownerActor(shared.desk1);
    const today = localDate(Date.now(), 'Africa/Cairo');

    const packageId = await savePackage(ctx, owner, { name: 'Monthly', days: 30, list_price: 50_000 });
    const customer = await createCustomer(ctx, owner, { name: 'Ahmed Ali' });
    shared.customerId = customer.id;
    shared.barcode = customer.barcode;
    const sub = await sellSubscription(ctx, owner, { customerId: customer.id, packageId, startDate: today, discount: 0, payment: { amount: 50_000, method: 'cash' } });
    shared.subscriptionId = sub.subscriptionId;
    const productId = await addProduct(ctx, owner, { name: 'Water', price: 2500 });
    const sale = await sellProducts(ctx, owner, { lines: [{ productId, qty: 2 }], discount: 0, method: 'cash' });
    shared.saleId = sale.saleId;
    expect(sale.total).toBe(5000);
    const checkIn = await checkInByBarcode(ctx, owner, customer.barcode);
    expect(checkIn.kind).toBe('ok');
    if (checkIn.kind === 'ok') shared.checkInId = checkIn.checkInId;

    await syncOnce(shared.desk1);

    const gym = shared.gymA.gymId;
    const customers = must(await admin.from('desk_customers').select('id, name, barcode').eq('gym_id', gym), 'desk_customers') as Rows<{ id: string; name: string; barcode: string }>;
    expect(customers).toEqual([{ id: customer.id, name: 'Ahmed Ali', barcode: customer.barcode }]);
    const subs = must(await admin.from('desk_subscriptions').select('id').eq('gym_id', gym), 'desk_subscriptions') as Rows<{ id: string }>;
    expect(subs.map((r) => r.id)).toEqual([sub.subscriptionId]);
    const sales = must(await admin.from('desk_sales').select('id, kind').eq('gym_id', gym), 'desk_sales') as Rows<{ id: string; kind: string }>;
    expect(sales).toEqual([{ id: sale.saleId, kind: 'sale' }]);
    const payments = must(await admin.from('desk_payments').select('amount, sale_id').eq('gym_id', gym), 'desk_payments') as Rows<{ amount: number | string; sale_id: string | null }>;
    expect(payments.map((p) => Number(p.amount)).sort((a, b) => a - b)).toEqual([5000, 50_000]);
    expect(payments.some((p) => p.sale_id === sale.saleId)).toBe(true);
    const checkIns = must(await admin.from('desk_check_ins').select('id, result, customer_id').eq('gym_id', gym), 'desk_check_ins') as Rows<{ id: string; result: string; customer_id: string }>;
    expect(checkIns).toEqual([{ id: shared.checkInId, result: 'ok', customer_id: customer.id }]);
  });

  it('step 4: the owner web read API shows the sale (report_today)', async () => {
    const report = must(await shared.gymA.client.rpc('report_today', { p_gym_id: shared.gymA.gymId }), 'report_today') as {
      desk: { state: string };
      money_in: { total: number; sales: number; subscriptions: number };
      check_ins: { today: number };
    };
    expect(report.desk.state).toBe('active');
    expect(report.money_in.sales).toBe(5000);
    expect(report.money_in.subscriptions).toBe(50_000);
    expect(report.money_in.total).toBe(55_000);
    expect(report.check_ins.today).toBe(1);
  });

  it('step 5: a second PC pairs with a new code and gets desk 1\'s data back (restore on a new PC)', async () => {
    const code2 = await pairingCode(shared.gymA);
    const desk = makeDesk();
    shared.desk2 = desk;
    await pairDesk(desk, code2, 'New PC');
    const deskId = await desk.store.getMeta('desk_id');
    shared.deskIds.two = deskId ?? '';
    expect(shared.deskIds.two).not.toBe('');
    expect(shared.deskIds.two).not.toBe(shared.deskIds.one);
    expect(await pairingStep({ store: desk.store, pin: desk.deps.pin })).toBe('done');

    const members = await desk.store.read<{ id: string; name: string; barcode: string }>('SELECT id, name, barcode FROM customers');
    expect(members).toEqual([{ id: shared.customerId, name: 'Ahmed Ali', barcode: shared.barcode }]);
    expect(await desk.store.read<{ id: string }>('SELECT id FROM subscriptions')).toEqual([{ id: shared.subscriptionId }]);
    expect((await desk.store.read<{ id: string }>('SELECT id FROM sales')).map((r) => r.id)).toEqual([shared.saleId]);
    expect((await desk.store.read<{ id: string }>('SELECT id FROM check_ins')).map((r) => r.id)).toEqual([shared.checkInId]);
    // The restored desk keeps working: its own owner row went to the server as a new op.
    await syncOnce(desk);

    const desks = must(await admin.from('gym_desks').select('id, status').eq('gym_id', shared.gymA.gymId), 'gym_desks') as Rows<{ id: string; status: string }>;
    const byId = new Map(desks.map((d) => [d.id, d.status]));
    expect(byId.get(shared.deskIds.two)).toBe('active');
    expect(byId.get(shared.deskIds.one)).toBe('retired');
  });

  it('step 6a: a used pairing code gives code_used', async () => {
    const attempt = new DeskApi({ supabaseUrl: URL, getKey: () => Promise.resolve(null) }).pair(shared.code1, 'Third PC', await sha256Hex(newDeskKey()));
    await expectApiError(attempt, 410, 'code_used');
  });

  it('step 6b: an unknown pairing code gives code_unknown', async () => {
    const attempt = new DeskApi({ supabaseUrl: URL, getKey: () => Promise.resolve(null) }).pair('ZZZZZZZZ', 'Third PC', await sha256Hex(newDeskKey()));
    await expectApiError(attempt, 404, 'code_unknown');
  });

  it('step 6c: the retired desk 1 is refused for pull (not_active) but may still push and ask status', async () => {
    const { api } = shared.desk1;
    await expectApiError(api.pull({ desk_id: shared.deskIds.one, after_server_seq: 0, include_own: true, limit: 10 }), 403, 'not_active');
    const status = await api.status(shared.deskIds.one);
    expect(status.desk_state).toBe('retired');
  });

  it('step 6d: a revoked desk key is refused everywhere (desk_revoked)', async () => {
    // desk_revoke returns void: only the error matters.
    const revoked = await shared.gymA.client.rpc('desk_revoke', { p_gym_id: shared.gymA.gymId, p_desk_id: shared.deskIds.two });
    expect(revoked.error).toBeNull();
    const { api } = shared.desk2;
    await expectApiError(api.status(shared.deskIds.two), 401, 'desk_revoked');
    await expectApiError(api.pull({ desk_id: shared.deskIds.two, after_server_seq: 0, include_own: true, limit: 10 }), 401, 'desk_revoked');
  });

  it('step 6e: a desk of gym A cannot read gym B, nor use B\'s desk id', async () => {
    // Gym A needs an active desk again (desk 2 was revoked above).
    const codeA = await pairingCode(shared.gymA);
    const deskA = makeDesk();
    await pairDesk(deskA, codeA, 'A again');
    const deskAId = (await deskA.store.getMeta('desk_id')) ?? '';

    shared.gymB = await makeOwner(admin, 'B');
    const deskB = makeDesk();
    await pairDesk(deskB, await pairingCode(shared.gymB), 'B PC');
    const deskBId = (await deskB.store.getMeta('desk_id')) ?? '';
    expect(await deskB.store.getMeta('gym_id')).toBe(shared.gymB.gymId);
    const ownerB = await ownerActor(deskB);
    await createCustomer(deskB.ctx, ownerB, { name: 'Bravo Member' });
    await syncOnce(deskB);

    const pulledByA = await deskA.api.pull({ desk_id: deskAId, after_server_seq: 0, include_own: true, limit: 1000 });
    const textA = JSON.stringify(pulledByA.rows);
    expect(textA).toContain('Ahmed Ali');
    expect(textA).not.toContain('Bravo Member');
    const pulledByB = await deskB.api.pull({ desk_id: deskBId, after_server_seq: 0, include_own: true, limit: 1000 });
    const textB = JSON.stringify(pulledByB.rows);
    expect(textB).toContain('Bravo Member');
    expect(textB).not.toContain('Ahmed Ali');

    // Gym A's key with gym B's desk id is not accepted.
    await expectApiError(deskA.api.pull({ desk_id: deskBId, after_server_seq: 0, include_own: true, limit: 1000 }), 401, 'desk_key_invalid');
    await expectApiError(deskA.api.status(deskBId), 401, 'desk_key_invalid');

    // The server tables agree: each gym holds only its own member.
    const mine = must(await admin.from('desk_customers').select('name').eq('gym_id', shared.gymA.gymId), 'A customers') as Rows<{ name: string }>;
    const theirs = must(await admin.from('desk_customers').select('name').eq('gym_id', shared.gymB.gymId), 'B customers') as Rows<{ name: string }>;
    expect(mine.map((r) => r.name)).toEqual(['Ahmed Ali']);
    expect(theirs.map((r) => r.name)).toEqual(['Bravo Member']);

    // Owner B cannot ask for gym A's pairing code or report.
    const denied = await shared.gymB.client.rpc('desk_pairing_create', { p_gym_id: shared.gymA.gymId });
    expect(denied.error).not.toBeNull();
    const deniedReport = await shared.gymB.client.rpc('report_today', { p_gym_id: shared.gymA.gymId });
    expect(deniedReport.error).not.toBeNull();
  });
});
