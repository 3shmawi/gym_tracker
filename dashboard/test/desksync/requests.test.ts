import { describe, expect, it, vi } from 'vitest';
import { DeskApiError, type RequestDecideInput, type RequestFailCode } from '../../src/desksync/api';
import { openShift } from '../../src/desksync/cash';
import { archiveCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { savePackage } from '../../src/desksync/packages';
import { decideRequest, KEEP_CLOSED_MS, listRequests, openRequestCount, recordAcceptedRequests, RequestDecideError } from '../../src/desksync/requests';
import { freeze, sellSubscription, voidSubscription } from '../../src/desksync/subscriptions';
import { actorOf, addCustomer, addPackage, customerWithSub, expectValidChain, makeDesk, NOW, OWNER_ID, outboxCount, setReadOnly, staffWith, TODAY, type Desk } from './deskHelpers';
import { id } from './fixtures';

const DAY = 86_400_000;
const rid = (n: number) => id(0xc100 + n);

/** The server's row of a request, as `pull` hands it out. */
async function pullRequest(desk: Desk, n: number, over: Record<string, unknown> = {}): Promise<string> {
  const row = {
    id: rid(n),
    customer_id: id(0xeee),
    kind: 'renew',
    status: 'accepted',
    created_at: NOW - 3_600_000,
    updated_at: NOW - 1_800_000,
    closed_at: null,
    package_id: null,
    package_name: 'Monthly',
    price: 50_000,
    method: 'transfer',
    payer: 'Ahmed Ali',
    reference: 'REF123',
    subscription_id: null,
    reason: null,
    decided_by: 'owner',
    decided_at: NOW - 1_800_000,
    decline_reason: null,
    checking_note: null,
    fail_code: null,
    close_note: null,
    done_at: null,
    server_seq: n,
    gym_id: 'g',
    membership_id: 'm',
    person_id: 'p',
    ...over,
  };
  await desk.store.applyPulled([{ table: 'member_requests', row }]);
  return rid(n);
}

/** A member whose 30-day subscription began 10 days ago (so a renewal starts in 20 days), set up before the request was made. */
async function member(desk: Desk, pkg: Record<string, unknown> = {}): Promise<{ customerId: string; subscriptionId: string; packageId: string }> {
  desk.clock.now = NOW - 10 * DAY;
  const s = await customerWithSub(desk, pkg, '2026-11-29');
  desk.clock.now = NOW;
  return s;
}

const subs = (desk: Desk) => desk.store.read<Record<string, unknown>>('SELECT * FROM subscriptions ORDER BY created_at, id');
const payments = (desk: Desk) => desk.store.read<Record<string, unknown>>('SELECT * FROM payments ORDER BY created_at, id');
const events = (desk: Desk) => desk.store.read<Record<string, unknown>>("SELECT * FROM subscription_events WHERE kind = 'frozen' ORDER BY created_at, id");
const mark = async (desk: Desk, requestId: string) => (await desk.store.read<{ outcome: string | null; handled_at: number | null; apply_fail: string | null }>('SELECT outcome, handled_at, apply_fail FROM member_requests WHERE id = ?', [requestId]))[0];

const failApi = () => {
  const calls: { request_id: string; code: RequestFailCode }[] = [];
  return { calls, api: { requestFailed: (r: { request_id: string; code: RequestFailCode }) => { calls.push(r); return Promise.resolve({ ok: true as const }); } } };
};

describe('pulled member requests', () => {
  it('are stored with only their own columns, never touch the outbox, and a pull does not undo the desk marks', async () => {
    const desk = await makeDesk();
    const s = await member(desk, {});
    const before = await outboxCount(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, evil: 1, handled_at: 5, outcome: 'applied' });
    expect(await outboxCount(desk)).toBe(before);
    expect((await mark(desk, r))?.handled_at).toBeNull();
    await desk.store.markMemberRequestHandled(r, 'applied');
    await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, status: 'done', done_at: NOW });
    expect((await mark(desk, r))?.outcome).toBe('applied');
  });

  it('keeps hostile text as text', async () => {
    const desk = await makeDesk();
    const hostile = "x'); DROP TABLE member_requests; --";
    const r = await pullRequest(desk, 1, { payer: hostile, reference: 'A-1' });
    const rows = await desk.store.read<{ payer: string }>('SELECT payer FROM member_requests WHERE id = ?', [r]);
    expect(rows[0]?.payer).toBe(hostile);
  });
});

