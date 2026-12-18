// Customers: create, edit, archive, anonymize, find and list (board 4).
// Debt and subscription state come from the derived views, never stored.
import { requireActive, requireOwner, storedRow, type Actor, type DeskCtx } from './ctx';
import { currentDay } from './cash';
import { businessDate } from './days';
import { latest, pickForCheckIn, type SubView } from './derive';
import { DeskError } from './errors';
import { endingOf, inactiveOf, markFor } from './followup';
import { debtOf, emptyData, loadCustomerData, viewsOf, type PaymentRow } from './queries';
import { loadMarks } from './reminders';
import { loadSettings } from './settings';
import type { DeskStore, Row } from './store';
import { barcodeCandidates, cleanInt, cleanPhone, cleanText, isRecord, normalizeBarcode, searchKey, toLatinDigits } from './text';

/** Shown in place of the name once `anonymized_at` is set (the UI translates it). */
export const DELETED_CUSTOMER_NAME = 'Deleted customer';

export interface CustomerRow {
  id: string;
  created_at: number;
  name: string;
  phone: string | null;
  gender: 'm' | 'f' | null;
  birth_year: number | null;
  photo_id: string | null;
  barcode: string;
  notes: string | null;
  azm_membership_id: string | null;
  source: string;
  source_id: string | null;
  archived_at: number | null;
  anonymized_at: number | null;
  updated_at: number;
}

/** Fields come from a form: `unknown`, checked here. */
export interface CustomerInput {
  name?: unknown;
  phone?: unknown;
  gender?: unknown;
  birth_year?: unknown;
  notes?: unknown;
}

interface Cleaned {
  name: string;
  phone: string | null;
  gender: 'm' | 'f' | null;
  birth_year: number | null;
  notes: string | null;
}

const empty = (v: unknown): boolean => v === undefined || v === null || v === '';

function cleanBirthYear(input: unknown, thisYear: number): number | null {
  if (empty(input)) return null;
  // A typed year may use Arabic digits.
  const value = typeof input === 'string' ? toLatinDigits(input.trim()) : input;
  const year = typeof value === 'string' ? (/^\d{1,4}$/.test(value) ? Number(value) : Number.NaN) : value;
  return cleanInt(year, 1900, thisYear, 'birth_year');
}

function clean(ctx: DeskCtx, input: unknown): Cleaned {
  if (!isRecord(input)) throw new DeskError('invalid');
  const gender = input.gender;
  if (!empty(gender) && gender !== 'm' && gender !== 'f') throw new DeskError('invalid', 'gender');
  return {
    name: cleanText(input.name, 80, 'name', { required: true }) ?? '',
    phone: empty(input.phone) ? null : cleanPhone(input.phone),
    gender: gender === 'm' || gender === 'f' ? gender : null,
    birth_year: cleanBirthYear(input.birth_year, new Date(ctx.clock()).getUTCFullYear()),
    notes: empty(input.notes) ? null : cleanText(input.notes, 500, 'notes'),
  };
}

const BARCODE = /^A\d{8}$/;
const MAX_BARCODE = 99_999_999;
export const formatBarcode = (n: number): string => `A${String(n).padStart(8, '0')}`;

/**
 * The next free `A` + 8 digits: after the counter in `meta` and after the
 * highest existing one (a restore without a snapshot has no counter).
 */
export async function nextBarcode(store: DeskStore): Promise<number> {
  const counter = Number(await store.getMeta('next_barcode'));
  const top = await store.read<{ m: string | null }>("SELECT max(barcode) AS m FROM customers WHERE barcode GLOB 'A[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'");
  const highest = top[0]?.m ?? null;
  let n = Math.max(Number.isSafeInteger(counter) && counter >= 1 ? counter : 1, highest !== null && BARCODE.test(highest) ? Number(highest.slice(1)) + 1 : 1);
  // An imported customer may already hold a number below the highest one.
  for (; n <= MAX_BARCODE; n += 1) {
    const taken = await store.read<{ n: number }>('SELECT count(*) AS n FROM customers WHERE barcode = ?', [formatBarcode(n)]);
    if (taken[0]?.n === 0) return n;
  }
  throw new DeskError('out_of_range', 'barcode');
}

