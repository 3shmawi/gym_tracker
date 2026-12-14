import { describe, expect, it } from 'vitest';
import { changeMapping, guessMapping, MAPPERS, normName, scoreName } from '../../src/importer/generic';
import { fakeSource } from '../../src/importer/source';

describe('column names', () => {
  it('folds case, hamza, digits, "al" and punctuation', () => {
    expect(normName('Member_Name')).toBe('membername');
    expect(normName('الاسم')).toBe(normName('اسم'));
    expect(normName('أحمد')).toBe(normName('احمد'));
    expect(normName('٢')).toBe('2');
  });

  it('exact beats contains, and short synonyms need an exact match', () => {
    expect(scoreName('phone', ['phone'])).toBeGreaterThan(scoreName('phone_number', ['phone']));
    expect(scoreName('phone_number', ['phone'])).toBeGreaterThan(0);
    expect(scoreName('tomorrow', ['to'])).toBe(0);
    expect(scoreName('to', ['to'])).toBeGreaterThan(0);
  });
});

describe('guessing', () => {
  it('maps English names', () => {
    const db = fakeSource({
      Members: [{ ID: 1, Name: 'A', Mobile: '0100', Card: 'C1', Gender: 'M', Notes: 'n' }],
      Subs: [{ MemberID: 1, Plan: 'Monthly', 'Start Date': '2026-01-01', 'End Date': '2026-01-30', Price: 500, Paid: 300, Balance: 200, Sessions: 12 }],
      Payments: [{ MemberID: 1, Amount: 100, Date: '2026-01-02' }],
    });
    const m = guessMapping(db);
    expect(m.members).toEqual({ table: 'Members', key: 'ID', name: 'Name', phone: 'Mobile', barcode: 'Card', gender: 'Gender', notes: 'Notes' });
    expect(m.subscriptions).toMatchObject({ table: 'Subs', member: 'MemberID', package: 'Plan', start: 'Start Date', end: 'End Date', price: 'Price', paid: 'Paid', remaining: 'Balance', sessionsLeft: 'Sessions' });
    expect(m.payments).toMatchObject({ table: 'Payments', member: 'MemberID', amount: 'Amount', date: 'Date' });
  });

  it('maps Arabic names', () => {
    const db = fakeSource({
      'الأعضاء': [{ 'رقم': 1, 'الاسم': 'A', 'الموبايل': '0100', 'باركود': 'C1', 'النوع': 'ذكر' }],
      'الاشتراكات': [{ 'رقم العضو': 1, 'الباقة': 'x', 'من': '2026-01-01', 'إلى': '2026-01-30', 'السعر': 5, 'باقي': 0, 'حصص': 4 }],
    });
    const m = guessMapping(db);
    expect(m.members).toMatchObject({ name: 'الاسم', phone: 'الموبايل', barcode: 'باركود', key: 'رقم', gender: 'النوع' });
    expect(m.subscriptions).toMatchObject({ member: 'رقم العضو', package: 'الباقة', start: 'من', end: 'إلى', price: 'السعر', remaining: 'باقي', sessionsLeft: 'حصص' });
    expect(m.payments).toBeUndefined();
  });

  it('picks the members table by its name column, ties by row count', () => {
    const a = fakeSource({ Log: [{ Name: 'x' }], People: [{ Name: 'a' }, { Name: 'b' }] });
    expect(guessMapping(a).members.table).toBe('People');
    const b = fakeSource({ Junk: [{ a: 1 }], Clients: [{ client_name: 'x' }] });
    expect(guessMapping(b).members.table).toBe('Clients');
  });

  it('a payments table is told from a subscriptions table by its start date', () => {
    const db = fakeSource({
      Members: [{ id: 1, name: 'A' }],
      Money: [{ member_id: 1, amount: 5, date: '2026-01-01' }],
      Plans: [{ member_id: 1, start: '2026-01-01', end: '2026-02-01', price: 5 }],
    });
    const m = guessMapping(db);
    expect(m.subscriptions?.table).toBe('Plans');
    expect(m.payments?.table).toBe('Money');
  });

  it('no usable table: members unmapped, no crash', () => {
    expect(guessMapping(fakeSource({})).members.name).toBeNull();
    expect(guessMapping(fakeSource({ X: [{ foo: 1 }] })).members.name).toBeNull();
  });

  it('the registry has the generic mapper, which always detects', () => {
    expect(MAPPERS.map((m) => m.id)).toEqual(['generic']);
    expect(MAPPERS[0]?.detect([])).toBe(true);
  });
});

describe('changing a guess', () => {
  const db = fakeSource({ Members: [{ id: 1, name: 'A', alt: 'B' }], Other: [{ name: 'Z' }] });
  const m = guessMapping(db);

  it('replaces one column, or a whole table', () => {
    expect(changeMapping(db, m, { group: 'members', field: 'phone', column: 'alt' }).members.phone).toBe('alt');
    expect(changeMapping(db, m, { group: 'members', field: 'name', column: null }).members.name).toBeNull();
    expect(changeMapping(db, m, { group: 'members', table: 'Other' }).members).toMatchObject({ table: 'Other', name: 'name' });
    expect(changeMapping(db, m, { group: 'subscriptions', table: 'Other' }).subscriptions?.table).toBe('Other');
    expect(changeMapping(db, changeMapping(db, m, { group: 'payments', table: 'Other' }), { group: 'payments', table: null }).payments).toBeUndefined();
  });

  it('ignores a column of a group that is not mapped and a made-up field', () => {
    expect(changeMapping(db, m, { group: 'payments', field: 'amount', column: 'id' })).toBe(m);
    expect(changeMapping(db, m, { group: 'members', field: 'table', column: 'id' })).toBe(m);
    expect(changeMapping(db, m, { group: 'members', field: '__proto__', column: 'id' })).toBe(m);
  });
});
