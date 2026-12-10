import { describe, expect, it } from 'vitest';
import { checkInByBarcode, checkInCustomer, customerCheckIns, overrideCheckIn, todayCheckIns, voidCheckIn } from '../../src/desksync/checkin';
import { anonymizeCustomer, archiveCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { saveSettings } from '../../src/desksync/settings';
import { freeze, sellSubscription, voidSubscription } from '../../src/desksync/subscriptions';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, addCustomer, addPackage, customerWithSub, expectValidChain, makeDesk, NOW, outboxCount, setReadOnly, staffWith, TODAY, type Desk } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

const DAY = 86_400_000;
const rowsOf = async (desk: Desk) => desk.store.read<Record<string, unknown>>('SELECT * FROM check_ins ORDER BY at, id');

describe('checkInByBarcode', () => {
  it('lets in an active subscriber and writes an ok row', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 12 });
    const out = await checkInByBarcode(desk.ctx, actorOf(staffWith()), ` ${s.barcode.toLowerCase()} `);
    expect(out).toMatchObject({ kind: 'ok', view: { status: 'active', sessionsLeft: 11 }, debt: 50_000 });
    expect((await rowsOf(desk))[0]).toMatchObject({ customer_id: s.customerId, subscription_id: s.subscriptionId, result: 'ok', override_reason: null, cash_session_id: null, business_date: TODAY, at: NOW });
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('an unknown barcode writes nothing', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    expect(await checkInByBarcode(desk.ctx, desk.owner, 'A12345678')).toEqual({ kind: 'unknown', barcode: 'A12345678' });
    expect(await checkInByBarcode(desk.ctx, desk.owner, "'; DROP TABLE check_ins; --")).toMatchObject({ kind: 'unknown' });
    expect(await checkInByBarcode(desk.ctx, desk.owner, 'x'.repeat(10_000))).toMatchObject({ kind: 'unknown' });
    expect(await outboxCount(desk)).toBe(before);
  });

  it('archived and anonymized customers are unknown', async () => {
    const desk = await makeDesk();
    const a = await customerWithSub(desk);
    const b = await customerWithSub(desk);
    await archiveCustomer(desk.ctx, desk.owner, a.customerId);
    await anonymizeCustomer(desk.ctx, desk.owner, b.customerId);
    const before = await outboxCount(desk);
    expect((await checkInByBarcode(desk.ctx, desk.owner, a.barcode)).kind).toBe('unknown');
    expect((await checkInByBarcode(desk.ctx, desk.owner, b.barcode)).kind).toBe('unknown');
    expect(await codeOf(checkInCustomer(desk.ctx, desk.owner, a.customerId))).toBe('not_found');
    expect(await outboxCount(desk)).toBe(before);
  });

  it('a second scan the same day is "already" and writes nothing', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await checkInByBarcode(desk.ctx, desk.owner, s.barcode);
    desk.clock.now = NOW + 3600_000;
    const before = await outboxCount(desk);
    const again = await checkInByBarcode(desk.ctx, desk.owner, s.barcode);
    expect(again).toMatchObject({ kind: 'already', at: NOW });
    expect(await outboxCount(desk)).toBe(before);
    expect(await rowsOf(desk)).toHaveLength(1);
  });

  it('two scans at the same moment let the customer in once', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 12 });
    const [first, second] = await Promise.all([checkInByBarcode(desk.ctx, desk.owner, s.barcode), checkInByBarcode(desk.ctx, desk.owner, s.barcode)]);
    expect([first.kind, second.kind].sort()).toEqual(['already', 'ok']);
    expect(await rowsOf(desk)).toHaveLength(1);
  });

  it('can check in again the next day', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await checkInByBarcode(desk.ctx, desk.owner, s.barcode);
    desk.clock.now = NOW + DAY;
    expect((await checkInByBarcode(desk.ctx, desk.owner, s.barcode)).kind).toBe('ok');
  });

  it('picks the active subscription that ends first', async () => {
    const desk = await makeDesk();
    const long = await addPackage(desk, { name: 'Long', days: 90 });
    const short = await addPackage(desk, { name: 'Short', days: 10 });
    const c = await addCustomer(desk);
    await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: long, startDate: TODAY, discount: 0 });
    const second = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: short, startDate: TODAY, discount: 0 });
    const out = await checkInByBarcode(desk.ctx, desk.owner, c.barcode);
    expect(out).toMatchObject({ kind: 'ok', view: { id: second.subscriptionId, daysLeft: 9 } });
  });

  it('an inactive staff member cannot check in', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(checkInByBarcode(desk.ctx, actorOf({ ...staffWith(), active: false }), s.barcode))).toBe('forbidden');
  });
});

