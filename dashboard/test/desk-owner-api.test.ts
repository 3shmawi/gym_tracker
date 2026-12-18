import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { ALERTS_PAGE_SIZE, DeskOwnerRepository, MAX_SEEN_IDS, activeDesk, formatCode, toAlertsPage, toDeskEntries, toHeldTx, toPairingCode, toReportToday, toWeeklySummary } from '../src/desk-owner/api';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const DESK = 'f0000000-0000-4000-8000-000000000001';
const AT = '2026-12-13T10:15:00.123456+00:00';

function fake(answer: { data?: unknown; error?: unknown } = { data: null, error: null }) {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>]) => Promise.resolve({ data: answer.data ?? null, error: answer.error ?? null }));
  return { rpc, repo: new DeskOwnerRepository({ rpc } as unknown as SupabaseClient) };
}

const deskRow = (over: Record<string, unknown> = {}) => ({
  id: DESK, device_name: 'Reception PC', status: 'active', paired_at: AT, retired_at: null, revoked_at: null, last_seen_at: AT, chain_seq: 12, held: 0, rejected: 0, blocked: 0, ...over,
});

const report = (over: Record<string, unknown> = {}) => ({
  as_of: AT,
  desk: { state: 'active', device_name: 'Reception PC', last_seen_at: AT },
  date: '2026-12-13',
  money_in: { total: 35200, subscriptions: 28000, sales: 500, collections: 6700, by_method: { cash: 11200, card: 5000, wallet: 18000, transfer: 1000 } },
  refunds: 2000,
  money_out: 5500,
  cash: { open: true, expected: 27700, opened_at: AT, staff_name: 'Mona' },
  check_ins: { today: 4, yesterday: 2, by_hour: Array.from({ length: 24 }, (_, h) => (h === 10 ? 2 : 0)) },
  new_subscriptions: { total: 2, renewals: 1, new: 1 },
  expiring_week: 2,
  debts: { total: 54499, customers: 3 },
  attention: [{ id: 8, kind: 'owner_pin_used', at: AT, staff_name: 'Mona', amount: null, reason: 'unlocked refund' }],
  ...over,
});