describe('recordAcceptedRequests: a renewal', () => {
  it('sells the subscription at the stored price, starting when the current one ends, with the transfer payment, in one tx', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    const before = await outboxCount(desk);
    expect(await recordAcceptedRequests(desk.ctx)).toBe(1);
    const sold = (await subs(desk)).filter((x) => x.source === 'app');
    expect(sold).toHaveLength(1);
    expect(sold[0]).toMatchObject({ customer_id: s.customerId, package_id: s.packageId, source: 'app', source_id: r, start_date: '2026-12-29', list_price: 50_000, discount: 0, agreed_price: 50_000, discount_approved_by: null });
    const pay = (await payments(desk)).filter((p) => p.source === 'app');
    expect(pay).toHaveLength(1);
    expect(pay[0]).toMatchObject({ amount: 50_000, method: 'transfer', kind: 'payment', cash_session_id: null, business_date: TODAY, subscription_id: sold[0]?.id });
    expect(await outboxCount(desk)).toBe(before + 2);
    const txs = await desk.store.read<{ n: number }>('SELECT count(DISTINCT tx_id) AS n FROM (SELECT tx_id FROM outbox ORDER BY seq DESC LIMIT 2)');
    expect(txs[0]?.n).toBe(1);
    expect(await mark(desk, r)).toMatchObject({ outcome: 'applied' });
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('the actor is the owner row, and a wallet request is a wallet payment', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, method: 'wallet' });
    await recordAcceptedRequests(desk.ctx);
    const pay = (await payments(desk)).find((p) => p.source === 'app');
    expect(pay).toMatchObject({ method: 'wallet', staff_id: OWNER_ID });
  });

  it('the payment carries the open shift, so it shows on the shift', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    await recordAcceptedRequests(desk.ctx);
    expect((await payments(desk)).find((p) => p.source === 'app')?.cash_session_id).toBe(sessionId);
  });

  it('a higher list price today becomes a discount the owner approved', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    await savePackage(desk.ctx, desk.owner, { id: s.packageId, name: 'Monthly', days: 30, list_price: 60_000 });
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, price: 50_000 });
    await recordAcceptedRequests(desk.ctx);
    const sold = (await subs(desk)).find((x) => x.source === 'app');
    expect(sold).toMatchObject({ list_price: 60_000, discount: 10_000, agreed_price: 50_000, discount_approved_by: OWNER_ID });
    expect((await payments(desk)).find((p) => p.source === 'app')?.amount).toBe(50_000);
    expect((await mark(desk, r))?.outcome).toBe('applied');
    await expectValidChain(desk);
  });

  it.each([
    ['a lower list price', { list_price: 40_000 }, 'price_changed'],
    ['a package no longer for sale', { active: false }, 'package_unavailable'],
  ] as const)('fails with %s and tells the server once', async (_name, change, code) => {
    const desk = await makeDesk();
    const s = await member(desk);
    await savePackage(desk.ctx, desk.owner, { id: s.packageId, name: 'Monthly', days: 30, list_price: 50_000, ...change });
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    const { calls, api } = failApi();
    expect(await recordAcceptedRequests(desk.ctx, { api })).toBe(0);
    expect(calls).toEqual([{ request_id: r, code }]);
    expect(await mark(desk, r)).toMatchObject({ outcome: 'failed', apply_fail: code });
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(0);
    await recordAcceptedRequests(desk.ctx, { api });
    // the server still says accepted: it is told again (idempotent there), but nothing else is written
    expect(calls.every((c) => c.code === code)).toBe(true);
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(0);
  });

  it('a package that does not exist fails', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: id(0xdead) });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls).toEqual([{ request_id: r, code: 'package_unavailable' }]);
  });

  it('fails with renewed_meanwhile when a subscription was sold after the request', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, created_at: NOW - 3 * DAY });
    await sellSubscription(desk.ctx, desk.owner, { customerId: s.customerId, packageId: s.packageId, startDate: TODAY, discount: 0 });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls).toEqual([{ request_id: r, code: 'renewed_meanwhile' }]);
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(0);
  });

  it('fails with customer_gone for an archived or unknown member', async () => {
    const desk = await makeDesk();
    const a = await addCustomer(desk, 'Old');
    const pkg = await addPackage(desk);
    await archiveCustomer(desk.ctx, desk.owner, a.id);
    const r1 = await pullRequest(desk, 1, { customer_id: a.id, package_id: pkg });
    const r2 = await pullRequest(desk, 2, { customer_id: id(0xbad), package_id: pkg });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls.map((c) => [c.request_id, c.code]).sort()).toEqual([[r1, 'customer_gone'], [r2, 'customer_gone']].sort());
  });

  it('guard: a sale of this request that is already here is not written twice', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    await recordAcceptedRequests(desk.ctx);
    // the local mark is lost (for example a restore of the file), the server still says accepted
    await desk.db.tx([{ sql: 'UPDATE member_requests SET handled_at = NULL, outcome = NULL WHERE id = ?', params: [r] }]);
    const before = await outboxCount(desk);
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    expect(await outboxCount(desk)).toBe(before);
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(1);
    expect((await mark(desk, r))?.outcome).toBe('already');
  });

  it('only accepted requests are applied, and each once', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    for (const [n, status] of [[1, 'pending'], [2, 'checking'], [3, 'declined'], [4, 'done']] as const) {
      await pullRequest(desk, n, { customer_id: s.customerId, package_id: s.packageId, status, closed_at: status === 'declined' || status === 'done' ? NOW : null });
    }
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    await pullRequest(desk, 5, { customer_id: s.customerId, package_id: s.packageId });
    expect(await recordAcceptedRequests(desk.ctx)).toBe(1);
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(1);
  });

  it('a read-only desk writes nothing and leaves the request open for later', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    await setReadOnly(desk);
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    expect((await mark(desk, r))?.handled_at).toBeNull();
    expect((await subs(desk)).filter((x) => x.source === 'app')).toHaveLength(0);
  });

  it('never throws, even when telling the server fails in odd ways', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    await savePackage(desk.ctx, desk.owner, { id: s.packageId, name: 'Monthly', days: 30, list_price: 40_000 });
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    const api = { requestFailed: () => { throw new Error('boom'); } };
    await expect(recordAcceptedRequests(desk.ctx, { api })).resolves.toBe(0);
    expect((await mark(desk, r))?.outcome).toBe('failed');
  });
});

