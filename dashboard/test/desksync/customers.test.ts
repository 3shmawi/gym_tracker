import { describe, expect, it } from 'vitest';
import {
  anonymizeCustomer,
  archiveCustomer,
  createCustomer,
  customerOverview,
  DELETED_CUSTOMER_NAME,
  findByBarcode,
  getCustomer,
  listCustomers,
  todayStats,
  unarchiveCustomer,
  updateCustomer,
} from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { saveSettings } from '../../src/desksync/settings';
import { freeze, sellSubscription } from '../../src/desksync/subscriptions';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, addCustomer, addPackage, customerWithSub, expectValidChain, makeDesk, outboxCount, setReadOnly, staffWith, TODAY } from './deskHelpers';
import { customer as customerOp } from './fixtures';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

describe('createCustomer and barcodes', () => {
  it('numbers barcodes A00000001, A00000002, ... and writes the counter in the same tx', async () => {
    const desk = await makeDesk();
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'One' })).barcode).toBe('A00000001');
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'Two' })).barcode).toBe('A00000002');
    expect(await desk.store.getMeta('next_barcode')).toBe('3');
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('continues after the highest existing barcode when the counter is missing', async () => {
    const desk = await makeDesk();
    await desk.store.write([customerOp(7), customerOp(12)]);
    expect(await desk.store.getMeta('next_barcode')).toBeNull();
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'New' })).barcode).toBe('A00000013');
  });

  it('never reuses a number an import already holds, even when the counter is behind', async () => {
    const desk = await makeDesk();
    await desk.store.write([customerOp(2, { barcode: 'A00000002' })]);
    await desk.store.setMeta('next_barcode', '1');
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'A' })).barcode).toBe('A00000003');
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'B' })).barcode).toBe('A00000004');
  });

  it('ignores imported barcodes that are not A + 8 digits', async () => {
    const desk = await makeDesk();
    await desk.store.write([customerOp(1, { barcode: '123456' }), customerOp(2, { barcode: 'A123' })]);
    expect((await createCustomer(desk.ctx, desk.owner, { name: 'N' })).barcode).toBe('A00000001');
  });

  it('refuses past A99999999', async () => {
    const desk = await makeDesk();
    await desk.store.setMeta('next_barcode', '100000000');
    expect(await codeOf(createCustomer(desk.ctx, desk.owner, { name: 'N' }))).toBe('out_of_range:barcode');
  });

  it('a refused write leaves the counter unchanged', async () => {
    const desk = await makeDesk();
    await createCustomer(desk.ctx, desk.owner, { name: 'One' });
    await setReadOnly(desk);
    expect(await codeOf(createCustomer(desk.ctx, desk.owner, { name: 'Two' }))).toBe('read_only');
    expect(await desk.store.getMeta('next_barcode')).toBe('2');
  });

  it('any active staff may add a customer; an inactive one may not', async () => {
    const desk = await makeDesk();
    await createCustomer(desk.ctx, actorOf(staffWith()), { name: 'X' });
    expect(await codeOf(createCustomer(desk.ctx, actorOf({ ...staffWith(), active: false }), { name: 'X' }))).toBe('forbidden');
  });

  it('stores the fields cleaned', async () => {
    const desk = await makeDesk();
    const { id } = await createCustomer(desk.ctx, desk.owner, { name: ' Ahmed\u202E  Ali ', phone: '٠١٠٠ ١٢٣-٤٥٦٧', gender: 'm', birth_year: '١٩٩٥', notes: 'knee\ninjury' });
    expect(await getCustomer(desk.store, id)).toMatchObject({ name: 'Ahmed Ali', phone: '01001234567', gender: 'm', birth_year: 1995, notes: 'knee injury', source: 'desk', archived_at: null, anonymized_at: null });
  });

  it('keeps injection-like text verbatim and the table survives', async () => {
    const desk = await makeDesk();
    const { id } = await createCustomer(desk.ctx, desk.owner, { name: "'; DROP TABLE customers; --", notes: '<script>alert(1)</script>' });
    expect(await getCustomer(desk.store, id)).toMatchObject({ name: "'; DROP TABLE customers; --", notes: '<script>alert(1)</script>' });
    expect((await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM customers'))[0]?.n).toBe(1);
  });

  it('refuses hostile input and writes nothing', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    const cases: [unknown, string][] = [
      [{ name: '' }, 'required:name'],
      [{ name: ' \t ' }, 'required:name'],
      [{ name: 'x'.repeat(81) }, 'too_long:name'],
      [{ name: 'x'.repeat(10_000) }, 'too_long:name'],
      [{ name: 5 }, 'invalid:name'],
      [{ name: {} }, 'invalid:name'],
      [{ name: ['a'] }, 'invalid:name'],
      [{ name: 'A', phone: '123' }, 'invalid:phone'],
      [{ name: 'A', phone: 1_001_234_567 }, 'invalid:phone'],
      [{ name: 'A', gender: 'x' }, 'invalid:gender'],
      [{ name: 'A', gender: 1 }, 'invalid:gender'],
      [{ name: 'A', birth_year: 1899 }, 'out_of_range:birth_year'],
      [{ name: 'A', birth_year: 2027 }, 'out_of_range:birth_year'],
      [{ name: 'A', birth_year: 1.5 }, 'invalid:birth_year'],
      [{ name: 'A', birth_year: 'abcd' }, 'invalid:birth_year'],
      [{ name: 'A', birth_year: Number.NaN }, 'invalid:birth_year'],
      [{ name: 'A', birth_year: {} }, 'invalid:birth_year'],
      [{ name: 'A', notes: 'n'.repeat(501) }, 'too_long:notes'],
      [{ name: 'A', notes: 7 }, 'invalid:notes'],
      ['name', 'invalid'],
      [null, 'invalid'],
      [[], 'invalid'],
    ];
    for (const [input, want] of cases) expect(await codeOf(createCustomer(desk.ctx, desk.owner, input as never))).toBe(want);
    expect(await outboxCount(desk)).toBe(before);
    expect(await desk.store.getMeta('next_barcode')).toBeNull();
  });

  it('accepts the current year as a birth year', async () => {
    const desk = await makeDesk();
    await createCustomer(desk.ctx, desk.owner, { name: 'Baby', birth_year: 2026 });
  });
});

