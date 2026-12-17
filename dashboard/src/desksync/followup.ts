// The four follow-up lists, ONE definition (docs/designs/renewals_followup.md
// 6.1, docs/designs/retention_insights.md K1): who ends in the next 7 days and
// has not renewed, who ended in the last 30 days and has not come back, who owes
// money, who has a running subscription and has not come for 10 days. Pure: rows in, lists out.
// `supabase/tests/fixtures/followup_cases.json` and `debt_cases.json` run on
// this module now and on the SQL implementation (N2b) later.
import { addDays, daysBetween } from './days';
import { pickForCheckIn, type SubView } from './derive';
import { debtOf, viewsOf, type CustomerData } from './queries';

export type FollowupList = 'expiring' | 'expired' | 'debt' | 'inactive';
export const FOLLOWUP_LISTS: readonly FollowupList[] = ['expiring', 'expired', 'debt', 'inactive'];

/** `expiring`: ends today through today + 6. */
export const EXPIRING_DAYS = 7;
/** `expired`: ended in the last 30 days (today - 30 through yesterday). */
export const EXPIRED_DAYS = 30;
/** A `debt` mark counts for this many days: the day it was made and the six after. */
export const DEBT_MARK_DAYS = 7;
/** `inactive`: no visit for this many days (and the subscription is at least this old). */
export const INACTIVE_DAYS = 10;
/** An `inactive` mark counts like a debt mark: the day it was made and the six after. */
export const INACTIVE_MARK_DAYS = 7;

export interface FollowupCustomer {
  id: string;
  name: string;
  phone: string | null;
  barcode: string;
  photoId: string | null;
  archivedAt: number | null;
  anonymizedAt: number | null;
}

/** A contacted mark (a `reminders` row), with the staff member's name when known. */
export interface FollowupMark {
  id: string;
  customerId: string;
  list: FollowupList;
  subscriptionId: string | null;
  channel: 'whatsapp' | 'other';
  businessDate: string;
  createdAt: number;
  staffId: string | null;
  staffName: string | null;
}

export interface FollowupRow {
  customerId: string;
  name: string;
  phone: string | null;
  barcode: string;
  photoId: string | null;
  archived: boolean;
  /** Anonymized: no name, no phone, no button (the UI says "Deleted member"). */
  deleted: boolean;
  list: FollowupList;
  /** The subscription the row is about (null for `debt`). `inactive`: the running one. */
  subscriptionId: string | null;
  packageName: string | null;
  /** `expiring`: the last day of cover. `expired`: the day it ended. `inactive`: the running subscription's last day. `debt`: null. */
  endDate: string | null;
  /** `expiring`: days left (0 = ends today). `expired`: days since it ended. `inactive`: days since the last visit. `debt`: null. */
  days: number | null;
  /** Piastres, > 0 for the `debt` list, else what the member owes (0 when nothing). */
  debt: number;
  lastVisit: string | null;
  contacted: FollowupMark | null;
}

export interface FollowupResult {
  today: string;
  lists: Record<FollowupList, FollowupRow[]>;
  counts: Record<FollowupList, number>;
  contacted: Record<FollowupList, number>;
}

interface Ending {
  current: SubView;
}

const live = (views: SubView[]): SubView[] => views.filter((v) => v.status !== 'voided');
const covering = (v: SubView): boolean => v.status === 'active' || v.status === 'frozen' || v.status === 'not_started';

/**
 * Ending soon (1-4 of 6.1): the subscription a check-in would use ends in
 * [today, today + 6] and no other live subscription renews it.
 */
export function endingOf(liveViews: SubView[], today: string): Ending | null {
  const current = pickForCheckIn(liveViews);
  if (current === null || current.endDate === null) return null;
  if (current.endDate < today || current.endDate > addDays(today, EXPIRING_DAYS - 1)) return null;
  const end = current.endDate;
  const renewed = liveViews.some((v) => v.id !== current.id && (v.status === 'not_started' || v.status === 'frozen' || (v.status === 'active' && v.endDate !== null && v.endDate > end)));
  return renewed ? null : { current };
}

/**
 * Ended, not renewed (1-4 of 6.1): nothing covers, and the real last day of
 * cover (an `expired` subscription's end date, the day of the last session of a
 * `no_sessions` one) is in [today - 30, today - 1]. Returns the subscription
 * that ended last and that day.
 */
export function endedOf(liveViews: SubView[], lastUse: ReadonlyMap<string, string>, today: string): { view: SubView; ended: string } | null {
  if (liveViews.some(covering)) return null;
  let best: { view: SubView; ended: string } | null = null;
  for (const v of liveViews) {
    const ended = v.status === 'expired' ? v.endDate : v.status === 'no_sessions' ? (lastUse.get(v.id) ?? null) : null;
    if (ended === null) continue;
    if (best === null || ended > best.ended || (ended === best.ended && (v.startDate > best.view.startDate || (v.startDate === best.view.startDate && v.id > best.view.id)))) best = { view: v, ended };
  }
  if (best === null) return null;
  return best.ended >= addDays(today, -EXPIRED_DAYS) && best.ended <= addDays(today, -1) ? best : null;
}

/**
 * Stopped coming (K1): the running subscription (the one a check-in would use)
 * has seen no visit for 10 days or more. `days` counts from the last visit, or
 * from the start of the subscription when the visit is older than it (a renewal)
 * or there is none. Not for a member already in the ending list.
 */