describe('recordAcceptedRequests: the failure report is retried until the server has it', () => {
  it('retries after each pull while the server still says accepted, and stops once it says failed', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    await savePackage(desk.ctx, desk.owner, { id: s.packageId, name: 'Monthly', days: 30, list_price: 40_000 });
    const r = await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId });
    const requestFailed = vi.fn().mockRejectedValueOnce(new DeskApiError(0, 'network')).mockResolvedValue({ ok: true });
    await recordAcceptedRequests(desk.ctx, { api: { requestFailed } });
    expect(requestFailed).toHaveBeenCalledTimes(1); // the network was down
    await recordAcceptedRequests(desk.ctx, { api: { requestFailed } });
    expect(requestFailed).toHaveBeenCalledTimes(2); // the retry after the next pull got through
    await pullRequest(desk, 1, { customer_id: s.customerId, package_id: s.packageId, status: 'failed', fail_code: 'price_changed' });
    await recordAcceptedRequests(desk.ctx, { api: { requestFailed } });
    expect(requestFailed).toHaveBeenCalledTimes(2);
    expect((await mark(desk, r))?.outcome).toBe('failed');
  });
});

describe('recordAcceptedRequests: a freeze', () => {
  it('freezes from today with the request id on the event', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { kind: 'freeze', customer_id: s.customerId, subscription_id: s.subscriptionId, package_name: null, price: null, method: null, payer: null, reference: null, reason: 'travelling' });
    expect(await recordAcceptedRequests(desk.ctx)).toBe(1);
    const e = await events(desk);
    expect(e).toHaveLength(1);
    expect(e[0]).toMatchObject({ subscription_id: s.subscriptionId, kind: 'frozen', on_date: TODAY, request_id: r, reason: 'travelling', staff_id: OWNER_ID });
    expect((await mark(desk, r))?.outcome).toBe('applied');
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('guard: a freeze that names the request is not written twice', async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const r = await pullRequest(desk, 1, { kind: 'freeze', customer_id: s.customerId, subscription_id: s.subscriptionId, package_name: null, price: null, method: null, payer: null, reference: null });
    await recordAcceptedRequests(desk.ctx);
    await desk.db.tx([{ sql: 'UPDATE member_requests SET handled_at = NULL, outcome = NULL WHERE id = ?', params: [r] }]);
    expect(await recordAcceptedRequests(desk.ctx)).toBe(0);
    expect(await events(desk)).toHaveLength(1);
  });

  it.each([
    ['a subscription that is voided', async (d: Desk, sub: string) => voidSubscription(d.ctx, d.owner, sub, 'x'), 'not_active'],
    ['a subscription that is already frozen', async (d: Desk, sub: string) => freeze(d.ctx, d.owner, sub), 'not_active'],
  ] as const)('fails for %s', async (_name, prepare, code) => {
    const desk = await makeDesk();
    const s = await member(desk);
    await prepare(desk, s.subscriptionId);
    const r = await pullRequest(desk, 1, { kind: 'freeze', customer_id: s.customerId, subscription_id: s.subscriptionId, package_name: null, price: null, method: null, payer: null, reference: null });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls).toEqual([{ request_id: r, code }]);
  });

  it('fails with freeze_limit when the freeze days are used up, with no owner override', async () => {
    const desk = await makeDesk();
    const s = await member(desk, { max_freeze_days: 1 });
    // one day frozen and unfrozen already
    desk.clock.now = NOW - 4 * DAY;
    await freeze(desk.ctx, desk.owner, s.subscriptionId);
    desk.clock.now = NOW - 3 * DAY;
    await desk.store.write([{ table: 'subscription_events', action: 'insert', row: { id: id(0x9001), staff_id: OWNER_ID, subscription_id: s.subscriptionId, kind: 'unfrozen', on_date: '2026-12-06', days: null, reason: null } }]);
    desk.clock.now = NOW;
    const r = await pullRequest(desk, 1, { kind: 'freeze', customer_id: s.customerId, subscription_id: s.subscriptionId, package_name: null, price: null, method: null, payer: null, reference: null });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls).toEqual([{ request_id: r, code: 'freeze_limit' }]);
    expect(await events(desk)).toHaveLength(1);
  });

  it("fails when the subscription is another member's", async () => {
    const desk = await makeDesk();
    const s = await member(desk);
    const other = await addCustomer(desk, 'Other');
    const r = await pullRequest(desk, 1, { kind: 'freeze', customer_id: other.id, subscription_id: s.subscriptionId, package_name: null, price: null, method: null, payer: null, reference: null });
    const { calls, api } = failApi();
    await recordAcceptedRequests(desk.ctx, { api });
    expect(calls).toEqual([{ request_id: r, code: 'not_active' }]);
  });
});