/** Any active staff member may add a customer. */
export async function createCustomer(ctx: DeskCtx, actor: Actor, input: CustomerInput): Promise<{ id: string; barcode: string }> {
  requireActive(actor);
  const fields = clean(ctx, input);
  const n = await nextBarcode(ctx.store);
  const id = ctx.newId();
  const barcode = formatBarcode(n);
  await ctx.store.write(
    [
      {
        table: 'customers',
        action: 'insert',
        row: {
          id,
          staff_id: actor.staff.id,
          ...fields,
          photo_id: null,
          barcode,
          azm_membership_id: null,
          source: 'desk',
          source_id: null,
          archived_at: null,
          anonymized_at: null,
          updated_at: ctx.clock(),
        },
      },
    ],
    { meta: { next_barcode: String(n + 1) } },
  );
  return { id, barcode };
}

/** The stored row of a customer who can still be edited; anonymized ones read as missing. */
async function editable(store: DeskStore, id: string): Promise<Row> {
  const row = await storedRow(store, 'customers', id);
  if (row === null || row.anonymized_at !== null) throw new DeskError('not_found');
  return row;
}

async function updateRow(ctx: DeskCtx, actor: Actor, row: Row, changes: Row): Promise<void> {
  await ctx.store.write([{ table: 'customers', action: 'update', row: { ...row, ...changes, staff_id: actor.staff.id, updated_at: ctx.clock() } }]);
}

export async function updateCustomer(ctx: DeskCtx, actor: Actor, id: string, input: CustomerInput): Promise<void> {
  requireActive(actor);
  const fields = clean(ctx, input);
  const row = await editable(ctx.store, id);
  await updateRow(ctx, actor, row, { ...fields });
}

/**
 * Sets (or clears, with null) the member's photo. A new photo always has a NEW
 * id: a file is never overwritten, so a late upload can't replace a newer
 * photo. Returns the photo id the member had before, for the caller to clean up.
 */
export async function setCustomerPhoto(ctx: DeskCtx, actor: Actor, customerId: string, photoId: string | null): Promise<string | null> {
  requireActive(actor);
  if (photoId !== null && (typeof photoId !== 'string' || photoId.length < 1 || photoId.length > 64)) throw new DeskError('invalid', 'photo');
  const row = await editable(ctx.store, customerId);
  const previous = typeof row.photo_id === 'string' ? row.photo_id : null;
  await updateRow(ctx, actor, row, { photo_id: photoId });
  return previous;
}

export async function archiveCustomer(ctx: DeskCtx, actor: Actor, id: string): Promise<void> {
  requireActive(actor);
  const row = await editable(ctx.store, id);
  await updateRow(ctx, actor, row, { archived_at: ctx.clock() });
}

export async function unarchiveCustomer(ctx: DeskCtx, actor: Actor, id: string): Promise<void> {
  requireActive(actor);
  const row = await editable(ctx.store, id);
  await updateRow(ctx, actor, row, { archived_at: null });
}

/**
 * "Delete" a customer: personal data goes, money rows stay. The barcode is
 * kept (it is unique) but `findByBarcode` treats it as unknown.
 */
export async function anonymizeCustomer(ctx: DeskCtx, actor: Actor, id: string): Promise<{ photoId: string | null }> {
  requireOwner(actor);
  const row = await storedRow(ctx.store, 'customers', id);
  if (row === null) throw new DeskError('not_found');
  if (row.anonymized_at !== null) return { photoId: null };
  const photoId = typeof row.photo_id === 'string' ? row.photo_id : null;
  await updateRow(ctx, actor, row, {
    name: DELETED_CUSTOMER_NAME,
    phone: null,
    photo_id: null,
    notes: null,
    birth_year: null,
    gender: null,
    azm_membership_id: null,
    anonymized_at: ctx.clock(),
  });
  // The caller deletes the local photo (photos.ts: `anonymizeMember`).
  return { photoId };
}

const COLUMNS =
  'id, created_at, name, phone, gender, birth_year, photo_id, barcode, notes, azm_membership_id, source, source_id, archived_at, anonymized_at, updated_at';

export async function getCustomer(store: DeskStore, id: string): Promise<CustomerRow | null> {
  const rows = await store.read<CustomerRow>(`SELECT ${COLUMNS} FROM customers WHERE id = ?`, [id]);
  return rows[0] ?? null;
}

/** A customer the desk can check in: not archived, not anonymized. */
export const isLive = (c: CustomerRow): boolean => c.archived_at === null && c.anonymized_at === null;

export async function findByBarcode(store: DeskStore, code: string): Promise<CustomerRow | null> {
  for (const barcode of barcodeCandidates(code)) {
    const rows = await store.read<CustomerRow>(`SELECT ${COLUMNS} FROM customers WHERE barcode = ?`, [barcode]);
    const row = rows[0];
    if (row !== undefined && isLive(row)) return row;
  }
  return null;
}