export function inactiveOf(liveViews: SubView[], lastVisit: string | null, today: string): { current: SubView; days: number } | null {
  const current = pickForCheckIn(liveViews);
  if (current === null || current.status !== 'active') return null;
  if (current.startDate > addDays(today, -INACTIVE_DAYS)) return null;
  const since = lastVisit !== null && lastVisit > current.startDate ? lastVisit : current.startDate;
  const days = daysBetween(since, today);
  return days >= INACTIVE_DAYS ? { current, days } : null;
}

/** The mark that counts for a row (6.2), or null: the newest one of the same list and subscription; a debt mark only for 7 days, an `inactive` one (of the same subscription) too. */
export function markFor(marks: readonly FollowupMark[], list: FollowupList, customerId: string, subscriptionId: string | null, today: string): FollowupMark | null {
  let best: FollowupMark | null = null;
  for (const m of marks) {
    if (m.customerId !== customerId || m.list !== list) continue;
    if (list === 'debt' ? daysBetween(m.businessDate, today) >= DEBT_MARK_DAYS : m.subscriptionId !== subscriptionId) continue;
    if (list === 'inactive' && daysBetween(m.businessDate, today) >= INACTIVE_MARK_DAYS) continue;
    if (best === null || m.createdAt > best.createdAt || (m.createdAt === best.createdAt && m.id > best.id)) best = m;
  }
  return best;
}

/** Everything the four lists need, in a handful of bulk rows (see `queries.ts loadCustomerData`). */
export function followupLists(customers: readonly FollowupCustomer[], data: ReadonlyMap<string, CustomerData>, marks: readonly FollowupMark[], today: string): FollowupResult {
  const lists: Record<FollowupList, FollowupRow[]> = { expiring: [], expired: [], debt: [], inactive: [] };
  const byCustomer = new Map<string, FollowupMark[]>();
  for (const m of marks) byCustomer.set(m.customerId, [...(byCustomer.get(m.customerId) ?? []), m]);

  for (const c of customers) {
    const d = data.get(c.id);
    if (d === undefined) continue;
    const all = viewsOf(d, today);
    const views = live(all);
    const mine = byCustomer.get(c.id) ?? [];
    const names = new Map(d.subscriptions.map((s) => [s.id, s.pkg_name]));
    const deleted = c.anonymizedAt !== null;
    const archived = c.archivedAt !== null;
    const debt = debtOf(d, all).debt;
    const base = {
      customerId: c.id,
      name: deleted ? '' : c.name,
      phone: deleted ? null : c.phone,
      barcode: c.barcode,
      photoId: deleted ? null : c.photoId,
      archived,
      deleted,
      lastVisit: d.lastVisit,
    };

    if (!archived && !deleted) {
      const ending = endingOf(views, today);
      if (ending !== null) {
        const v = ending.current;
        lists.expiring.push({ ...base, list: 'expiring', subscriptionId: v.id, packageName: names.get(v.id) ?? null, endDate: v.endDate, days: v.endDate === null ? null : daysBetween(today, v.endDate), debt: Math.max(0, debt), contacted: markFor(mine, 'expiring', c.id, v.id, today) });
      } else {
        const idle = inactiveOf(views, d.lastVisit, today);
        if (idle !== null) {
          const v = idle.current;
          lists.inactive.push({ ...base, list: 'inactive', subscriptionId: v.id, packageName: names.get(v.id) ?? null, endDate: v.endDate, days: idle.days, debt: Math.max(0, debt), contacted: markFor(mine, 'inactive', c.id, v.id, today) });
        }
      }
      const ended = endedOf(views, d.lastUse, today);
      if (ended !== null) {
        lists.expired.push({ ...base, list: 'expired', subscriptionId: ended.view.id, packageName: names.get(ended.view.id) ?? null, endDate: ended.ended, days: daysBetween(ended.ended, today), debt: Math.max(0, debt), contacted: markFor(mine, 'expired', c.id, ended.view.id, today) });
      }
    }
    if (debt > 0) {
      const shown = [...views].sort((a, b) => b.startDate.localeCompare(a.startDate) || b.createdAt - a.createdAt || b.id.localeCompare(a.id))[0];
      lists.debt.push({ ...base, list: 'debt', subscriptionId: null, packageName: shown === undefined ? null : (names.get(shown.id) ?? null), endDate: null, days: null, debt, contacted: markFor(mine, 'debt', c.id, null, today) });
    }
  }

  const byName = (a: FollowupRow, b: FollowupRow): number => a.name.localeCompare(b.name) || a.customerId.localeCompare(b.customerId);
  lists.expiring.sort((a, b) => (a.endDate ?? '').localeCompare(b.endDate ?? '') || byName(a, b));
  lists.expired.sort((a, b) => (b.endDate ?? '').localeCompare(a.endDate ?? '') || byName(a, b));
  lists.debt.sort((a, b) => b.debt - a.debt || byName(a, b));
  lists.inactive.sort((a, b) => (b.days ?? 0) - (a.days ?? 0) || byName(a, b));

  const counts = { expiring: lists.expiring.length, expired: lists.expired.length, debt: lists.debt.length, inactive: lists.inactive.length };
  const contacted = {
    expiring: lists.expiring.filter((r) => r.contacted !== null).length,
    expired: lists.expired.filter((r) => r.contacted !== null).length,
    debt: lists.debt.filter((r) => r.contacted !== null).length,
    inactive: lists.inactive.filter((r) => r.contacted !== null).length,
  };
  return { today, lists, counts, contacted };
}