describe('local purge (R13)', () => {
  it('deletes copies closed more than a year ago and keeps the rest', async () => {
    const desk = await makeDesk();
    const old = await pullRequest(desk, 1, { status: 'declined', decline_reason: 'no', closed_at: NOW - KEEP_CLOSED_MS - DAY });
    const recent = await pullRequest(desk, 2, { status: 'declined', decline_reason: 'no', closed_at: NOW - KEEP_CLOSED_MS + DAY });
    const open = await pullRequest(desk, 3, { status: 'pending' });
    await recordAcceptedRequests(desk.ctx);
    const left = (await desk.store.read<{ id: string }>('SELECT id FROM member_requests ORDER BY id')).map((r) => r.id);
    expect(left).toEqual([recent, open].sort());
    expect(left).not.toContain(old);
  });

  it('a pull carries the nulls the server wrote (payer and reference)', async () => {
    const desk = await makeDesk();
    const r = await pullRequest(desk, 1, { status: 'declined', decline_reason: 'no', closed_at: NOW });
    await pullRequest(desk, 1, { status: 'declined', decline_reason: 'no', closed_at: NOW, payer: null, reference: null });
    const row = (await desk.store.read<{ payer: string | null; reference: string | null }>('SELECT payer, reference FROM member_requests WHERE id = ?', [r]))[0];
    expect(row).toEqual({ payer: null, reference: null });
  });
});

describe('listRequests and openRequestCount', () => {
  it('lists open ones oldest first with the member and flags a reused reference', async () => {
    const desk = await makeDesk();
    const c = await addCustomer(desk, 'Sara');
    await pullRequest(desk, 1, { customer_id: c.id, status: 'pending', created_at: NOW - 2 * DAY, reference: 'SAME1' });
    await pullRequest(desk, 2, { customer_id: c.id, status: 'checking', created_at: NOW - DAY, reference: 'SAME1' });
    await pullRequest(desk, 3, { customer_id: c.id, status: 'declined', decline_reason: 'x', closed_at: NOW - DAY, created_at: NOW - 5 * DAY, reference: null });
    const open = await listRequests(desk.store, 'open', NOW);
    expect(open.map((r) => r.id)).toEqual([rid(1), rid(2)]);
    expect(open[0]).toMatchObject({ name: 'Sara', status: 'pending', referenceSeenOn: new Date(NOW - DAY).toISOString().slice(0, 10) });
    expect(open[1]?.referenceSeenOn).toBe(new Date(NOW - 2 * DAY).toISOString().slice(0, 10));
    expect((await listRequests(desk.store, 'closed', NOW)).map((r) => r.id)).toEqual([rid(3)]);
    expect(await openRequestCount(desk.store)).toBe(2);
  });
});