describe('refused results', () => {
  async function refusedFor(desk: Desk, customerId: string) {
    const out = await checkInCustomer(desk.ctx, desk.owner, customerId);
    if (out.kind !== 'refused') throw new Error(`expected refused, got ${out.kind}`);
    return out;
  }

  it('none: no subscription at all', async () => {
    const desk = await makeDesk();
    const c = await addCustomer(desk);
    const out = await refusedFor(desk, c.id);
    expect(out).toMatchObject({ result: 'none', view: null, subscriptionId: null, debt: 0 });
    expect((await rowsOf(desk))[0]).toMatchObject({ result: 'none', subscription_id: null });
  });

  it('expired', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, {}, '2026-11-08');
    const out = await refusedFor(desk, s.customerId);
    expect(out).toMatchObject({ result: 'expired', subscriptionId: s.subscriptionId, view: { status: 'expired' }, debt: 50_000 });
  });

  it('frozen', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await freeze(desk.ctx, desk.owner, s.subscriptionId);
    expect(await refusedFor(desk, s.customerId)).toMatchObject({ result: 'frozen', view: { status: 'frozen' } });
  });

  it('no_sessions', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 1 });
    expect((await checkInCustomer(desk.ctx, desk.owner, s.customerId)).kind).toBe('ok');
    desk.clock.now = NOW + DAY;
    expect(await refusedFor(desk, s.customerId)).toMatchObject({ result: 'no_sessions', view: { sessionsLeft: 0 } });
  });

  it('not_started', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, {}, '2026-12-20');
    expect(await refusedFor(desk, s.customerId)).toMatchObject({ result: 'not_started', view: { status: 'not_started' } });
  });

  it('a voided subscription does not count: the customer has none', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await voidSubscription(desk.ctx, desk.owner, s.subscriptionId, 'x');
    expect(await refusedFor(desk, s.customerId)).toMatchObject({ result: 'none', subscriptionId: null });
  });

  it('the refusal follows the most recent subscription', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: '2026-11-08', discount: 0 }); // expired
    const later = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: '2026-12-25', discount: 0 }); // not started
    expect(await refusedFor(desk, c.id)).toMatchObject({ result: 'not_started', subscriptionId: later.subscriptionId });
  });
});

describe('overrideCheckIn', () => {
  it('needs check_in_override or the owner PIN, and a reason', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, {}, '2026-11-08');
    await checkInCustomer(desk.ctx, desk.owner, s.customerId); // refused
    expect(await codeOf(overrideCheckIn(desk.ctx, actorOf(staffWith('void')), s.customerId, s.subscriptionId, 'boss said'))).toBe('forbidden');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, s.customerId, s.subscriptionId, '  '))).toBe('required:reason');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, s.customerId, s.subscriptionId, 'x'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, s.customerId, s.subscriptionId, 5))).toBe('invalid:reason');
    const out = await overrideCheckIn(desk.ctx, actorOf(staffWith('check_in_override')), s.customerId, s.subscriptionId, ' pays tomorrow ');
    expect(out.kind).toBe('override');
    expect((await rowsOf(desk)).at(-1)).toMatchObject({ result: 'override', override_reason: 'pays tomorrow', subscription_id: s.subscriptionId });
    await expectValidChain(desk);
  });

  it('works with the owner PIN, with no subscription, and uses a session', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 2 }, '2026-11-08'); // expired but 2 sessions
    await overrideCheckIn(desk.ctx, actorOf(staffWith(), true), s.customerId, s.subscriptionId, 'pin');
    const data = await desk.store.read<{ n: number }>("SELECT count(*) AS n FROM check_ins WHERE result = 'override' AND subscription_id = ?", [s.subscriptionId]);
    expect(data[0]?.n).toBe(1);
    const c = await addCustomer(desk, 'Walk In');
    expect((await overrideCheckIn(desk.ctx, desk.owner, c.id, null, 'guest')).kind).toBe('override');
  });

  it('refuses a subscription that is not theirs, voided, or missing', async () => {
    const desk = await makeDesk();
    const a = await customerWithSub(desk);
    const b = await customerWithSub(desk);
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, a.customerId, b.subscriptionId, 'x'))).toBe('not_found');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, a.customerId, 'ghost', 'x'))).toBe('not_found');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, 'ghost', null, 'x'))).toBe('not_found');
    await voidSubscription(desk.ctx, desk.owner, a.subscriptionId, 'x');
    expect(await codeOf(overrideCheckIn(desk.ctx, desk.owner, a.customerId, a.subscriptionId, 'x'))).toBe('not_found');
  });

  it('someone already in today is not let in twice', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    const before = await outboxCount(desk);
    expect((await overrideCheckIn(desk.ctx, desk.owner, s.customerId, s.subscriptionId, 'again')).kind).toBe('already');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('voidCheckIn', () => {
  it('frees the "already" block and gives the session back', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { sessions: 1 });
    const first = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    if (first.kind !== 'ok') throw new Error('expected ok');
    expect(first.view.sessionsLeft).toBe(0);
    expect((await checkInCustomer(desk.ctx, desk.owner, s.customerId)).kind).toBe('already');
    expect(await codeOf(voidCheckIn(desk.ctx, actorOf(staffWith('cash')), first.checkInId, 'scanned by mistake'))).toBe('forbidden');
    await voidCheckIn(desk.ctx, actorOf(staffWith('void')), first.checkInId, ' scanned by mistake ');
    const again = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    expect(again).toMatchObject({ kind: 'ok', view: { sessionsLeft: 0 } });
    expect(await rowsOf(desk)).toHaveLength(2);
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('checks the reason, the row and double voids', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const first = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    if (first.kind !== 'ok') throw new Error('expected ok');
    expect(await codeOf(voidCheckIn(desk.ctx, desk.owner, first.checkInId, ''))).toBe('required:reason');
    expect(await codeOf(voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'r'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(voidCheckIn(desk.ctx, desk.owner, 'ghost', 'x'))).toBe('not_found');
    await voidCheckIn(desk.ctx, actorOf(staffWith(), true), first.checkInId, 'pin');
    expect(await codeOf(voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'again'))).toBe('already_voided');
  });
});

