// Renewals follow-up on the desk (docs/designs/renewals_followup.md 6.2, 6.4):
// the "contacted" marks and the page's data. A mark is an append-only
// `reminders` row, one op in one tx. Never log a name, a phone or a message.
import { stampOf } from './cash';
import { requirePermission, type Actor, type DeskCtx } from './ctx';
import { addDays, businessDate } from './days';
import { DeskError } from './errors';
import { followupLists, FOLLOWUP_LISTS, type FollowupCustomer, type FollowupList, type FollowupMark, type FollowupResult } from './followup';
import { loadCustomerData } from './queries';
import { loadSettings } from './settings';
import type { DeskStore } from './store';

export type Channel = 'whatsapp' | 'other';
const CHANNELS: readonly Channel[] = ['whatsapp', 'other'];

/** At most this many marks a business day, on the desk only (the server never refuses a mark for it). */
export const MAX_MARKS_PER_DAY = 1000;
/** Marks older than this are not read: a row stays in a list for at most 37 days. */
const MARK_HORIZON_DAYS = 60;

export interface MarkInput {
  customerId: unknown;
  list: unknown;
  subscriptionId: unknown;
  channel: unknown;
}

/**
 * Writes one "contacted" mark. Needs `remind` (or the owner's PIN for this one
 * action). `expiring` and `expired` marks name a subscription of the customer,
 * a `debt` mark names none. The customer and subscription must exist here (the
 * server only has its foreign keys), the subscription must belong to the
 * customer, and a business day takes at most 1,000 marks.
 */
export async function markContacted(ctx: DeskCtx, actor: Actor, input: MarkInput): Promise<string> {
  requirePermission(actor, 'remind');
  const { customerId, list, subscriptionId, channel } = input;
  if (typeof customerId !== 'string' || customerId === '') throw new DeskError('invalid', 'customerId');
  if (typeof list !== 'string' || !(FOLLOWUP_LISTS as readonly string[]).includes(list)) throw new DeskError('invalid', 'list');
  if (typeof channel !== 'string' || !(CHANNELS as readonly string[]).includes(channel)) throw new DeskError('invalid', 'channel');
  if (list === 'debt' ? subscriptionId !== null : typeof subscriptionId !== 'string' || subscriptionId === '') throw new DeskError('invalid', 'subscriptionId');

  const { store } = ctx;
  const people = await store.read<{ anonymized_at: number | null }>('SELECT anonymized_at FROM customers WHERE id = ?', [customerId]);
  if (people[0] === undefined || people[0].anonymized_at !== null) throw new DeskError('not_found');
  if (typeof subscriptionId === 'string') {
    const subs = await store.read<{ customer_id: string }>('SELECT customer_id FROM subscriptions WHERE id = ?', [subscriptionId]);
    if (subs[0] === undefined) throw new DeskError('not_found');
    if (subs[0].customer_id !== customerId) throw new DeskError('invalid', 'subscriptionId');
  }

  const stamp = await stampOf(ctx, await loadSettings(store));
  const today = await store.read<{ n: number }>('SELECT count(*) AS n FROM reminders WHERE business_date = ?', [stamp.business_date]);
  if ((today[0]?.n ?? 0) >= MAX_MARKS_PER_DAY) throw new DeskError('limit');

  const id = ctx.newId();
  await store.write([
    {
      table: 'reminders',
      action: 'insert',
      row: { id, staff_id: actor.staff.id, customer_id: customerId, list, subscription_id: subscriptionId, channel, business_date: stamp.business_date },
    },
  ]);
  return id;
}

interface RawMark {
  id: string;
  customer_id: string;
  list: FollowupList;
  subscription_id: string | null;
  channel: Channel;
  business_date: string;
  created_at: number;
  staff_id: string | null;
  staff_name: string | null;
}

const toMark = (r: RawMark): FollowupMark => ({ id: r.id, customerId: r.customer_id, list: r.list, subscriptionId: r.subscription_id, channel: r.channel, businessDate: r.business_date, createdAt: r.created_at, staffId: r.staff_id, staffName: r.staff_name });

/** Recent marks (optionally one list), newest last read first by the caller's own sort. */
export async function loadMarks(store: DeskStore, today: string, list?: FollowupList): Promise<FollowupMark[]> {
  const rows = await store.read<RawMark>(
    `SELECT r.id, r.customer_id, r.list, r.subscription_id, r.channel, r.business_date, r.created_at, r.staff_id, s.name AS staff_name
       FROM reminders r LEFT JOIN desk_staff s ON s.id = r.staff_id
      WHERE r.business_date >= ? ${list === undefined ? '' : 'AND r.list = ?'}`,
    list === undefined ? [addDays(today, -MARK_HORIZON_DAYS)] : [addDays(today, -MARK_HORIZON_DAYS), list],
  );
  return rows.map(toMark);
}

/** The data of the Follow-up page: three lists, their counts and how many are contacted. One bulk read. */
export async function loadFollowup(ctx: DeskCtx): Promise<FollowupResult> {
  const { store } = ctx;
  const today = businessDate(ctx, await loadSettings(store));
  const customers = await store.read<{ id: string; name: string; phone: string | null; barcode: string; photo_id: string | null; archived_at: number | null; anonymized_at: number | null }>(
    'SELECT id, name, phone, barcode, photo_id, archived_at, anonymized_at FROM customers',
  );
  const people: FollowupCustomer[] = customers.map((c) => ({ id: c.id, name: c.name, phone: c.phone, barcode: c.barcode, photoId: c.photo_id, archivedAt: c.archived_at, anonymizedAt: c.anonymized_at }));
  const data = await loadCustomerData(store);
  const marks = await loadMarks(store, today);
  return followupLists(people, data, marks, today);
}