describe('decideRequest', () => {
  const okApi = () => {
    const calls: RequestDecideInput[] = [];
    return { calls, api: { requestDecide: (input: RequestDecideInput) => { calls.push(input); return Promise.resolve({ ok: true as const }); } } };
  };

  async function setup() {
    const desk = await makeDesk();
    const renew = await pullRequest(desk, 1, { status: 'pending' });
    const fr = await pullRequest(desk, 2, { status: 'pending', kind: 'freeze', subscription_id: id(0x77), package_name: null, price: null, method: null, payer: null, reference: null });
    return { desk, renew, freezeId: fr };
  }

  it('sends the decision with the staff row and a cleaned text', async () => {
    const { desk, renew } = await setup();
    const { calls, api } = okApi();
    await decideRequest({ store: desk.store, api }, desk.owner, renew, 'decline', '  not  received \n');
    await decideRequest({ store: desk.store, api }, desk.owner, renew, 'accept');
    expect(calls).toEqual([
      { request_id: renew, staff_id: OWNER_ID, decision: 'decline', text: 'not received' },
      { request_id: renew, staff_id: OWNER_ID, decision: 'accept', text: null },
    ]);
  });

  it('needs `requests`; accepting a renewal also needs `subscribe`; the owner PIN stands in', async () => {
    const { desk, renew, freezeId } = await setup();
    const { calls, api } = okApi();
    const deps = { store: desk.store, api };
    await expect(decideRequest(deps, actorOf(staffWith('sell')), renew, 'decline', 'x')).rejects.toMatchObject({ code: 'forbidden' });
    await expect(decideRequest(deps, actorOf(staffWith('requests')), renew, 'accept')).rejects.toMatchObject({ code: 'forbidden' });
    await decideRequest(deps, actorOf(staffWith('requests')), renew, 'decline', 'x');
    await decideRequest(deps, actorOf(staffWith('requests')), freezeId, 'accept');
    await decideRequest(deps, actorOf(staffWith('sell'), true), renew, 'accept');
    expect(calls.map((c) => c.decision)).toEqual(['decline', 'accept', 'accept']);
  });

  it('refuses a missing text, a text over 200 characters and an unknown request without calling the server', async () => {
    const { desk, renew } = await setup();
    const { calls, api } = okApi();
    const deps = { store: desk.store, api };
    await expect(decideRequest(deps, desk.owner, renew, 'decline', '   ')).rejects.toMatchObject({ code: 'required' });
    await expect(decideRequest(deps, desk.owner, renew, 'checking', 'x'.repeat(201))).rejects.toMatchObject({ code: 'too_long' });
    await expect(decideRequest(deps, desk.owner, renew, 'decline', 42)).rejects.toBeInstanceOf(DeskError);
    await expect(decideRequest(deps, desk.owner, id(0x9999), 'accept')).rejects.toMatchObject({ code: 'not_found' });
    expect(calls).toEqual([]);
  });

  it.each([
    [new DeskApiError(0, 'network'), 'offline'],
    [new DeskApiError(503, 'x'), 'offline'],
    [new DeskApiError(409, 'already_decided'), 'already_decided'],
    [new DeskApiError(409, 'not_open'), 'not_open'],
    [new DeskApiError(404, 'not_found'), 'not_found'],
    [new DeskApiError(400, 'bad_request'), 'bad_text'],
    [new DeskApiError(403, 'not_active'), 'not_active'],
    [new DeskApiError(401, 'desk_key_invalid'), 'failed'],
    [new Error('anything'), 'failed'],
  ])('maps %s to %s without echoing text', async (failure, reason) => {
    const { desk, renew } = await setup();
    const error = await decideRequest({ store: desk.store, api: { requestDecide: () => Promise.reject(failure) } }, desk.owner, renew, 'decline', 'secret words').catch((e: unknown) => e);
    expect(error).toBeInstanceOf(RequestDecideError);
    expect((error as RequestDecideError).reason).toBe(reason);
    expect((error as Error).message).not.toContain('secret');
  });
});