describe('parsing the replies', () => {
  it('parses a PC list and picks the active one', () => {
    const list = toDeskEntries([deskRow({ id: 'f0000000-0000-4000-8000-000000000002', status: 'retired' }), deskRow()]);
    expect(list).toHaveLength(2);
    expect(activeDesk(list)?.id).toBe(DESK);
    expect(list[1]).toMatchObject({ deviceName: 'Reception PC', status: 'active', held: 0, lastSeenAt: new Date(AT) });
    expect(activeDesk(toDeskEntries([deskRow({ status: 'revoked' })]))).toBeNull();
    expect(toDeskEntries([])).toEqual([]);
  });
  it('cuts a huge device name', () => {
    expect(toDeskEntries([deskRow({ device_name: 'x'.repeat(5000) })])[0]?.deviceName).toHaveLength(80);
  });
  it.each([
    ['not a list', { id: DESK }],
    ['no id', [deskRow({ id: undefined })]],
    ['an id that is not a uuid', [deskRow({ id: '../etc' })]],
    ['an unknown status', [deskRow({ status: 'admin' })]],
    ['a text count', [deskRow({ held: '3' })]],
    ['a negative count', [deskRow({ held: -1 })]],
    ['a bad date', [deskRow({ last_seen_at: 'yesterday' })]],
    ['a row that is a string', ['x']],
    ['null', null],
  ])('refuses a PC list that is %s', (_name, raw) => {
    expect(() => toDeskEntries(raw)).toThrow();
  });

  it('parses a pairing code of the server alphabet and nothing else', () => {
    expect(toPairingCode({ code: 'K7QMR2XD', expires_at: AT })).toEqual({ code: 'K7QMR2XD', expiresAt: new Date(AT) });
    expect(formatCode('K7QMR2XD')).toBe('K7QM-R2XD');
    for (const code of ['K7QMR2X', 'K7QMR2XDD', 'k7qmr2xd', 'K7QM-R2X', 'K7QMR2X0', 'K7QMR2XI', '<b>12345', '', null, 7, undefined]) {
      expect(() => toPairingCode({ code, expires_at: AT }), String(code)).toThrow();
    }
    expect(() => toPairingCode({ code: 'K7QMR2XD', expires_at: 'soon' })).toThrow();
    expect(() => toPairingCode(null)).toThrow();
    expect(() => toPairingCode('K7QMR2XD')).toThrow();
  });

  it('parses a held record and drops table names that are not plain', () => {
    const held = toHeldTx({ tx_id: 'tx-1', device_name: 'Old PC', received_at: AT, ops: 3, tables: { payments: 2, 'x"; drop': 9, customers: 1 }, payment_total: 5000 });
    expect(held).toMatchObject({ txId: 'tx-1', ops: 3, paymentTotal: 5000, tables: { payments: 2, customers: 1 } });
    expect(() => toHeldTx({ tx_id: '', device_name: 'x', ops: 1, tables: {}, payment_total: 0 })).toThrow();
    expect(() => toHeldTx({ tx_id: 'tx', device_name: 'x', ops: 1, tables: { payments: 'many' }, payment_total: 0 })).toThrow();
  });

  it('parses the report of today', () => {
    const r = toReportToday(report());
    expect(r.moneyIn.byMethod).toEqual({ cash: 11200, card: 5000, wallet: 18000, transfer: 1000 });
    expect(r.cash).toEqual({ open: true, expected: 27700, openedAt: new Date(AT), staffName: 'Mona' });
    expect(r.checkIns.byHour).toHaveLength(24);
    expect(r.debts).toEqual({ total: 54499, customers: 3 });
    expect(r.attention[0]).toMatchObject({ id: 8, kind: 'owner_pin_used', staffName: 'Mona', amount: null });
    expect(r.asOf).toEqual(new Date(AT));
  });
  it('accepts a gym with no desk and no open cash session', () => {
    const r = toReportToday(report({ as_of: null, desk: { state: 'none', device_name: null, last_seen_at: null }, cash: { open: false, expected: null, opened_at: null, staff_name: null }, attention: [] }));
    expect(r.asOf).toBeNull();
    expect(r.desk.state).toBe('none');
    expect(r.cash.expected).toBeNull();
  });
  it('keeps at most 3 attention alerts', () => {
    const one = { id: 1, kind: 'void', at: AT, staff_name: null, amount: null, reason: null };
    expect(toReportToday(report({ attention: [one, one, one, one, one] })).attention).toHaveLength(3);
  });
  it('treats free text from staff as text, capped', () => {
    const r = toReportToday(report({ attention: [{ id: 1, kind: 'override', at: AT, staff_name: '<img src=x onerror=alert(1)>'.repeat(20), amount: null, reason: 'r'.repeat(900) }] }));
    expect(r.attention[0]?.reason).toHaveLength(200);
    expect(r.attention[0]?.staffName?.length).toBeLessThanOrEqual(80);
  });
  it.each([
    ['a missing section', report({ money_in: undefined })],
    ['hours of the wrong length', report({ check_ins: { today: 1, yesterday: 0, by_hour: [1, 2, 3] } })],
    ['a money number as text', report({ refunds: '2000' })],
    ['a fractional amount', report({ money_out: 10.5 })],
    ['an amount beyond any sane bound', report({ refunds: 1e15 })],
    ['a negative total', report({ debts: { total: -1, customers: 0 } })],
    ['an unknown desk state', report({ desk: { state: 'retired', device_name: null, last_seen_at: null } })],
    ['a date that is not a date', report({ date: '13/12/2026' })],
    ['cash.open as text', report({ cash: { open: 'yes', expected: null, opened_at: null, staff_name: null } })],
    ['an array instead of an object', []],
    ['a string', 'ok'],
    ['null', null],
  ])('refuses a report with %s', (_name, raw) => {
    expect(() => toReportToday(raw)).toThrow();
  });

  it('shows Today without an attention alert it cannot read (a kind from a newer server)', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const today = toReportToday(report({ attention: [{ id: 1, kind: 'rm_rf', at: AT, staff_name: null, amount: null, reason: null }] }));
    expect(today.attention).toEqual([]);
  });

  it('parses an alerts page and keeps only plain refs', () => {
    const alert = (id: number, over: Record<string, unknown> = {}) => ({ id, kind: 'void', at: AT, staff_name: 'Mona', amount: 100, reason: 'typo', refs: { void_of: 's1', n: 3, ok: true, 'bad key!': 'x', nested: { a: 1 } }, seen: false, ...over });
    const page = toAlertsPage({ alerts: [alert(9), alert(8, { seen: true })], has_more: true, unseen: 5, held: 1 });
    expect(page.next).toBe(8);
    expect(page.unseen).toBe(5);
    expect(page.held).toBe(1);
    expect(page.alerts[0]?.refs).toEqual({ void_of: 's1', n: 3, ok: true });
    expect(page.alerts[1]?.seen).toBe(true);
    expect(toAlertsPage({ alerts: [alert(1)], has_more: false, unseen: 0, held: 0 }).next).toBeNull();
    expect(toAlertsPage({ alerts: [], has_more: true, unseen: 0, held: 0 }).next).toBeNull();
    for (const bad of [{ alerts: 'x', unseen: 0, held: 0 }, { alerts: [], unseen: -1, held: 0 }, null]) {
      expect(() => toAlertsPage(bad)).toThrow();
    }
  });

  it('leaves out an alert it cannot read instead of failing the whole page', () => {
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const alert = (id: number, over: Record<string, unknown> = {}) => ({ id, kind: 'void', at: AT, staff_name: null, amount: 100, reason: null, refs: {}, seen: false, ...over });
    const page = toAlertsPage({
      alerts: [alert(9), alert(8, { kind: 'a_kind_from_a_newer_server' }), alert(7, { seen: 'no' }), { id: 6 }, alert(5)],
      has_more: true,
      unseen: 5,
      held: 0,
    });
    expect(page.alerts.map((a) => a.id)).toEqual([9, 5]);
    expect(page.next).toBe(5);
    // When the last row is the unreadable one, the cursor is still its id, so "Show more" goes on from there.
    expect(toAlertsPage({ alerts: [alert(4), alert(3, { kind: 'new_kind' })], has_more: true, unseen: 0, held: 0 }).next).toBe(3);
  });
});

