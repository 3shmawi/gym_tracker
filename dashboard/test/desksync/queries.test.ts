import { describe, expect, it } from 'vitest';
import { createCustomer } from '../../src/desksync/customers';
import { checkInCustomer, voidCheckIn } from '../../src/desksync/checkin';
import { debtOf, emptyData, loadCustomerData, viewsOf } from '../../src/desksync/queries';
import { freeze, sellSubscription } from '../../src/desksync/subscriptions';
import { id } from './fixtures';
import { addPackage, makeDesk, NOW, OWNER_ID, TODAY } from './deskHelpers';

describe('0004 indexes', () => {
  it('exist', async () => {
    const desk = await makeDesk();
    const rows = await desk.store.read<{ name: string }>("SELECT name FROM sqlite_master WHERE type = 'index'");
    const names = rows.map((r) => r.name);
    for (const want of [
      'subscriptions_customer_idx',
      'subscription_events_sub_idx',
      'check_ins_customer_date_idx',
      'check_ins_date_idx',
      'check_in_voids_check_in_idx',
      'payments_customer_idx',
      'payments_subscription_idx',
      'sales_customer_idx',
      'sale_lines_sale_idx',
    ]) expect(names).toContain(want);
  });
});

describe('loadCustomerData', () => {
  async function gym() {
    const desk = await makeDesk();
    const monthly = await addPackage(desk, { sessions: 10 });
    const people: string[] = [];
    for (let i = 0; i < 4; i++) people.push((await createCustomer(desk.ctx, desk.owner, { name: `C${i}` })).id);
    const sold: string[] = [];
    for (const [i, c] of people.entries()) {
      if (i === 3) continue; // one customer with nothing
      const r = await sellSubscription(desk.ctx, desk.owner, { customerId: c, packageId: monthly, startDate: TODAY, discount: 0, payment: { amount: 10_000 * (i + 1), method: 'cash' } });
      sold.push(r.subscriptionId);
    }
    const first = await checkInCustomer(desk.ctx, desk.owner, people[0] ?? '');
    desk.clock.now = NOW + 86_400_000;
    await checkInCustomer(desk.ctx, desk.owner, people[0] ?? '');
    if (first.kind === 'ok') await voidCheckIn(desk.ctx, desk.owner, first.checkInId, 'x');
    await freeze(desk.ctx, desk.owner, sold[1] ?? '');
    // A credit sale, one voided, one cash sale.
    const product = id(0x500);
    const ops = (n: number, credit: boolean) => [
      { table: 'sales', action: 'insert' as const, row: { id: id(n), staff_id: OWNER_ID, customer_id: people[0], kind: 'sale', void_of: null, on_credit: credit ? 1 : 0, cash_session_id: null, business_date: TODAY } },
      { table: 'sale_lines', action: 'insert' as const, row: { id: id(n + 1), staff_id: OWNER_ID, sale_id: id(n), product_id: product, qty: 2, unit_price: 5000, discount: 0, agreed_price: 10000 } },
      { table: 'stock_moves', action: 'insert' as const, row: { id: id(n + 2), staff_id: OWNER_ID, product_id: product, qty: -2, kind: 'sale', unit_cost: null, sale_id: id(n) } },
      ...(credit ? [] : [{ table: 'payments', action: 'insert' as const, row: { id: id(n + 3), staff_id: OWNER_ID, customer_id: people[0], kind: 'payment', amount: 10_000, method: 'cash', subscription_id: null, sale_id: id(n), refund_of: null, cash_session_id: null, business_date: TODAY, source: 'desk' } }]),
    ];
    await desk.store.write([{ table: 'products', action: 'insert', row: { id: product, staff_id: OWNER_ID, name: 'Water', barcode: null, price: 5000, cost: null, low_stock_level: null, active: 1, updated_at: 1 } }]);
    await desk.store.write(ops(0x600, true));
    await desk.store.write(ops(0x610, true));
    await desk.store.write([
      { table: 'sales', action: 'insert', row: { id: id(0x620), staff_id: OWNER_ID, customer_id: people[0], kind: 'sale_void', void_of: id(0x610), on_credit: 1, cash_session_id: null, business_date: TODAY } },
      { table: 'stock_moves', action: 'insert', row: { id: id(0x621), staff_id: OWNER_ID, product_id: product, qty: 2, kind: 'sale_void', unit_cost: null, sale_id: id(0x610) } },
    ]);
    await desk.store.write(ops(0x630, false));
    return { desk, people };
  }

  it('the bulk load equals the per-customer load', async () => {
    const { desk, people } = await gym();
    const bulk = await loadCustomerData(desk.store);
    const subset = await loadCustomerData(desk.store, people);
    for (const p of people) {
      const single = (await loadCustomerData(desk.store, [p])).get(p) ?? emptyData();
      for (const other of [bulk.get(p) ?? emptyData(), subset.get(p) ?? emptyData()]) {
        expect(other.subscriptions).toEqual(single.subscriptions);
        expect(other.events).toEqual(single.events);
        expect(other.payments).toEqual(single.payments);
        expect(other.creditSales).toEqual(single.creditSales);
        expect([...other.used]).toEqual([...single.used]);
      }
    }
  });

  it('counts used sessions without the voided check-in, and credit sales without cash sales', async () => {
    const { desk, people } = await gym();
    const first = (await loadCustomerData(desk.store, [people[0] ?? ''])).get(people[0] ?? '');
    expect([...(first?.used.values() ?? [])]).toEqual([1]); // two check-ins, one voided
    expect(first?.creditSales.map((s) => [s.total, s.voided])).toEqual([[10_000, false], [10_000, true]]);
    const views = viewsOf(first ?? emptyData(), '2026-12-10');
    expect(debtOf(first ?? emptyData(), views).debt).toBe(50_000 - 10_000 + 10_000);
    const none = (await loadCustomerData(desk.store, [people[3] ?? ''])).get(people[3] ?? '');
    expect(none?.subscriptions).toEqual([]);
  });

  it('chunks big id lists and answers empty ones', async () => {
    const desk = await makeDesk();
    const ids = Array.from({ length: 1200 }, (_, i) => id(0x10000 + i));
    const out = await loadCustomerData(desk.store, ids);
    expect(out.size).toBe(1200);
    expect((await loadCustomerData(desk.store, [])).size).toBe(0);
  });
});
