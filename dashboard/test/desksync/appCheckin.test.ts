import { describe, expect, it } from 'vitest';
import { DeskApiError } from '../../src/desksync/api';
import { recordPendingRequests } from '../../src/desksync/appCheckin';
import { todayCheckIns } from '../../src/desksync/checkin';
import { archiveCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { activeLink, LinkCodeError, requestLinkCode } from '../../src/desksync/links';
import { addCustomer, customerWithSub, expectValidChain, makeDesk, NOW, outboxCount, setReadOnly, TODAY, type Desk } from './deskHelpers';
import { id } from './fixtures';

const reqId = (n: number) => id(0xc000 + n);

async function pullRequest(desk: Desk, n: number, customerId: string, over: Record<string, unknown> = {}): Promise<string> {
  const rid = reqId(n);
  await desk.store.applyPulled([{ table: 'checkin_requests', row: { id: rid, customer_id: customerId, at: NOW - 60_000, business_date: TODAY, hint: 'active', status: 'pending', recorded_at: null, server_seq: n, gym_id: 'x', membership_id: 'y', ...over } }]);
  return rid;
}

const checkIns = (desk: Desk) => desk.store.read<Record<string, unknown>>('SELECT * FROM check_ins ORDER BY at, id');
const handled = async (desk: Desk, rid: string) => (await desk.store.read<{ outcome: string | null; handled_at: number | null }>('SELECT outcome, handled_at FROM checkin_requests WHERE id = ?', [rid]))[0];

describe('pulled link and request rows', () => {
  it('are stored with only their own columns and never touch the outbox', async () => {
    const desk = await makeDesk();
    const c = await addCustomer(desk);
    const before = await outboxCount(desk);
    await desk.store.applyPulled([
      { table: 'desk_customer_links', row: { id: id(0xd1), customer_id: c.id, linked_at: NOW - 1000, unlinked_at: null, server_seq: 4, gym_id: 'g', membership_id: 'm', evil: 1 } },
    ]);
    await pullRequest(desk, 1, c.id);
    expect(await outboxCount(desk)).toBe(before);
    expect(await activeLink(desk.store, c.id)).toEqual({ linkedAt: NOW - 1000 });
    const again = await desk.store.applyPulled([{ table: 'desk_customer_links', row: { id: id(0xd1), customer_id: c.id, linked_at: NOW - 1000, unlinked_at: NOW, server_seq: 5 } }]);
    expect(again).toBe(1);
    expect(await activeLink(desk.store, c.id)).toBeNull();
  });

  it('a pull again does not undo what the desk did with a request', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const rid = await pullRequest(desk, 1, s.customerId);
    await recordPendingRequests(desk.ctx);
    await pullRequest(desk, 1, s.customerId, { status: 'recorded', recorded_at: NOW });
    expect((await handled(desk, rid))?.outcome).toBe('recorded');
    expect(await checkIns(desk)).toHaveLength(1);
  });
});

describe('recordPendingRequests', () => {
  it('records an active member with the request time and day, as the owner row, once', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 12 });
    const rid = await pullRequest(desk, 1, s.customerId, { at: NOW - 3_600_000 });
    expect(await recordPendingRequests(desk.ctx)).toBe(1);
    const rows = await checkIns(desk);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ customer_id: s.customerId, result: 'ok', source: 'app', request_id: rid, at: NOW - 3_600_000, business_date: TODAY });
    expect((await handled(desk, rid))?.outcome).toBe('recorded');
    expect(await recordPendingRequests(desk.ctx)).toBe(0);
    expect(await checkIns(desk)).toHaveLength(1);
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('flags a refused result the app said was fine, and shows the mark in the day list', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { days: 5 }, '2026-11-25');
    await pullRequest(desk, 1, s.customerId, { hint: 'active' });
    await recordPendingRequests(desk.ctx);
    const { rows } = await todayCheckIns(desk.ctx);
    expect(rows[0]).toMatchObject({ source: 'app', hint: 'active', hintDiffers: true });
    expect(rows[0]?.result).not.toBe('ok');
  });

  it('no flag when the app and the desk agree', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await pullRequest(desk, 1, s.customerId);
    await recordPendingRequests(desk.ctx);
    const { rows } = await todayCheckIns(desk.ctx);
    expect(rows[0]).toMatchObject({ source: 'app', hintDiffers: false });
  });

  it('a member already in that day is marked "already" and gets no second row', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const first = await pullRequest(desk, 1, s.customerId, { at: NOW - 7_200_000 });
    const second = await pullRequest(desk, 2, s.customerId, { at: NOW - 3_600_000 });
    await recordPendingRequests(desk.ctx);
    expect(await checkIns(desk)).toHaveLength(1);
    expect((await handled(desk, first))?.outcome).toBe('recorded');
    expect((await handled(desk, second))?.outcome).toBe('already');
  });

  it('a request of an offline backlog keeps its original day', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, {}, '2026-12-01');
    const old = Date.UTC(2026, 11, 7, 9, 0, 0);
    await pullRequest(desk, 1, s.customerId, { at: old, business_date: '2026-12-07' });
    await recordPendingRequests(desk.ctx);
    expect((await checkIns(desk))[0]).toMatchObject({ at: old, business_date: '2026-12-07', cash_session_id: null });
  });

  it('a customer this desk does not have yet stays pending; an archived one is skipped', async () => {
    const desk = await makeDesk();
    const unknown = await pullRequest(desk, 1, id(0xeee));
    const a = await addCustomer(desk, 'Old');
    await archiveCustomer(desk.ctx, desk.owner, a.id);
    const archived = await pullRequest(desk, 2, a.id);
    expect(await recordPendingRequests(desk.ctx)).toBe(0);
    expect((await handled(desk, unknown))?.handled_at).toBeNull();
    expect((await handled(desk, archived))?.outcome).toBe('skipped');
    expect(await checkIns(desk)).toHaveLength(0);
  });

  it('a read-only desk records nothing and does not throw', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const rid = await pullRequest(desk, 1, s.customerId);
    await setReadOnly(desk);
    expect(await recordPendingRequests(desk.ctx)).toBe(0);
    expect((await handled(desk, rid))?.handled_at).toBeNull();
  });

  it('hostile hints and ids are only data', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await pullRequest(desk, 1, s.customerId, { hint: "x' OR 1=1 --" });
    await recordPendingRequests(desk.ctx);
    const { rows } = await todayCheckIns(desk.ctx);
    expect(rows).toHaveLength(1);
    expect(rows[0]?.hintDiffers).toBe(true);
  });
});