describe('business date and today list', () => {
  it('the business date follows settings.time_zone', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    desk.clock.now = Date.UTC(2026, 11, 9, 23, 30);
    await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    expect((await rowsOf(desk))[0]?.business_date).toBe('2026-12-10');
    desk.clock.now = Date.UTC(2026, 11, 10, 0, 30);
    expect((await checkInCustomer(desk.ctx, desk.owner, s.customerId)).kind).toBe('already'); // still 10 Dec in Cairo
    desk.clock.now = Date.UTC(2026, 11, 9, 23, 30);
    await saveSettings(desk.ctx, desk.owner, { time_zone: 'UTC' });
    expect((await checkInCustomer(desk.ctx, desk.owner, s.customerId)).kind).toBe('ok'); // 9 Dec in UTC
    expect((await rowsOf(desk)).map((r) => r.business_date)).toEqual(['2026-12-10', '2026-12-09']);
  });

  it('lists today newest first with counts', async () => {
    const desk = await makeDesk();
    const a = await customerWithSub(desk);
    const none = await addCustomer(desk, 'No Sub');
    const old = await customerWithSub(desk, {}, '2026-11-08');
    await checkInCustomer(desk.ctx, desk.owner, a.customerId);
    desk.clock.now = NOW + 60_000;
    await checkInCustomer(desk.ctx, desk.owner, none.id);
    desk.clock.now = NOW + 120_000;
    await overrideCheckIn(desk.ctx, desk.owner, old.customerId, old.subscriptionId, 'ok');
    desk.clock.now = NOW + 180_000;
    const gone = await checkInByBarcode(desk.ctx, desk.owner, a.barcode);
    expect(gone.kind).toBe('already');
    const list = await todayCheckIns(desk.ctx);
    expect(list.rows.map((r) => r.result)).toEqual(['override', 'none', 'ok']);
    expect(list.rows[2]).toMatchObject({ name: 'Ahmed Ali', barcode: a.barcode, voided: false, anonymized: false });
    expect(list.counts).toEqual({ all: 2, override: 1, refused: 1 });
    desk.clock.now = NOW + DAY;
    expect((await todayCheckIns(desk.ctx)).rows).toEqual([]);
  });

  it('a voided check-in is flagged and not counted', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const first = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    if (first.kind !== 'ok') throw new Error('expected ok');
    await voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'x');
    const list = await todayCheckIns(desk.ctx);
    expect(list.rows[0]?.voided).toBe(true);
    expect(list.counts).toEqual({ all: 0, override: 0, refused: 0 });
  });
});

describe('read-only desk', () => {
  it('refuses every check-in write and writes nothing', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const first = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    if (first.kind !== 'ok') throw new Error('expected ok');
    const other = await customerWithSub(desk);
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    for (const run of [
      () => checkInByBarcode(desk.ctx, desk.owner, other.barcode),
      () => checkInCustomer(desk.ctx, desk.owner, other.customerId),
      () => overrideCheckIn(desk.ctx, desk.owner, other.customerId, other.subscriptionId, 'x'),
      () => voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'x'),
    ]) expect(await codeOf(run())).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('customerCheckIns', () => {
  it('lists one customer newest first with voided ones flagged', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const other = await customerWithSub(desk);
    const first = await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    desk.clock.now = NOW + DAY;
    await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    await checkInCustomer(desk.ctx, desk.owner, other.customerId);
    if (first.kind !== 'ok') throw new Error('expected ok');
    await voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'mistake');
    const rows = await customerCheckIns(desk.store, s.customerId);
    expect(rows.map((r) => [r.at, r.result, r.voided])).toEqual([
      [NOW + DAY, 'ok', false],
      [NOW, 'ok', true],
    ]);
    expect(await customerCheckIns(desk.store, s.customerId, 1)).toHaveLength(1);
    expect(await customerCheckIns(desk.store, 'ghost')).toEqual([]);
  });
});
