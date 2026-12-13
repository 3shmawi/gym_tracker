import { describe, expect, it } from 'vitest';
import { snapshotDue } from '../../src/desksync/backup';
import { CASH_CLOSE_META, closeShift, lastCounted, openSession, openShift, partOfDay, pastShifts, paymentKind, shiftReport, stampOf } from '../../src/desksync/cash';
import { checkInCustomer, overrideCheckIn } from '../../src/desksync/checkin';
import { businessDate } from '../../src/desksync/days';
import { DeskError } from '../../src/desksync/errors';
import { recordExpense, voidExpense } from '../../src/desksync/expenses';
import { collectPayment, refundPayment } from '../../src/desksync/payments';
import { loadSettings, saveSettings } from '../../src/desksync/settings';
import { DeskRuleError } from '../../src/desksync/store';
import { sellSubscription } from '../../src/desksync/subscriptions';
import { actorOf, addCustomer, addPackage, expectValidChain, makeDesk, NOW, OWNER_ID, staffWith, TODAY, type Desk } from './deskHelpers';
import { fakeBackup } from './fakeBackup';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

const HOUR = 3_600_000;
const cashier = actorOf(staffWith('cash', 'subscribe', 'expenses', 'void'));

async function stamp(desk: Desk) {
  return stampOf(desk.ctx, await loadSettings(desk.store));
}

describe('stampOf', () => {
  it('is no shift and the local date without a shift; the shift id and its date with one', async () => {
    const desk = await makeDesk();
    expect(await stamp(desk)).toEqual({ cash_session_id: null, business_date: TODAY });
    const { sessionId } = await openShift(desk.ctx, desk.owner, 10_000);
    expect(await stamp(desk)).toEqual({ cash_session_id: sessionId, business_date: TODAY });
    const open = await openSession(desk.store, await loadSettings(desk.store));
    expect(open).toMatchObject({ id: sessionId, openedAt: NOW, businessDate: TODAY, float: 10_000, staffId: OWNER_ID });
  });

  it('keeps the shift day after midnight in Cairo, and goes back to the calendar day at close', async () => {
    const desk = await makeDesk();
    desk.clock.now = Date.UTC(2026, 11, 9, 18, 0, 0); // 20:00 Cairo
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    desk.clock.now = Date.UTC(2026, 11, 9, 22, 30, 0); // 00:30 Cairo, Dec 10
    const settings = await loadSettings(desk.store);
    expect(businessDate(desk.ctx, settings)).toBe('2026-12-10');
    expect(await stamp(desk)).toEqual({ cash_session_id: sessionId, business_date: '2026-12-09' });
    await closeShift(desk.ctx, desk.owner, sessionId, 0, '');
    expect(await stamp(desk)).toEqual({ cash_session_id: null, business_date: '2026-12-10' });
  });

  it('a shift left open 20 hours keeps its drawer but goes back to the calendar day', async () => {
    const desk = await makeDesk();
    desk.clock.now = Date.UTC(2026, 11, 9, 6, 0, 0); // 08:00 Cairo, Dec 9
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    desk.clock.now += 20 * HOUR - 1; // 03:59 Cairo, Dec 10: still the shift's day
    expect(await stamp(desk)).toEqual({ cash_session_id: sessionId, business_date: '2026-12-09' });
    desk.clock.now += 1; // forgotten: back to the calendar day, same drawer
    expect(await stamp(desk)).toEqual({ cash_session_id: sessionId, business_date: '2026-12-10' });
    desk.clock.now += 48 * HOUR;
    expect(await stamp(desk)).toEqual({ cash_session_id: sessionId, business_date: '2026-12-12' });
  });

  it('is used by the sale, the check-in and the override', async () => {
    const desk = await makeDesk();
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 0, payment: { amount: 1_000, method: 'cash' } });
    await checkInCustomer(desk.ctx, desk.owner, c.id);
    const lone = await addCustomer(desk, 'Lone Wolf');
    await overrideCheckIn(desk.ctx, desk.owner, lone.id, null, 'friend');
    for (const table of ['payments', 'check_ins']) {
      const rows = await desk.store.read<{ cash_session_id: string | null; business_date: string }>(`SELECT cash_session_id, business_date FROM ${table}`);
      expect(rows.length).toBeGreaterThan(0);
      for (const row of rows) expect(row).toEqual({ cash_session_id: sessionId, business_date: TODAY });
    }
    await expectValidChain(desk);
  });

  it('a check-in after midnight inside a shift counts as already in for that business day', async () => {
    const desk = await makeDesk();
    desk.clock.now = Date.UTC(2026, 11, 9, 18, 0, 0);
    await openShift(desk.ctx, desk.owner, 0);
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: '2026-12-09', discount: 0 });
    expect((await checkInCustomer(desk.ctx, desk.owner, c.id)).kind).toBe('ok');
    desk.clock.now = Date.UTC(2026, 11, 9, 22, 30, 0);
    expect((await checkInCustomer(desk.ctx, desk.owner, c.id)).kind).toBe('already');
  });
});