describe('requestLinkCode', () => {
  const okApi = (calls: string[]) => ({
    linkCode: (customerId: string) => {
      calls.push(customerId);
      return Promise.resolve({ code: 'K7QMR2', expires_at: '2026-12-10T10:00:00.000Z' });
    },
  });

  it('asks the server and returns the code with its end time', async () => {
    const desk = await makeDesk();
    const c = await addCustomer(desk);
    await desk.db.tx([{ sql: "UPDATE outbox SET status = 'sent'", params: [] }]).catch(() => undefined);
    const calls: string[] = [];
    const out = await requestLinkCode({ store: desk.store, api: okApi(calls) }, desk.owner, c.id);
    expect(out).toEqual({ code: 'K7QMR2', expiresAt: Date.parse('2026-12-10T10:00:00.000Z') });
    expect(calls).toEqual([c.id]);
  });

  it('says "not synced" while the customer is still only in the outbox', async () => {
    const desk = await makeDesk();
    const c = await addCustomer(desk);
    const calls: string[] = [];
    await expect(requestLinkCode({ store: desk.store, api: okApi(calls) }, desk.owner, c.id)).rejects.toMatchObject({ reason: 'not_synced' });
    expect(calls).toEqual([]);
  });

  it.each([
    [0, 'offline'],
    [503, 'offline'],
    [404, 'not_synced'],
    [429, 'throttled'],
    [403, 'not_active'],
    [400, 'failed'],
  ])('status %i is %s', async (status, reason) => {
    const desk = await makeDesk();
    const c = await addCustomer(desk);
    await desk.db.tx([{ sql: "UPDATE outbox SET status = 'sent'", params: [] }]).catch(() => undefined);
    const api = { linkCode: () => Promise.reject(new DeskApiError(status, 'x')) };
    const error = await requestLinkCode({ store: desk.store, api }, desk.owner, c.id).catch((e: unknown) => e);
    if (error instanceof LinkCodeError && error.reason === 'not_synced' && reason !== 'not_synced') throw new Error('outbox still blocks');
    expect(error).toBeInstanceOf(LinkCodeError);
    expect((error as LinkCodeError).reason).toBe(reason);
    expect((error as Error).message).not.toMatch(/K7QM/);
  });

  it('refuses an archived, unknown or already linked customer without calling the server', async () => {
    const desk = await makeDesk();
    const a = await addCustomer(desk);
    await archiveCustomer(desk.ctx, desk.owner, a.id);
    const calls: string[] = [];
    const deps = { store: desk.store, api: okApi(calls) };
    await expect(requestLinkCode(deps, desk.owner, a.id)).rejects.toBeInstanceOf(DeskError);
    await expect(requestLinkCode(deps, desk.owner, "x'; --")).rejects.toBeInstanceOf(DeskError);
    const b = await addCustomer(desk, 'Linked');
    await desk.store.applyPulled([{ table: 'desk_customer_links', row: { id: id(0xd2), customer_id: b.id, linked_at: NOW, unlinked_at: null, server_seq: 1 } }]);
    await expect(requestLinkCode(deps, desk.owner, b.id)).rejects.toMatchObject({ code: 'duplicate' });
    expect(calls).toEqual([]);
  });
});