describe('DeskOwnerRepository', () => {
  it('asks gym_desk_status with the gym id and returns the parsed list', async () => {
    const { repo, rpc } = fake({ data: [deskRow()] });
    const result = await repo.status(GYM);
    expect(rpc).toHaveBeenCalledWith('gym_desk_status', { p_gym_id: GYM });
    expect(result.ok && result.value[0]?.deviceName).toBe('Reception PC');
  });
  it('turns a reply of the wrong shape into a server failure, never a throw', async () => {
    for (const [method, data] of [['status', { nope: 1 }], ['createPairing', { code: 'short', expires_at: AT }], ['reportToday', { money_in: 1 }], ['alerts', 'x']] as const) {
      const { repo } = fake({ data });
      const result = await (repo[method] as (g: string) => Promise<{ ok: boolean; failure?: { kind: string } }>)(GYM);
      expect(result.ok, method).toBe(false);
      expect(result.failure?.kind, method).toBe('server');
    }
  });
  it('maps server errors to failures', async () => {
    const cases: [unknown, string][] = [
      [{ code: '42501', message: 'forbidden' }, 'forbidden'],
      [{ code: '42501', message: 'not allowed' }, 'forbidden'],
      [{ code: 'PGRST301', message: 'jwt' }, 'session_ended'],
      [{ code: 'PGRST202', message: 'no function' }, 'server'],
      [{ code: 'XX000', message: 'boom' }, 'server'],
    ];
    for (const [error, kind] of cases) {
      const { repo } = fake({ error });
      const result = await repo.reportToday(GYM);
      expect(result.ok).toBe(false);
      if (!result.ok) expect(result.failure.kind).toBe(kind);
    }
  });
  it('a thrown network error is an offline failure', async () => {
    const rpc = vi.fn(() => Promise.reject(new TypeError('Failed to fetch')));
    const repo = new DeskOwnerRepository({ rpc } as unknown as SupabaseClient);
    const result = await repo.createPairing(GYM);
    expect(result.ok).toBe(false);
  });
  it('creates a pairing code and revokes a PC with the right arguments', async () => {
    const a = fake({ data: { code: 'K7QMR2XD', expires_at: AT } });
    const made = await a.repo.createPairing(GYM);
    expect(a.rpc).toHaveBeenCalledWith('desk_pairing_create', { p_gym_id: GYM });
    expect(made.ok && made.value.code).toBe('K7QMR2XD');
    const b = fake();
    expect((await b.repo.revoke(GYM, DESK)).ok).toBe(true);
    expect(b.rpc).toHaveBeenCalledWith('desk_revoke', { p_gym_id: GYM, p_desk_id: DESK });
  });
  it('refuses ids that are not uuids before any request', async () => {
    const { repo, rpc } = fake();
    for (const call of [repo.status('x'), repo.createPairing("'; drop table x;--"), repo.revoke(GYM, 'x'), repo.revoke('x', DESK), repo.heldTxs(''), repo.reportToday('../'), repo.alerts('x'), repo.markSeen('x', [1])]) {
      expect((await call).ok).toBe(false);
    }
    expect(rpc).not.toHaveBeenCalled();
  });
  it('lists and decides held records', async () => {
    const a = fake({ data: [{ tx_id: 'tx-1', device_name: 'Old', received_at: AT, ops: 2, tables: { payments: 2 }, payment_total: 100 }] });
    const held = await a.repo.heldTxs(GYM);
    expect(held.ok && held.value[0]?.txId).toBe('tx-1');
    const b = fake({ data: 'applied' });
    const decided = await b.repo.decideHeld('tx-1', true);
    expect(b.rpc).toHaveBeenCalledWith('desk_held_decide', { p_tx_id: 'tx-1', p_accept: true });
    expect(decided.ok && decided.value).toBe('applied');
    expect((await fake({ data: 'weird' }).repo.decideHeld('tx-1', false)).ok).toBe(false);
    expect((await fake().repo.decideHeld('x'.repeat(65), false)).ok).toBe(false);
  });
  it('pages alerts by the cursor and marks them seen', async () => {
    const a = fake({ data: { alerts: [], has_more: false, unseen: 0, held: 0 } });
    await a.repo.alerts(GYM, 40);
    expect(a.rpc).toHaveBeenCalledWith('gym_alerts_list', { p_gym_id: GYM, p_before: 40, p_limit: ALERTS_PAGE_SIZE });
    await a.repo.alerts(GYM);
    expect(a.rpc).toHaveBeenLastCalledWith('gym_alerts_list', { p_gym_id: GYM, p_before: null, p_limit: ALERTS_PAGE_SIZE });
    for (const bad of [0, -1, 1.5, Number.NaN, Number.MAX_SAFE_INTEGER + 2]) expect((await a.repo.alerts(GYM, bad)).ok, String(bad)).toBe(false);
    const b = fake({ data: 2 });
    const seen = await b.repo.markSeen(GYM, [3, 3, 4]);
    expect(b.rpc).toHaveBeenCalledWith('gym_alert_seen', { p_gym_id: GYM, p_ids: [3, 4] });
    expect(seen.ok && seen.value).toBe(2);
  });
  it('marks at most 200 alerts, and only positive whole ids', async () => {
    const { repo, rpc } = fake({ data: 0 });
    expect((await repo.markSeen(GYM, Array.from({ length: MAX_SEEN_IDS + 1 }, (_, i) => i + 1))).ok).toBe(false);
    expect((await repo.markSeen(GYM, [0])).ok).toBe(false);
    expect((await repo.markSeen(GYM, [1.5])).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
    expect((await repo.markSeen(GYM, Array.from({ length: MAX_SEEN_IDS }, (_, i) => i + 1))).ok).toBe(true);
    expect((await fake({ data: 999 }).repo.markSeen(GYM, [1])).ok).toBe(false);
  });
});

describe('Web Push RPCs', () => {
  const sub = { endpoint: 'https://fcm.googleapis.com/fcm/send/abc', p256dh: 'A'.repeat(87), auth: 'B'.repeat(22) };

  it('push_subscribe sends the gym, the subscription and the language', async () => {
    const { repo, rpc } = fake();
    expect((await repo.pushSubscribe(GYM, sub, 'ar')).ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('push_subscribe', { p_gym_id: GYM, p_endpoint: sub.endpoint, p_p256dh: sub.p256dh, p_auth: sub.auth, p_lang: 'ar' });
  });

  it('push_subscribe refuses hostile input before sending it', async () => {
    const { repo, rpc } = fake();
    const bad = [
      [GYM, { ...sub, endpoint: 'http://fcm.googleapis.com/x' }, 'en'],
      [GYM, { ...sub, endpoint: '' }, 'en'],
      [GYM, { ...sub, endpoint: 'https://fcm.googleapis.com/x y' }, 'en'],
      [GYM, { ...sub, endpoint: `https://fcm.googleapis.com/${'a'.repeat(1000)}` }, 'en'],
      [GYM, { ...sub, p256dh: 'A'.repeat(86) }, 'en'],
      [GYM, { ...sub, auth: "'; drop table x; --" }, 'en'],
      [GYM, sub, 'fr'],
      ['not-a-uuid', sub, 'en'],
    ] as const;
    for (const [gym, s, lang] of bad) {
      const result = await repo.pushSubscribe(gym, s, lang as 'en');
      expect(result.ok).toBe(false);
    }
    expect(rpc).not.toHaveBeenCalled();
  });

  it('push_subscribe reports a refusal as a typed failure', async () => {
    const { repo } = fake({ error: { code: '42501', message: 'forbidden' } });
    const result = await repo.pushSubscribe(GYM, sub, 'en');
    expect(result).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
  });

  it('push_unsubscribe sends the endpoint and checks its size', async () => {
    const { repo, rpc } = fake();
    expect((await repo.pushUnsubscribe(sub.endpoint)).ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('push_unsubscribe', { p_endpoint: sub.endpoint });
    expect((await repo.pushUnsubscribe('')).ok).toBe(false);
    expect((await repo.pushUnsubscribe('x'.repeat(1001))).ok).toBe(false);
    expect(rpc).toHaveBeenCalledTimes(1);
  });
});

describe('the weekly summary', () => {
  const raw = (over: Record<string, unknown> = {}) => ({
    v: 1, week_start: '2026-11-07', week_end: '2026-11-13', as_of: AT, money_in: 4_000_000, prev_money_in: 2_000_000, change_pct: 100, net: 3_300_000, new: 1, renewals: 2, inactive: 1, flagged: 2, ...over,
  });

  it('parses a summary, a null change and a null desk time', () => {
    expect(toWeeklySummary(raw())).toMatchObject({ weekStart: '2026-11-07', weekEnd: '2026-11-13', moneyIn: 4_000_000, prevMoneyIn: 2_000_000, changePct: 100, net: 3_300_000, newSubs: 1, renewals: 2, inactive: 1, flagged: 2 });
    expect(toWeeklySummary(raw({ change_pct: null, prev_money_in: 0 }))?.changePct).toBeNull();
    expect(toWeeklySummary(raw({ as_of: null }))?.asOf).toBeNull();
    expect(toWeeklySummary(raw({ net: -5_000 }))?.net).toBe(-5_000);
  });

  it('null means there is no recent summary', () => {
    expect(toWeeklySummary(null)).toBeNull();
    expect(toWeeklySummary(undefined)).toBeNull();
  });

  it('refuses a reply of the wrong shape', () => {
    for (const bad of [raw({ v: 2 }), raw({ week_start: 'soon' }), raw({ money_in: -1 }), raw({ money_in: '5' }), raw({ new: 1.5 }), raw({ inactive: null }), raw({ change_pct: 'x' }), 'x', []]) {
      expect(() => toWeeklySummary(bad)).toThrow();
    }
  });

  it('weekly_summary_latest sends the gym and refuses a bad id before any call', async () => {
    const { repo, rpc } = fake({ data: raw() });
    const result = await repo.weeklySummary(GYM);
    expect(result).toMatchObject({ ok: true, value: { moneyIn: 4_000_000 } });
    expect(rpc).toHaveBeenCalledWith('weekly_summary_latest', { p_gym: GYM });
    expect((await repo.weeklySummary('not-a-uuid')).ok).toBe(false);
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it('a null answer is ok(null); a refusal is a typed failure', async () => {
    expect(await fake({ data: null }).repo.weeklySummary(GYM)).toEqual({ ok: true, value: null });
    expect(await fake({ error: { code: '42501', message: 'forbidden' } }).repo.weeklySummary(GYM)).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
    expect(await fake({ data: { v: 1 } }).repo.weeklySummary(GYM)).toMatchObject({ ok: false });
  });

  describe('the switch of this phone', () => {
    const endpoint = 'https://fcm.googleapis.com/fcm/send/abc';

    function fakeTable(rows: unknown, error: unknown = null) {
      const limit = vi.fn(() => Promise.resolve({ data: rows, error }));
      const eq = vi.fn(() => ({ limit }));
      const select = vi.fn(() => ({ eq }));
      const from = vi.fn(() => ({ select }));
      const rpc = vi.fn(() => Promise.resolve({ data: null, error: null }));
      return { from, select, eq, limit, rpc, repo: new DeskOwnerRepository({ from, rpc } as unknown as SupabaseClient) };
    }

    it('reads weekly of this endpoint only', async () => {
      const t = fakeTable([{ weekly: false }]);
      expect(await t.repo.pushWeekly(endpoint)).toEqual({ ok: true, value: false });
      expect(t.from).toHaveBeenCalledWith('push_subscriptions');
      expect(t.select).toHaveBeenCalledWith('weekly');
      expect(t.eq).toHaveBeenCalledWith('endpoint', endpoint);
    });

    it('no row is null; a wrong shape or an error is a failure; a bad endpoint is not sent', async () => {
      expect(await fakeTable([]).repo.pushWeekly(endpoint)).toEqual({ ok: true, value: null });
      expect((await fakeTable([{ weekly: 'yes' }]).repo.pushWeekly(endpoint)).ok).toBe(false);
      expect((await fakeTable(null, { code: '42501', message: 'denied' }).repo.pushWeekly(endpoint)).ok).toBe(false);
      const t = fakeTable([]);
      expect((await t.repo.pushWeekly('')).ok).toBe(false);
      expect((await t.repo.pushWeekly('x'.repeat(1001))).ok).toBe(false);
      expect(t.from).not.toHaveBeenCalled();
    });

    it('push_set_weekly sends the endpoint and the switch; hostile input is refused first', async () => {
      const { repo, rpc } = fake();
      expect((await repo.pushSetWeekly(endpoint, false)).ok).toBe(true);
      expect(rpc).toHaveBeenCalledWith('push_set_weekly', { p_endpoint: endpoint, p_on: false });
      expect((await repo.pushSetWeekly('', true)).ok).toBe(false);
      expect((await repo.pushSetWeekly('x'.repeat(1001), true)).ok).toBe(false);
      expect((await repo.pushSetWeekly(endpoint, 'yes' as unknown as boolean)).ok).toBe(false);
      expect(rpc).toHaveBeenCalledTimes(1);
    });
  });
});