describe('update, archive, anonymize, find', () => {
  it('updates fields and keeps barcode, source and the rest', async () => {
    const desk = await makeDesk();
    const { id, barcode } = await createCustomer(desk.ctx, desk.owner, { name: 'Old', phone: '01001234567' });
    await updateCustomer(desk.ctx, desk.owner, id, { name: 'New Name', notes: 'hi' });
    expect(await getCustomer(desk.store, id)).toMatchObject({ name: 'New Name', phone: null, notes: 'hi', barcode, source: 'desk' });
    await expectValidChain(desk);
  });

  it('refuses to edit a missing or anonymized customer', async () => {
    const desk = await makeDesk();
    const { id } = await addCustomer(desk);
    expect(await codeOf(updateCustomer(desk.ctx, desk.owner, 'ghost', { name: 'X' }))).toBe('not_found');
    await anonymizeCustomer(desk.ctx, desk.owner, id);
    expect(await codeOf(updateCustomer(desk.ctx, desk.owner, id, { name: 'X' }))).toBe('not_found');
    expect(await codeOf(archiveCustomer(desk.ctx, desk.owner, id))).toBe('not_found');
  });

  it('archives and unarchives; an archived customer is unknown at the door', async () => {
    const desk = await makeDesk();
    const { id, barcode } = await addCustomer(desk);
    expect(await findByBarcode(desk.store, barcode)).not.toBeNull();
    // The same card typed with Arabic-Indic digits.
    const arabic = barcode.replace(/[0-9]/g, (d) => String.fromCharCode(0x0660 + Number(d)));
    expect(await findByBarcode(desk.store, arabic)).not.toBeNull();
    await archiveCustomer(desk.ctx, desk.owner, id);
    expect((await getCustomer(desk.store, id))?.archived_at).not.toBeNull();
    expect(await findByBarcode(desk.store, barcode)).toBeNull();
    await unarchiveCustomer(desk.ctx, desk.owner, id);
    expect(await findByBarcode(desk.store, barcode)).not.toBeNull();
  });

  it('an archived customer is left out of the list but a search finds it, uncounted', async () => {
    const desk = await makeDesk();
    const { id, barcode } = await addCustomer(desk);
    await archiveCustomer(desk.ctx, desk.owner, id);
    const plain = await listCustomers(desk.ctx);
    expect(plain.rows.map((r) => r.id)).not.toContain(id);
    const found = await listCustomers(desk.ctx, { query: barcode });
    expect(found.rows).toEqual([expect.objectContaining({ id, archived: true })]);
    expect(found.counts.all).toBe(0);
    expect((await listCustomers(desk.ctx, { query: barcode, filter: 'active' })).rows).toEqual([]);
  });

  it('anonymizes: owner only, personal data gone, money rows and barcode stay', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await updateCustomer(desk.ctx, desk.owner, s.customerId, { name: 'Real Name', phone: '01001234567', gender: 'f', birth_year: 1990, notes: 'private' });
    expect(await codeOf(anonymizeCustomer(desk.ctx, actorOf(staffWith('void')), s.customerId))).toBe('owner_needed');
    await anonymizeCustomer(desk.ctx, actorOf(staffWith(), true), s.customerId);
    expect(await getCustomer(desk.store, s.customerId)).toMatchObject({ name: DELETED_CUSTOMER_NAME, phone: null, photo_id: null, notes: null, birth_year: null, gender: null, azm_membership_id: null, barcode: s.barcode });
    expect((await getCustomer(desk.store, s.customerId))?.anonymized_at).not.toBeNull();
    expect(await findByBarcode(desk.store, s.barcode)).toBeNull();
    expect((await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM subscriptions WHERE customer_id = ?', [s.customerId]))[0]?.n).toBe(1);
    const writes = await outboxCount(desk);
    await anonymizeCustomer(desk.ctx, desk.owner, s.customerId); // again: nothing to do
    expect(await outboxCount(desk)).toBe(writes);
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('finds by barcode with Arabic digits, spaces and lowercase', async () => {
    const desk = await makeDesk();
    const { id } = await addCustomer(desk);
    expect((await findByBarcode(desk.store, ' a٠٠٠٠٠٠٠١ '))?.id).toBe(id);
    expect(await findByBarcode(desk.store, 'A00000099')).toBeNull();
    expect(await findByBarcode(desk.store, '')).toBeNull();
    expect(await findByBarcode(desk.store, "' OR 1=1 --")).toBeNull();
  });

  it('read-only desk refuses every customer write', async () => {
    const desk = await makeDesk();
    const { id } = await addCustomer(desk);
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    for (const run of [
      () => createCustomer(desk.ctx, desk.owner, { name: 'X' }),
      () => updateCustomer(desk.ctx, desk.owner, id, { name: 'X' }),
      () => archiveCustomer(desk.ctx, desk.owner, id),
      () => anonymizeCustomer(desk.ctx, desk.owner, id),
    ]) expect(await codeOf(run())).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('listCustomers', () => {
  async function gym() {
    const desk = await makeDesk();
    const monthly = await addPackage(desk);
    const make = async (name: string, phone?: string) => (await createCustomer(desk.ctx, desk.owner, phone === undefined ? { name } : { name, phone })).id;
    const sell = (customerId: string, startDate: string, extra: { discount?: number; pay?: number } = {}) =>
      sellSubscription(desk.ctx, desk.owner, {
        customerId,
        packageId: monthly,
        startDate,
        discount: extra.discount ?? 0,
        ...(extra.pay === undefined ? {} : { payment: { amount: extra.pay, method: 'cash' } }),
      });
    return { desk, make, sell, monthly };
  }

  it('counts the tabs and filters', async () => {
    const { desk, make, sell } = await gym();
    const fresh = await make('Fresh');
    const soon = await make('Soon');
    const old = await make('Old');
    const nobody = await make('Nobody');
    const ending = await make('Ending');
    await sell(ending, '2026-11-14', { pay: 50_000 }); // ends 13 Dec: 4 days left, nothing renews it
    await sell(fresh, TODAY, { pay: 50_000 }); // ends 7 Jan
    await sell(soon, '2026-11-20', { pay: 50_000 }); // ends 19 Dec: renews the one below
    await sell(soon, '2026-11-12'); // ends 11 Dec: 2 days left, unpaid
    await sell(old, '2026-11-08', { pay: 50_000 }); // expired
    const all = await listCustomers(desk.ctx);
    expect(all.counts).toEqual({ all: 5, active: 3, expiring: 1, expired: 1, debt: 1 });
    expect(all.rows.map((r) => r.name)).toEqual(['Ending', 'Fresh', 'Nobody', 'Old', 'Soon']);
    expect((await listCustomers(desk.ctx, { filter: 'expiring' })).rows.map((r) => r.id)).toEqual([ending]);
    expect((await listCustomers(desk.ctx, { filter: 'expired' })).rows.map((r) => r.id)).toEqual([old]);
    expect((await listCustomers(desk.ctx, { filter: 'debt' })).rows[0]).toMatchObject({ id: soon, debt: 50_000, credit: 0 });
    expect((await listCustomers(desk.ctx, { filter: 'active' })).rows.map((r) => r.id).sort()).toEqual([ending, fresh, soon].sort());
    const soonRow = all.rows.find((r) => r.id === soon);
    expect(soonRow?.subscription).toMatchObject({ name: 'Monthly', view: { status: 'active', daysLeft: 2 } });
    expect(all.rows.find((r) => r.id === nobody)?.subscription).toBeNull();
  });

  it('searches by name, Arabic spelling, phone digits and barcode, ranked', async () => {
    const { desk, make } = await gym();
    const a = await make('Ali Hassan', '01001234567');
    const b = await make('Mohamed Ali');
    const c = await make('أحمد', '01112223344');
    const names = async (query: string) => (await listCustomers(desk.ctx, { query })).rows.map((r) => r.id);
    expect(await names('ali')).toEqual([a, b]); // starts-with before contains
    expect(await names('احمد')).toEqual([c]);
    expect(await names('٠١٠٠١٢٣')).toEqual([a]);
    expect(await names('12')).toEqual([]); // fewer than 3 digits do not match phones
    expect(await names('1112223')).toEqual([c]);
    expect(await names('A0000000')).toEqual([a, b, c]);
    expect(await names('a00000002')).toEqual([b]);
    expect(await names("'; DROP TABLE customers; --")).toEqual([]);
    expect((await listCustomers(desk.ctx, { query: 'ali' })).counts.all).toBe(2);
    expect((await listCustomers(desk.ctx, { limit: 1 })).rows).toHaveLength(1);
  });

  it('leaves out archived and anonymized customers', async () => {
    const { desk, make } = await gym();
    const keep = await make('Keep');
    const gone = await make('Gone');
    const hidden = await make('Hidden');
    await anonymizeCustomer(desk.ctx, desk.owner, gone);
    await archiveCustomer(desk.ctx, desk.owner, hidden);
    const out = await listCustomers(desk.ctx);
    expect(out.rows.map((r) => r.id)).toEqual([keep]);
    expect(out.counts.all).toBe(1);
  });

  it('a voided subscription drops out of debt and tabs', async () => {
    const { desk, make, sell } = await gym();
    const c = await make('Voided');
    await sell(c, TODAY);
    expect((await listCustomers(desk.ctx)).counts.debt).toBe(1);
    const { voidSubscription } = await import('../../src/desksync/subscriptions');
    const subId = (await desk.store.read<{ id: string }>('SELECT id FROM subscriptions'))[0]?.id ?? '';
    await voidSubscription(desk.ctx, desk.owner, subId, 'mistake');
    expect((await listCustomers(desk.ctx)).counts).toEqual({ all: 1, active: 0, expiring: 0, expired: 0, debt: 0 });
  });
});

describe('customerOverview', () => {
  it('gathers subscriptions, debt, month check-ins and payments', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await sellSubscription(desk.ctx, desk.owner, { customerId: s.customerId, packageId: s.packageId, startDate: '2027-01-01', discount: 5_000, payment: { amount: 10_000, method: 'card' } });
    const { checkInCustomer } = await import('../../src/desksync/checkin');
    await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    const o = await customerOverview(desk.ctx, s.customerId);
    expect(o?.subscriptions.map((x) => x.view.startDate)).toEqual(['2027-01-01', TODAY]);
    expect(o).toMatchObject({ debt: 50_000 + 45_000 - 10_000, credit: 0, checkInsThisMonth: 1 });
    expect(o?.payments).toHaveLength(1);
    expect(await customerOverview(desk.ctx, 'ghost')).toBeNull();
  });

  it('counts "this month" in the gym zone', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    const { checkInCustomer } = await import('../../src/desksync/checkin');
    await checkInCustomer(desk.ctx, desk.owner, s.customerId);
    await saveSettings(desk.ctx, desk.owner, { time_zone: 'UTC' });
    desk.clock.now = Date.UTC(2027, 0, 5, 10);
    expect((await customerOverview(desk.ctx, s.customerId))?.checkInsThisMonth).toBe(0);
  });
});

describe('todayStats', () => {
  it('counts live customers once by their current subscription, in one pass', async () => {
    const desk = await makeDesk();
    const monthly = await addPackage(desk);
    const twelve = await addPackage(desk, { name: '12 sessions', sessions: 1 });
    const make = async (name: string) => (await createCustomer(desk.ctx, desk.owner, { name })).id;
    const sell = (customerId: string, packageId: string, startDate: string) => sellSubscription(desk.ctx, desk.owner, { customerId, packageId, startDate, discount: 0 });
    const fresh = await make('Fresh');
    const soon = await make('Soon');
    const old = await make('Old');
    const spent = await make('Spent');
    const frozen = await make('Frozen');
    const gone = await make('Gone');
    await make('Nobody');
    await sell(fresh, monthly, TODAY);
    await sell(soon, monthly, '2026-11-12'); // ends 11 Dec: 2 days left
    await sell(soon, monthly, '2026-11-20'); // a second active one ends later: still one customer
    await sell(old, monthly, '2026-11-08');
    await sell(spent, twelve, TODAY);
    const { checkInCustomer } = await import('../../src/desksync/checkin');
    await checkInCustomer(desk.ctx, desk.owner, spent);
    const f = await sell(frozen, monthly, TODAY);
    await freeze(desk.ctx, desk.owner, f.subscriptionId);
    await sell(gone, monthly, TODAY);
    await archiveCustomer(desk.ctx, desk.owner, gone);
    expect(await todayStats(desk.ctx)).toEqual({
      checkedIn: 1,
      active: 2,
      expiringWeek: 0, // the second active one renews the first
      expiringContacted: 0,
      inactiveCount: 1, // Soon: renewed (so not ending), but no visit since 12 Nov
      subs: { all: 5, active: 2, frozen: 1, expired: 1, no_sessions: 1 },
      members: 6,
    });
  });

  it('an empty desk is all zeros', async () => {
    const desk = await makeDesk();
    expect(await todayStats(desk.ctx)).toEqual({ checkedIn: 0, active: 0, expiringWeek: 0, expiringContacted: 0, inactiveCount: 0, subs: { all: 0, active: 0, frozen: 0, expired: 0, no_sessions: 0 }, members: 0 });
  });
});