export type CustomerFilter = 'all' | 'active' | 'expiring' | 'expired' | 'debt';
const FILTERS: CustomerFilter[] = ['all', 'active', 'expiring', 'expired', 'debt'];

export interface CustomerSummary {
  id: string;
  name: string;
  phone: string | null;
  barcode: string;
  photoId: string | null;
  /** The subscription to show: the one a check-in would use, else the latest. */
  subscription: { id: string; name: string; view: SubView } | null;
  debt: number;
  credit: number;
  /** Found by a search only: shown under `all`, not counted, so it can be unarchived. */
  archived: boolean;
}

/**
 * Anonymized customers are left out. Archived ones are left out too, except
 * that a search finds them (under `all` only, not counted) so they can be
 * opened and unarchived. `counts` follow the search (they say how many of the
 * matches fall in each tab); `limit` only cuts `rows`.
 */
export async function listCustomers(
  ctx: DeskCtx,
  opts: { query?: string; filter?: CustomerFilter; limit?: number } = {},
): Promise<{ rows: CustomerSummary[]; counts: Record<CustomerFilter, number> }> {
  const { store } = ctx;
  const today = businessDate(ctx, await loadSettings(store));
  const query = (opts.query ?? '').trim();
  const customers = await store.read<CustomerRow>(
    `SELECT ${COLUMNS} FROM customers WHERE anonymized_at IS NULL AND (archived_at IS NULL OR ? = 1)`,
    [query === '' ? 0 : 1],
  );
  const data = await loadCustomerData(store);

  const key = searchKey(query);
  const barcodeQuery = normalizeBarcode(query);
  const keysQuery = barcodeCandidates(query)[1] ?? barcodeQuery;
  const digits = toLatinDigits(query).replace(/\D/g, '');
  const rank = (c: CustomerRow): number | null => {
    if (query === '') return 0;
    if (c.barcode === barcodeQuery || c.barcode === keysQuery) return 0;
    const name = searchKey(c.name);
    if (key !== '' && name.startsWith(key)) return 1;
    const phone = (c.phone ?? '').replace(/\D/g, '');
    if ((key !== '' && name.includes(key)) || (digits.length >= 3 && phone.includes(digits)) || c.barcode.startsWith(barcodeQuery)) return 2;
    return null;
  };

  const counts: Record<CustomerFilter, number> = { all: 0, active: 0, expiring: 0, expired: 0, debt: 0 };
  const matched: { rank: number; summary: CustomerSummary; tabs: CustomerFilter[]; name: string }[] = [];
  for (const c of customers) {
    const r = rank(c);
    if (r === null) continue;
    const d = data.get(c.id) ?? emptyData();
    const all = viewsOf(d, today);
    const views = all.filter((v) => v.status !== 'voided');
    const picked = pickForCheckIn(views);
    const shown = picked ?? latest(views);
    const debt = debtOf(d, all);
    const archived = c.archived_at !== null;
    const tabs: CustomerFilter[] = ['all'];
    if (archived) {
      // Listed for the search, never counted in a tab.
    } else if (picked !== null) {
      tabs.push('active');
      // The shared definition (followup.ts): ends in 7 days and no renewal.
      if (endingOf(views, today) !== null) tabs.push('expiring');
    } else if (shown?.status === 'expired' || shown?.status === 'no_sessions') tabs.push('expired');
    if (!archived && debt.debt > 0) tabs.push('debt');
    if (!archived) for (const t of tabs) counts[t] += 1;
    const sub = d.subscriptions.find((s) => s.id === shown?.id);
    matched.push({
      rank: r,
      name: c.name,
      tabs,
      summary: {
        id: c.id,
        name: c.name,
        phone: c.phone,
        barcode: c.barcode,
        photoId: c.photo_id,
        subscription: shown === null || sub === undefined ? null : { id: shown.id, name: sub.pkg_name, view: shown },
        debt: debt.debtShown,
        credit: debt.credit,
        archived,
      },
    });
  }

  const filter = opts.filter ?? 'all';
  if (!FILTERS.includes(filter)) throw new DeskError('invalid', 'filter');
  const rows = matched
    .filter((m) => m.tabs.includes(filter))
    .sort((a, b) => a.rank - b.rank || a.name.localeCompare(b.name) || a.summary.id.localeCompare(b.summary.id))
    .slice(0, opts.limit ?? 200)
    .map((m) => m.summary);
  return { rows, counts };
}

