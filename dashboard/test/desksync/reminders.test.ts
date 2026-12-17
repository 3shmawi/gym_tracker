import { describe, expect, it } from 'vitest';
import { archiveCustomer, anonymizeCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { loadFollowup, loadMarks, markContacted, MAX_MARKS_PER_DAY } from '../../src/desksync/reminders';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, addCustomer, customerWithSub, expectValidChain, makeDesk, outboxCount, setReadOnly, staffWith, TODAY } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

describe('markContacted', () => {
  it('writes one reminders row and one outbox op, with a valid chain', async () => {
    const desk = await makeDesk();
    const { customerId, subscriptionId } = await customerWithSub(desk);
    const before = await outboxCount(desk);
    const id = await markContacted(desk.ctx, desk.owner, { customerId, list: 'expiring', subscriptionId, channel: 'whatsapp' });
    expect(await outboxCount(desk)).toBe(before + 1);
    const rows = await desk.store.read<Record<string, unknown>>('SELECT * FROM reminders');
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ id, customer_id: customerId, list: 'expiring', subscription_id: subscriptionId, channel: 'whatsapp', business_date: TODAY });
    await expectValidChain(desk);
  });

  it('a debt mark has no subscription; an expiring one needs one', async () => {
    const desk = await makeDesk();
    const { customerId, subscriptionId } = await customerWithSub(desk);
    await markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId: null, channel: 'other' });
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId, channel: 'other' }))).toBe('invalid:subscriptionId');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'expired', subscriptionId: null, channel: 'other' }))).toBe('invalid:subscriptionId');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'nope', subscriptionId, channel: 'other' }))).toBe('invalid:list');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'expiring', subscriptionId, channel: 'sms' }))).toBe('invalid:channel');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: 5, list: 'expiring', subscriptionId, channel: 'other' }))).toBe('invalid:customerId');
    expect(await desk.store.read('SELECT 1 FROM reminders')).toHaveLength(1);
  });

  it('an inactive mark names the running subscription, like an expiring one', async () => {
    const desk = await makeDesk();
    const { customerId, subscriptionId } = await customerWithSub(desk);
    await markContacted(desk.ctx, desk.owner, { customerId, list: 'inactive', subscriptionId, channel: 'whatsapp' });
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'inactive', subscriptionId: null, channel: 'other' }))).toBe('invalid:subscriptionId');
    const rows = await desk.store.read<Record<string, unknown>>("SELECT list, subscription_id FROM reminders WHERE list = 'inactive'");
    expect(rows).toEqual([{ list: 'inactive', subscription_id: subscriptionId }]);
    await expectValidChain(desk);
  });

  it('needs the remind permission', async () => {
    const desk = await makeDesk();
    const { customerId, subscriptionId } = await customerWithSub(desk);
    const input = { customerId, list: 'expiring', subscriptionId, channel: 'whatsapp' };
    expect(await codeOf(markContacted(desk.ctx, actorOf(staffWith('sell')), input))).toBe('forbidden');
    expect(await codeOf(markContacted(desk.ctx, actorOf(staffWith('remind')), input))).toBe('none');
    expect(await codeOf(markContacted(desk.ctx, actorOf(staffWith('sell'), true), input))).toBe('none');
  });

  it('refuses a missing customer, a missing subscription, another customer\'s subscription and an anonymized member', async () => {
    const desk = await makeDesk();
    const a = await customerWithSub(desk);
    const other = await addCustomer(desk, 'Other');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: 'nobody', list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('not_found');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: a.customerId, list: 'expiring', subscriptionId: 'nope', channel: 'other' }))).toBe('not_found');
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: other.id, list: 'expiring', subscriptionId: a.subscriptionId, channel: 'other' }))).toBe('invalid:subscriptionId');
    await anonymizeCustomer(desk.ctx, desk.owner, other.id);
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: other.id, list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('not_found');
    // An archived member can still be marked (the debt list includes them).
    await archiveCustomer(desk.ctx, desk.owner, a.customerId);
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId: a.customerId, list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('none');
  });

  it('takes at most 1,000 marks a business day', async () => {
    const desk = await makeDesk();
    const { customerId } = await customerWithSub(desk);
    const rows = Array.from({ length: MAX_MARKS_PER_DAY }, (_, i) => ({ sql: "INSERT INTO reminders (id, created_at, staff_id, tx_id, customer_id, list, subscription_id, channel, business_date) VALUES (?, 1, NULL, ?, ?, 'debt', NULL, 'other', ?)", params: [`r${i}`, `t${i}`, customerId, TODAY] }));
    await desk.db.tx(rows);
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('limit');
    desk.clock.now += 86_400_000;
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('none');
  });

  it('a read-only desk writes nothing', async () => {
    const desk = await makeDesk();
    const { customerId } = await customerWithSub(desk);
    await setReadOnly(desk);
    expect(await codeOf(markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId: null, channel: 'other' }))).toBe('read_only');
    expect(await desk.store.read('SELECT 1 FROM reminders')).toHaveLength(0);
  });

  it('the table is append-only (no update or delete through the store)', async () => {
    const desk = await makeDesk();
    const { customerId } = await customerWithSub(desk);
    const id = await markContacted(desk.ctx, desk.owner, { customerId, list: 'debt', subscriptionId: null, channel: 'other' });
    expect(await codeOf(desk.store.write([{ table: 'reminders', action: 'update', row: { id, channel: 'whatsapp' } }]))).not.toBe('none');
  });
});

describe('the follow-up page data', () => {
  it('lists a member ending soon and moves them to contacted after a mark', async () => {
    const desk = await makeDesk();
    // 30 days from 2026-11-14 ends 2026-12-13: four days after TODAY (12-09).
    const { customerId, subscriptionId } = await customerWithSub(desk, {}, '2026-11-14');
    const first = await loadFollowup(desk.ctx);
    expect(first.counts.expiring).toBe(1);
    expect(first.lists.expiring[0]).toMatchObject({ customerId, subscriptionId, days: 4, contacted: null });
    await markContacted(desk.ctx, desk.owner, { customerId, list: 'expiring', subscriptionId, channel: 'whatsapp' });
    const second = await loadFollowup(desk.ctx);
    expect(second.contacted.expiring).toBe(1);
    expect(second.lists.expiring[0]?.contacted).toMatchObject({ channel: 'whatsapp', staffName: 'Owner' });
    expect((await loadMarks(desk.store, TODAY, 'debt'))).toHaveLength(0);
  });
});
