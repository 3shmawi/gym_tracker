import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { PERMISSIONS, StaffError } from '../../src/desksync/staff';
import { listAllStaff, saveStaff, setStaffPin } from '../../src/desksync/staffAdmin';
import { DeskRuleError } from '../../src/desksync/store';
import { fakePin } from './fakePin';
import { actorOf, expectValidChain, makeDesk, OWNER_ID, outboxCount, setReadOnly, staffWith } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError || error instanceof StaffError) return error.code;
    throw error;
  }
  return 'none';
};

describe('saveStaff', () => {
  it('creates a staff row: permissions filtered, de-duplicated, in order', async () => {
    const desk = await makeDesk();
    const id = await saveStaff(desk.ctx, desk.owner, { name: ' Sara  Hassan ', permissions: ['void', 'sell', 'sell', 'fly', 5, 'subscribe'] });
    const all = await listAllStaff(desk.store);
    expect(all.find((s) => s.id === id)).toEqual({ id, name: 'Sara Hassan', role: 'staff', permissions: ['sell', 'subscribe', 'void'], active: true });
    await expectValidChain(desk);
  });

  it('lists the owner first, inactive included', async () => {
    const desk = await makeDesk();
    const b = await saveStaff(desk.ctx, desk.owner, { name: 'B', permissions: [] });
    await saveStaff(desk.ctx, desk.owner, { name: 'A', permissions: [] });
    await saveStaff(desk.ctx, desk.owner, { id: b, name: 'B', permissions: [], active: false });
    const all = await listAllStaff(desk.store);
    expect(all.map((s) => s.name)).toEqual(['Owner', 'A', 'B']);
    expect(all[2]?.active).toBe(false);
  });

  it('updates a row and keeps unnamed fields', async () => {
    const desk = await makeDesk();
    const id = await saveStaff(desk.ctx, desk.owner, { name: 'Sara', permissions: ['sell'] });
    await saveStaff(desk.ctx, desk.owner, { id, name: 'Sara H' });
    expect((await listAllStaff(desk.store)).find((s) => s.id === id)).toMatchObject({ name: 'Sara H', permissions: ['sell'], active: true });
  });

  it('the owner row: only the name changes, and it cannot be deactivated', async () => {
    const desk = await makeDesk();
    await saveStaff(desk.ctx, desk.owner, { id: OWNER_ID, name: 'Boss', permissions: [], active: true });
    const owner = (await listAllStaff(desk.store))[0];
    expect(owner).toMatchObject({ id: OWNER_ID, name: 'Boss', role: 'owner', active: true });
    expect(owner?.permissions).toEqual([...PERMISSIONS]);
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { id: OWNER_ID, name: 'Boss', active: false }))).toBe('owner_row');
  });

  it('is owner only', async () => {
    const desk = await makeDesk();
    expect(await codeOf(saveStaff(desk.ctx, actorOf(staffWith('cash')), { name: 'X', permissions: [] }))).toBe('owner_needed');
    await saveStaff(desk.ctx, actorOf(staffWith(), true), { name: 'X', permissions: [] });
  });

  it('refuses hostile input and unknown ids', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: '', permissions: [] }))).toBe('required');
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: 'x'.repeat(81), permissions: [] }))).toBe('too_long');
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: 'X', permissions: 'sell' }))).toBe('invalid');
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: 'X' }))).toBe('invalid');
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: 'X', permissions: [], active: 1 }))).toBe('invalid');
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { id: 'nope', name: 'X', permissions: [] }))).toBe('not_found');
    expect(await outboxCount(desk)).toBe(before);
  });

  it('a read-only desk refuses the write', async () => {
    const desk = await makeDesk();
    await setReadOnly(desk);
    expect(await codeOf(saveStaff(desk.ctx, desk.owner, { name: 'X', permissions: [] }))).toBe('read_only');
  });
});

describe('setStaffPin', () => {
  it('sets a staff PIN with the owner PIN, normalizing Arabic digits', async () => {
    const desk = await makeDesk();
    const pin = fakePin();
    await pin.set('owner', '111111');
    const id = await saveStaff(desk.ctx, desk.owner, { name: 'Sara', permissions: [] });
    await setStaffPin(desk.store, pin, id, '٢٢٢٢٢٢', '١١١١١١');
    expect(pin.pins.get(id)?.pin).toBe('222222');
  });

  it('maps the owner row to the reserved PIN id', async () => {
    const desk = await makeDesk();
    const pin = fakePin();
    await pin.set('owner', '111111');
    await setStaffPin(desk.store, pin, OWNER_ID, '333333', '111111');
    expect(pin.pins.get('owner')?.pin).toBe('333333');
  });

  it('passes Rust codes through as StaffError', async () => {
    const desk = await makeDesk();
    const pin = fakePin();
    const id = await saveStaff(desk.ctx, desk.owner, { name: 'Sara', permissions: [] });
    expect(await codeOf(setStaffPin(desk.store, pin, id, '222222', '111111'))).toBe('owner_first');
    await pin.set('owner', '111111');
    expect(await codeOf(setStaffPin(desk.store, pin, id, '222222', '999999'))).toBe('owner_pin_wrong');
    expect(await codeOf(setStaffPin(desk.store, pin, id, '12', '111111'))).toBe('bad_pin');
    expect(await codeOf(setStaffPin(desk.store, pin, 'ghost', '222222', '111111'))).toBe('unknown_staff');
  });
});