export interface CustomerOverview {
  customer: CustomerRow;
  /** Newest first, voided ones included (status `voided`). */
  subscriptions: { id: string; name: string; agreedPrice: number; /** null = unlimited. */ pkgSessions: number | null; view: SubView }[];
  debt: number;
  credit: number;
  checkInsThisMonth: number;
  /** Newest first, at most 100. */
  payments: PaymentRow[];
}

export async function customerOverview(ctx: DeskCtx, id: string): Promise<CustomerOverview | null> {
  const customer = await getCustomer(ctx.store, id);
  if (customer === null) return null;
  const today = businessDate(ctx, await loadSettings(ctx.store));
  const data = (await loadCustomerData(ctx.store, [id])).get(id) ?? emptyData();
  const views = viewsOf(data, today);
  const debt = debtOf(data, views);
  const month = today.slice(0, 7);
  const counted = await ctx.store.read<{ n: number }>(
    `SELECT count(*) AS n FROM check_ins c
      WHERE c.customer_id = ? AND c.result IN ('ok', 'override') AND c.business_date >= ? AND c.business_date <= ?
        AND NOT EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id)`,
    [id, `${month}-01`, `${month}-31`],
  );
  const subscriptions = views
    .map((view) => {
      const sub = data.subscriptions.find((s) => s.id === view.id);
      return { id: view.id, name: sub?.pkg_name ?? '', agreedPrice: sub?.agreed_price ?? 0, pkgSessions: sub?.pkg_sessions ?? null, view };
    })
    .sort((a, b) => b.view.startDate.localeCompare(a.view.startDate) || b.view.createdAt - a.view.createdAt || b.id.localeCompare(a.id));
  const payments = [...data.payments].sort((a, b) => b.created_at - a.created_at || b.id.localeCompare(a.id)).slice(0, 100);
  return { customer, subscriptions, debt: debt.debtShown, credit: debt.credit, checkInsThisMonth: counted[0]?.n ?? 0, payments };
}

export interface TodayStats {
  /** Live (not voided) ok / override check-ins today. */
  checkedIn: number;
  /** Customers with an active subscription (the one a check-in would use). */
  active: number;
  /** Of those, ending in the next 7 days with no renewal (the "Ending soon" list of the Follow-up page). */
  expiringWeek: number;
  /** Of those, the ones with a "contacted" mark. */
  expiringContacted: number;
  /** Of the active ones, the "Stopped coming" list of the Follow-up page (no visit for 10 days or more; not the ones ending soon). */
  inactiveCount: number;
  /** Live customers by the status of their current subscription (`pickForCheckIn ?? latest`). */
  subs: { all: number; active: number; frozen: number; expired: number; no_sessions: number };
  /** Live customers (the empty state of the Today page). */
  members: number;
}

/** The numbers of the Today page: one bulk pass, never a query per customer. */
export async function todayStats(ctx: DeskCtx): Promise<TodayStats> {
  const { store } = ctx;
  const today = businessDate(ctx, await loadSettings(store));
  const customers = (await store.read<CustomerRow>(`SELECT ${COLUMNS} FROM customers WHERE archived_at IS NULL AND anonymized_at IS NULL`)).filter(isLive);
  const data = await loadCustomerData(store);
  const marks = await loadMarks(store, today, 'expiring');
  const subs = { all: 0, active: 0, frozen: 0, expired: 0, no_sessions: 0 };
  let active = 0;
  let expiringWeek = 0;
  let expiringContacted = 0;
  let inactiveCount = 0;
  for (const c of customers) {
    const views = viewsOf(data.get(c.id) ?? emptyData(), today).filter((v) => v.status !== 'voided');
    const picked = pickForCheckIn(views);
    const shown = picked ?? latest(views);
    if (shown === null) continue;
    subs.all += 1;
    if (picked !== null) {
      active += 1;
      subs.active += 1;
      const ending = endingOf(views, today);
      if (ending !== null) {
        expiringWeek += 1;
        if (markFor(marks, 'expiring', c.id, ending.current.id, today) !== null) expiringContacted += 1;
      } else if (inactiveOf(views, data.get(c.id)?.lastVisit ?? null, today) !== null) inactiveCount += 1;
    } else if (shown.status === 'frozen' || shown.status === 'expired' || shown.status === 'no_sessions') subs[shown.status] += 1;
  }
  const counted = await store.read<{ n: number }>(
    `SELECT count(*) AS n FROM check_ins c
      WHERE c.business_date = ? AND c.result IN ('ok', 'override')
        AND NOT EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id)`,
    [await currentDay(ctx, await loadSettings(store))],
  );
  return { checkedIn: counted[0]?.n ?? 0, active, expiringWeek, expiringContacted, inactiveCount, subs, members: customers.length };
}