describe('openShift', () => {
  it('needs the cash permission and a sane float', async () => {
    const desk = await makeDesk();
    expect(await codeOf(openShift(desk.ctx, actorOf(staffWith('sell')), 0))).toBe('forbidden');
    expect(await codeOf(openShift(desk.ctx, actorOf(staffWith('sell'), true), 0))).toBe('none');
  });

  it('refuses a second shift while one is open', async () => {
    const desk = await makeDesk();
    const { sessionId } = await openShift(desk.ctx, desk.owner, 500);
    expect(await codeOf(openShift(desk.ctx, desk.owner, 0))).toBe('cash_open');
    await closeShift(desk.ctx, desk.owner, sessionId, 500, '');
    expect(await codeOf(openShift(desk.ctx, desk.owner, 0))).toBe('none');
  });

  it('refuses hostile floats', async () => {
    const desk = await makeDesk();
    for (const bad of [-1, 1.5, Number.NaN, Infinity, 1_000_000_001, '100', null, undefined, {}]) {
      const code = await codeOf(openShift(desk.ctx, desk.owner, bad));
      expect(['invalid:float', 'out_of_range:float']).toContain(code);
    }
    expect(await openSession(desk.store, await loadSettings(desk.store))).toBeNull();
  });
});

describe('shiftReport and closeShift', () => {
  /** A mixed shift: 100 float, 200 cash + 150 card subscriptions, 50 collected, 20 refunded, 30 drawer expense, 10 other, 40 drawer expense voided. */
  async function mixedShift(desk: Desk) {
    const { sessionId } = await openShift(desk.ctx, cashier, 10_000);
    const pkg = await addPackage(desk);
    const a = await addCustomer(desk, 'Cash Payer');
    const b = await addCustomer(desk, 'Card Payer');
    const saleA = await sellSubscription(desk.ctx, cashier, { customerId: a.id, packageId: pkg, startDate: TODAY, discount: 0, payment: { amount: 20_000, method: 'cash' } });
    await sellSubscription(desk.ctx, cashier, { customerId: b.id, packageId: pkg, startDate: TODAY, discount: 0, payment: { amount: 15_000, method: 'card' } });
    await collectPayment(desk.ctx, cashier, a.id, 5_000, 'cash');
    await refundPayment(desk.ctx, cashier, saleA.paymentId ?? '', 2_000, 'wrong amount');
    await recordExpense(desk.ctx, cashier, { category: 'cleaning', amount: 3_000, fromDrawer: true });
    await recordExpense(desk.ctx, cashier, { category: 'other', amount: 1_000, fromDrawer: false });
    const voided = await recordExpense(desk.ctx, cashier, { category: 'maintenance', amount: 4_000, fromDrawer: true });
    await voidExpense(desk.ctx, cashier, voided, 'mistake');
    await checkInCustomer(desk.ctx, cashier, a.id);
    return { sessionId, a, b };
  }

  it('adds up the drawer: float + cash payments − cash refunds − drawer expenses', async () => {
    const desk = await makeDesk();
    const { sessionId } = await mixedShift(desk);
    const report = await shiftReport(desk.store, await loadSettings(desk.store), sessionId);
    expect(report).toMatchObject({
      sessionId,
      float: 10_000,
      subscriptions: { count: 1, sum: 20_000 },
      collections: { count: 1, sum: 5_000 },
      sales: { count: 0, sum: 0 },
      refunds: { count: 1, sum: 2_000 },
      expenses: { count: 1, sum: 3_000 },
      expected: 10_000 + 20_000 + 5_000 - 2_000 - 3_000,
      nonCash: 15_000,
      operations: 4 + 4 + 1,
      closedAt: null,
      businessDate: TODAY,
      partOfDay: 'afternoon',
    });
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('is null for a session that does not exist', async () => {
    const desk = await makeDesk();
    expect(await shiftReport(desk.store, await loadSettings(desk.store), 'nope')).toBeNull();
  });

  it('a void whose original is in another shift counts in the shift of the void', async () => {
    const desk = await makeDesk();
    const first = await openShift(desk.ctx, cashier, 0);
    const spent = await recordExpense(desk.ctx, cashier, { category: 'cleaning', amount: 3_000, fromDrawer: true });
    await closeShift(desk.ctx, cashier, first.sessionId, 0, 'spent from the drawer');
    const second = await openShift(desk.ctx, cashier, 10_000);
    await voidExpense(desk.ctx, cashier, spent, 'refunded by the shop');
    const report = await shiftReport(desk.store, await loadSettings(desk.store), second.sessionId);
    expect(report?.expenses).toEqual({ count: 0, sum: -3_000 });
    expect(report?.expected).toBe(13_000);
  });

  it('closes: the note is required on a difference, expected is recomputed, a copy is made, a snapshot marked', async () => {
    const desk = await makeDesk();
    const backup = fakeBackup(desk.db, () => desk.clock.now);
    const { sessionId } = await mixedShift(desk);
    const expected = 10_000 + 20_000 + 5_000 - 2_000 - 3_000;
    expect(await codeOf(closeShift(desk.ctx, cashier, sessionId, expected - 100, '', backup))).toBe('required:note');
    expect(await codeOf(closeShift(desk.ctx, cashier, sessionId, expected - 100, '   ', backup))).toBe('required:note');
    expect(await codeOf(closeShift(desk.ctx, cashier, sessionId, expected - 100, 'x'.repeat(501), backup))).toBe('too_long:note');
    expect(await codeOf(closeShift(desk.ctx, actorOf(staffWith('sell')), sessionId, expected, '', backup))).toBe('forbidden');
    expect(backup.copies.size).toBe(0);
    expect(await desk.store.getMeta(CASH_CLOSE_META)).toBeNull();

    const result = await closeShift(desk.ctx, cashier, sessionId, expected - 100, 'coins missing', backup);
    expect(result).toEqual({ expected, counted: expected - 100, difference: -100, copied: true });
    const [row] = await desk.store.read<Record<string, unknown>>(`SELECT * FROM cash_session_events WHERE kind = 'closed'`);
    expect(row).toMatchObject({ session_id: sessionId, counted: expected - 100, expected, note: 'coins missing', float: null });
    expect(backup.copies.size).toBe(1);
    expect(await desk.store.getMeta('last_local_copy_at')).not.toBeNull();
    expect(await desk.store.getMeta(CASH_CLOSE_META)).toBe('1');
    expect(await openSession(desk.store, await loadSettings(desk.store))).toBeNull();
    expect(await codeOf(closeShift(desk.ctx, cashier, sessionId, expected, '', backup))).toBe('not_found');
    await expectValidChain(desk);
  });

  it('a matching count needs no note, and a failing copy does not undo the close', async () => {
    const desk = await makeDesk();
    const backup = fakeBackup(desk.db);
    backup.localMake = () => Promise.reject(new Error('disk_full'));
    const { sessionId } = await openShift(desk.ctx, desk.owner, 700);
    expect(await closeShift(desk.ctx, desk.owner, sessionId, 700, undefined, backup)).toEqual({ expected: 700, counted: 700, difference: 0, copied: false });
    expect(await lastCounted(desk.store)).toBe(700);
  });

  it('only the open shift can be closed, and counted must be a sane amount', async () => {
    const desk = await makeDesk();
    expect(await codeOf(closeShift(desk.ctx, desk.owner, 'nope', 0, ''))).toBe('not_found');
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    expect(await codeOf(closeShift(desk.ctx, desk.owner, "' OR 1=1", 0, ''))).toBe('not_found');
    for (const bad of [-1, 0.5, Number.NaN, Infinity, 1_000_000_001, '5', null]) expect(await codeOf(closeShift(desk.ctx, desk.owner, sessionId, bad, 'n'))).toMatch(/^(invalid|out_of_range):counted$/);
    expect(await codeOf(closeShift(desk.ctx, desk.owner, sessionId, 5, 'y'.repeat(10_000)))).toBe('too_long:note');
    expect(await openSession(desk.store, await loadSettings(desk.store))).not.toBeNull();
  });

  it('the snapshot is due at cash close when the last one is over 20 h old', () => {
    const now = new Date(2026, 11, 10, 2, 0, 0).getTime();
    const last = now - 21 * HOUR;
    expect(snapshotDue(now, last)).toBe(false);
    expect(snapshotDue(now, last, true)).toBe(true);
    expect(snapshotDue(now, now - 19 * HOUR, true)).toBe(false);
  });
});

describe('pastShifts', () => {
  it('lists closed shifts newest first and flags a difference over the alert setting', async () => {
    const desk = await makeDesk();
    await saveSettings(desk.ctx, desk.owner, { cash_diff_alert: 5_000 });
    const one = await openShift(desk.ctx, desk.owner, 1_000);
    desk.clock.now += HOUR;
    await closeShift(desk.ctx, desk.owner, one.sessionId, 6_000, 'tip');
    const two = await openShift(desk.ctx, desk.owner, 10_000);
    desk.clock.now += HOUR;
    await closeShift(desk.ctx, desk.owner, two.sessionId, 4_999, 'short');
    await openShift(desk.ctx, desk.owner, 0); // still open: not listed
    const list = await pastShifts(desk.store, await loadSettings(desk.store));
    expect(list.map((s) => [s.sessionId, s.difference, s.flagged])).toEqual([
      [two.sessionId, -5_001, true],
      [one.sessionId, 5_000, false],
    ]);
    expect(list[0]).toMatchObject({ staffName: 'Owner', expected: 10_000, counted: 4_999, businessDate: TODAY, note: 'short' });
    expect(await pastShifts(desk.store, await loadSettings(desk.store), 1)).toHaveLength(1);
  });

  it('names the part of the day in the gym zone', () => {
    expect(partOfDay(Date.UTC(2026, 11, 9, 7, 0, 0), 'Africa/Cairo')).toBe('morning');
    expect(partOfDay(Date.UTC(2026, 11, 9, 12, 0, 0), 'Africa/Cairo')).toBe('afternoon');
    expect(partOfDay(Date.UTC(2026, 11, 9, 17, 0, 0), 'Africa/Cairo')).toBe('night');
  });
});

describe('paymentKind', () => {
  const subsByTx = new Map([['tx-sale', 'sub-1']]);
  it('tells a payment at the sale from a collection and a sale payment', () => {
    expect(paymentKind({ tx_id: 'tx-sale', subscription_id: 'sub-1', sale_id: null }, subsByTx)).toBe('subscription');
    expect(paymentKind({ tx_id: 'tx-later', subscription_id: 'sub-1', sale_id: null }, subsByTx)).toBe('collection');
    expect(paymentKind({ tx_id: 'tx-sale', subscription_id: 'sub-2', sale_id: null }, subsByTx)).toBe('collection');
    expect(paymentKind({ tx_id: 'tx-x', subscription_id: null, sale_id: 'sale-1' }, subsByTx)).toBe('sale');
    // Product sales: a payment in the sale's own tx is a sale, a later one collects a credit sale.
    const salesByTx = new Map([['tx-s', 'sale-1']]);
    expect(paymentKind({ tx_id: 'tx-s', subscription_id: null, sale_id: 'sale-1' }, subsByTx, salesByTx)).toBe('sale');
    expect(paymentKind({ tx_id: 'tx-later', subscription_id: null, sale_id: 'sale-1' }, subsByTx, salesByTx)).toBe('collection');
  });
});
