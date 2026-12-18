import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError, isMissingFunction } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import type { FollowupList } from '../desksync/followup';
import { isGymId } from '../gyms/gyms';
import { BODY_MAX, TITLE_MAX, cleanAnnounce, codePoints } from './announceText';
import { cleanRequestText } from './requestText';

// The owner's side of Azm Desk (migrations 0035 and 0036, design
// docs/designs/gym_desk.md §6.4): the front-desk PC (pairing, lock, status),
// the records held from an old PC, and the report and alert RPCs that the
// Today and Alerts pages use. The database decides who may call each one;
// this file asks, and parses every reply defensively: a reply of the wrong
// shape is a typed failure (`server`, reason `bad_reply`), never a crash.
// Money is integer piastres. No customer name or phone is ever in a reply.

// ---------------------------------------------------------------- shapes ----
// (Member requests and the pay options, migration 0048, are at the end of this block.)

export type DeskState = 'active' | 'retired' | 'revoked';

/** One PC of the gym, as gym_desk_status lists it (never the key). */
export interface DeskEntry {
  readonly id: string;
  readonly deviceName: string;
  readonly status: DeskState;
  readonly pairedAt: Date | null;
  readonly lastSeenAt: Date | null;
  /** Records from this PC waiting for the owner's decision. */
  readonly held: number;
  readonly rejected: number;
  readonly blocked: number;
}

/** A pairing code: 8 characters of the server's alphabet. The 10 minutes start when it arrives. */
export interface PairingCode {
  readonly code: string;
  readonly expiresAt: Date;
}

/** What the owner may know about the gym's check-in QR: never the code itself. */
export interface CheckinCodeInfo {
  readonly exists: boolean;
  readonly rotatedAt: Date | null;
  readonly farAlert: boolean;
}

/** A new check-in code, shown once (16 characters of the server's alphabet). */
export interface CheckinCode {
  readonly code: string;
  readonly rotatedAt: Date;
}

export interface HeldTx {
  readonly txId: string;
  readonly deviceName: string;
  readonly receivedAt: Date | null;
  readonly ops: number;
  readonly tables: Readonly<Record<string, number>>;
  readonly paymentTotal: number;
}

export type Method = 'cash' | 'card' | 'wallet' | 'transfer';
export const METHODS: readonly Method[] = ['cash', 'card', 'wallet', 'transfer'];

export const ALERT_KINDS = [
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit', 'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local', 'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary', 'member_request', 'door_code_changed',
] as const;
export type AlertKind = (typeof ALERT_KINDS)[number];

export interface AttentionAlert {
  readonly id: number;
  readonly kind: AlertKind;
  readonly at: Date;
  readonly staffName: string | null;
  readonly amount: number | null;
  readonly reason: string | null;
}

export interface ReportToday {
  /** The active desk's last sync, or null. */
  readonly asOf: Date | null;
  readonly desk: { readonly state: 'active' | 'none'; readonly deviceName: string | null; readonly lastSeenAt: Date | null };
  /** The gym's business date, YYYY-MM-DD. */
  readonly date: string;
  readonly moneyIn: { readonly total: number; readonly subscriptions: number; readonly sales: number; readonly collections: number; readonly byMethod: Readonly<Record<Method, number>> };
  readonly refunds: number;
  readonly moneyOut: number;
  readonly cash: { readonly open: boolean; readonly expected: number | null; readonly openedAt: Date | null; readonly staffName: string | null };
  readonly checkIns: { readonly today: number; readonly yesterday: number; /** 24 counts, hour 0 first, in the gym's clock. */ readonly byHour: readonly number[] };
  readonly newSubscriptions: { readonly total: number; readonly renewals: number; readonly new: number };
  readonly expiringWeek: number;
  readonly debts: { readonly total: number; readonly customers: number };
  /** Up to 3 of today's unseen alerts. */
  readonly attention: readonly AttentionAlert[];
}

/**
 * The owner's weekly summary (migration 0047): the week that ended, Saturday to Friday.
 * Money in piastres, counts as whole numbers; no name, phone or id of a person.
 */
export interface WeeklySummary {
  /** YYYY-MM-DD, the Saturday the week started. */
  readonly weekStart: string;
  /** YYYY-MM-DD, the Friday it ended. */
  readonly weekEnd: string;
  /** The desk's last sync when the summary was made, or null. */
  readonly asOf: Date | null;
  readonly moneyIn: number;
  readonly prevMoneyIn: number;
  /** Whole percent against the week before; null when that week had no money in. */
  readonly changePct: number | null;
  readonly net: number;
  readonly newSubs: number;
  readonly renewals: number;
  /** Members with a running subscription who stopped coming. */
  readonly inactive: number;
  /** Closed cash sessions with a difference over the alert setting. */
  readonly flagged: number;
}

export interface GymAlert {
  readonly id: number;
  readonly kind: AlertKind;
  readonly at: Date;
  readonly staffName: string | null;
  readonly amount: number | null;
  readonly reason: string | null;
  /** Ids and counters only. */
  readonly refs: Readonly<Record<string, string | number | boolean>>;
  readonly seen: boolean;
}

export interface AlertsPage {
  readonly alerts: readonly GymAlert[];
  /** The page after this one starts below this id; null when there is none. */
  readonly next: number | null;
  readonly unseen: number;
  /** Records from the old PC waiting for the owner (0 for a captain). */
  readonly held: number;
}

/** One day of a range report (piastres). */
export interface RangeDay {
  readonly date: string;
  readonly in: number;
  readonly refunds: number;
  readonly out: number;
  readonly net: number;
}

export interface CashSession {
  readonly openedAt: Date;
  readonly closedAt: Date;
  /** The business date of the opening, YYYY-MM-DD. */
  readonly businessDate: string;
  readonly staffName: string | null;
  readonly expected: number;
  readonly counted: number;
  readonly difference: number;
  readonly flagged: boolean;
  /** Free text, owner only: absent (undefined) for a captain. */
  readonly note: string | null | undefined;
}

/** The previous period's totals (migration 0038). */
export interface RangePrevious {
  readonly from: string;
  readonly to: string;
  readonly moneyIn: number;
  readonly refunds: number;
  readonly moneyOut: number;
  readonly net: number;
  readonly subscriptions: number;
}

/** report_range (migration 0038): money by date range. No customer name, phone or id. */
export interface ReportRange {
  readonly asOf: Date | null;
  readonly from: string;
  readonly to: string;
  /** The gym's IANA zone. */
  readonly timeZone: string;
  readonly moneyIn: { readonly total: number; readonly subscriptions: number; readonly sales: number; readonly collections: number; readonly byMethod: Readonly<Record<Method, number>> };
  readonly refunds: { readonly total: number; readonly byMethod: Readonly<Record<Method, number>> };
  readonly moneyOut: {
    readonly total: number;
    readonly stockPurchases: number;
    /** Owner only: null for a captain (the server leaves the key out). */
    readonly byCategory: readonly { readonly category: string; readonly amount: number }[] | null;
  };
  readonly net: number;
  readonly days: readonly RangeDay[];
  readonly subscriptions: { readonly count: number; readonly new: number; readonly renewals: number; readonly value: number; readonly byPackage: readonly { readonly package: string; readonly count: number; readonly value: number }[] };
  readonly products: readonly { readonly name: string; readonly qty: number; readonly revenue: number }[];
  readonly cashSessions: readonly CashSession[];
  readonly cashSessionsTruncated: boolean;
  /** Null when there is no room before the first valid day. */
  readonly previous: RangePrevious | null;
}


/** The four follow-up lists (migrations 0042 and 0046, docs/designs/renewals_followup.md, retention_insights.md). */
export const FOLLOWUP_LISTS: readonly FollowupList[] = ['expiring', 'expired', 'debt', 'inactive'];
/** followup_list gives an owner at most this many rows. */
export const FOLLOWUP_CAP = 500;

/** The newest contacted mark of a row (made on the desk). */
export interface FollowupContact {
  readonly at: Date;
  readonly staffName: string | null;
  readonly channel: 'whatsapp' | 'other';
}

/** One member to follow up. Owner only: a captain never gets rows. */
export interface FollowupItem {
  readonly customerId: string;
  /** '' for a deleted (anonymized) member. */
  readonly name: string;
  readonly phone: string | null;
  readonly packageName: string | null;
  /** `expiring`: the last day of cover; `expired`: the day it ended; `inactive`: the running subscription's last day; `debt`: null. */
  readonly endDate: string | null;
  /** `expiring`: days left; `expired`: days since; `inactive`: days since the last visit; `debt`: null. */
  readonly days: number | null;
  /** Piastres. */
  readonly debt: number;
  readonly lastVisit: string | null;
  readonly archived: boolean;
  readonly deleted: boolean;
  readonly contacted: FollowupContact | null;
}

/** followup_list: the counts for everyone allowed, the rows and templates for the owner only. */
export interface FollowupReply {
  readonly date: string;
  readonly asOf: Date | null;
  readonly list: FollowupList;
  readonly counts: Readonly<Record<FollowupList, number>>;
  readonly contacted: Readonly<Record<FollowupList, number>>;
  /** Null for a captain (the server leaves the keys out). */
  readonly detail: {
    readonly rows: readonly FollowupItem[];
    readonly total: number;
    readonly truncated: boolean;
    readonly templates: Readonly<Partial<Record<FollowupList, string>>>;
  } | null;
}

// ------------------------------------------------------- announcements ----
// Migration 0044 (docs/designs/gym_announcements.md): the owner writes a title and a
// message for the gym's members; the app shows it. Text is plain text everywhere.

export const AUDIENCES = ['all', 'running', 'ended'] as const;
export type Audience = (typeof AUDIENCES)[number];
/** A page of the owner's announcements, as the server cuts it. */
export const ANNOUNCEMENTS_PAGE_SIZE = 20;

/** What each audience would reach now; `linked` is the members with a gym card link. */
export interface AnnounceReach {
  readonly all: number;
  readonly running: number;
  readonly ended: number;
  readonly linked: number;
  /** Members with notifications on in the app (migration 0045); 0 when the server has no such count. */
  readonly withPush: number;
  /** The gym's time zone (IANA), for "you can send again at". */
  readonly timeZone: string;
}

/** The answer of gym_announce: sent, or a reason that is not a server error. */
export type AnnounceResult =
  | { readonly ok: true; readonly id: string; readonly recipients: number; readonly createdAt: Date }
  | { readonly ok: false; readonly error: 'invalid_text'; readonly field: 'title' | 'body' }
  | { readonly ok: false; readonly error: 'invalid_audience' | 'no_recipients' | 'too_many_recipients' }
  | { readonly ok: false; readonly error: 'too_many'; readonly retryAt: Date };

/** The answer of the test send (notify_members): sent to the owner's own phones, or a reason it was not. */
export type TestAnnouncementResult =
  | { readonly ok: true; readonly devices: number; readonly sent: number }
  | { readonly ok: false; readonly error: 'forbidden' | 'no_devices' | 'push_off' | 'invalid' }
  | { readonly ok: false; readonly error: 'throttled'; readonly retryAt: Date };

export type PushState = 'none' | 'sending' | 'sent' | 'failed';

export interface AnnouncementItem {
  readonly id: string;
  readonly title: string;
  readonly body: string;
  readonly audience: Audience;
  readonly recipients: number;
  readonly createdAt: Date;
  /** The server's own text of the time: the cursor of the next page (a Date would lose microseconds). */
  readonly cursor: string;
  readonly push: { readonly state: PushState; readonly sent: number | null; readonly failed: number | null };
}

export interface AnnouncementsPage {
  readonly items: readonly AnnouncementItem[];
  readonly more: boolean;
}

/** The server's limits (migration 0038). */
export const RANGE_MAX_DAYS = 366;
export const RANGE_MIN_DATE = '2020-01-01';

// ---- member requests (migration 0048, docs/designs/member_requests.md) ----

export const REQUEST_KINDS = ['renew', 'freeze'] as const;
export type RequestKind = (typeof REQUEST_KINDS)[number];
export const REQUEST_STATUSES = ['pending', 'checking', 'accepted', 'declined', 'cancelled', 'expired', 'done', 'failed', 'closed'] as const;
export type RequestStatus = (typeof REQUEST_STATUSES)[number];
export type RequestFilter = 'open' | 'closed';
export const REQUESTS_PAGE_SIZE = 20;
/** The longest decline reason, checking note or closing note. */
export const REQUEST_TEXT_MAX = 200;

/** One request of a member. The name and phone are the desk's; the payer and the reference are what the member typed: personal data, shown as text and never logged. */
export interface MemberRequest {
  readonly id: string;
  readonly kind: RequestKind;
  readonly status: RequestStatus;
  readonly createdAt: Date;
  /** The server's own timestamp string, used as the paging cursor. */
  readonly cursor: string;
  readonly closedAt: Date | null;
  readonly name: string | null;
  readonly phone: string | null;
  readonly packageName: string | null;
  readonly price: number | null;
  readonly method: 'transfer' | 'wallet' | null;
  readonly payer: string | null;
  readonly reference: string | null;
  /** The date (`YYYY-MM-DD`) of another request of the gym with the same reference in the last 12 months. */
  readonly referenceSeenOn: string | null;
  readonly reason: string | null;
  readonly decidedBy: string | null;
  readonly declineReason: string | null;
  readonly checkingNote: string | null;
  readonly failCode: string | null;
  readonly closeNote: string | null;
}

export interface RequestsPage {
  readonly items: readonly MemberRequest[];
  readonly more: boolean;
}

/** What an answer to a request says: done, or one of the server's codes. */
export type RequestAnswer = { readonly ok: true } | { readonly ok: false; readonly error: 'not_found' | 'already_decided' | 'not_open' | 'bad_text' };

/** How members pay (migration 0048). Blank text is `null`. */
export interface PayOptions {
  readonly instapay: string | null;
  readonly wallet: string | null;
  readonly note: string | null;
  readonly renewEnabled: boolean;
  readonly freezeEnabled: boolean;
}

export type PayOptionsAnswer = { readonly ok: true } | { readonly ok: false; readonly error: 'bad_instapay' | 'bad_wallet' | 'bad_note' | 'bad_switch' };

export const ALERTS_PAGE_SIZE = 50;
export const MAX_SEEN_IDS = 200;

// --------------------------------------------------------------- parsing ----

const MAX_MONEY = 1_000_000_000_000;
const KIND_SET: ReadonlySet<string> = new Set(ALERT_KINDS);
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}(?::?\d{2})?)$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
/** The server's code alphabet (private.generate_code): no 0, 1, I, L, O. */
const CODE = /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{8}$/;
const CHECKIN_CODE = /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$/;
const TABLE_NAME = /^[a-z_]{1,40}$/;

const bad = (): never => {
  throw new CodedError('XX000', 'bad_reply');
};

const record = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : bad());
const list = (value: unknown): unknown[] => (Array.isArray(value) ? (value as unknown[]) : bad());
const int = (value: unknown, min = 0, max = MAX_MONEY): number => (typeof value === 'number' && Number.isSafeInteger(value) && value >= min && value <= max ? value : bad());
const when = (value: unknown): Date => {
  if (typeof value !== 'string' || !ISO.test(value)) return bad();
  const at = new Date(value);
  return Number.isNaN(at.getTime()) ? bad() : at;
};
const whenOrNull = (value: unknown): Date | null => (value === null || value === undefined ? null : when(value));
/** Free text from a staff member: plain text only, trimmed, capped. Anything else is dropped to null. */
const textOrNull = (value: unknown, max: number): string | null => (typeof value === 'string' && value.length > 0 ? value.slice(0, max) : null);

const DESK_STATES: readonly string[] = ['active', 'retired', 'revoked'];

export function toDeskEntry(raw: unknown): DeskEntry {
  const row = record(raw);
  const { id, status } = row;
  if (typeof id !== 'string' || !isGymId(id) || typeof status !== 'string' || !DESK_STATES.includes(status)) return bad();
  return {
    id,
    // Shown as text, never as markup; a huge name is cut (the table allows 80).
    deviceName: typeof row.device_name === 'string' ? row.device_name.slice(0, 80) : bad(),
    status: status as DeskState,
    pairedAt: whenOrNull(row.paired_at),
    lastSeenAt: whenOrNull(row.last_seen_at),
    held: int(row.held, 0, 1_000_000),
    rejected: int(row.rejected, 0, 1_000_000),
    blocked: int(row.blocked, 0, 1_000_000),
  };
}

export const toDeskEntries = (raw: unknown): readonly DeskEntry[] => list(raw).map(toDeskEntry);

/** The PC that is working now, if any. */
export const activeDesk = (desks: readonly DeskEntry[]): DeskEntry | null => desks.find((d) => d.status === 'active') ?? null;

export function toPairingCode(raw: unknown): PairingCode {
  const row = record(raw);
  const { code } = row;
  if (typeof code !== 'string' || !CODE.test(code)) return bad();
  return { code, expiresAt: when(row.expires_at) };
}

export function toCheckinCode(raw: unknown): CheckinCode {
  const row = record(raw);
  if (typeof row.code !== 'string' || !CHECKIN_CODE.test(row.code)) return bad();
  return { code: row.code, rotatedAt: when(row.rotated_at) };
}

export function toCheckinInfo(raw: unknown): CheckinCodeInfo {
  const row = record(raw);
  if (typeof row.exists !== 'boolean' || typeof row.far_alert !== 'boolean') return bad();
  return { exists: row.exists, rotatedAt: row.rotated_at === null || row.rotated_at === undefined ? null : when(row.rotated_at), farAlert: row.far_alert };
}

export function toHeldTx(raw: unknown): HeldTx {
  const row = record(raw);
  if (typeof row.tx_id !== 'string' || row.tx_id.length < 1 || row.tx_id.length > 64) return bad();
  const tables: Record<string, number> = {};
  for (const [name, n] of Object.entries(record(row.tables ?? {}))) {
    if (TABLE_NAME.test(name)) tables[name] = int(n, 0, 1_000_000);
  }
  return {
    txId: row.tx_id,
    deviceName: typeof row.device_name === 'string' ? row.device_name.slice(0, 80) : bad(),
    receivedAt: whenOrNull(row.received_at),
    ops: int(row.ops, 0, 1_000_000),
    tables,
    paymentTotal: int(row.payment_total),
  };
}

const isAlertKind = (value: unknown): value is AlertKind => typeof value === 'string' && KIND_SET.has(value);

function toAttention(raw: unknown): AttentionAlert {
  const row = record(raw);
  if (!isAlertKind(row.kind)) return bad();
  return {
    id: int(row.id, 0, Number.MAX_SAFE_INTEGER),
    kind: row.kind,
    at: when(row.at),
    staffName: textOrNull(row.staff_name, 80),
    amount: row.amount === null || row.amount === undefined ? null : int(row.amount, -MAX_MONEY),
    reason: textOrNull(row.reason, 200),
  };
}

export function toReportToday(raw: unknown): ReportToday {
  const r = record(raw);
  const desk = record(r.desk);
  if (desk.state !== 'active' && desk.state !== 'none') return bad();
  if (typeof r.date !== 'string' || !DATE.test(r.date)) return bad();
  const money = record(r.money_in);
  const methods = record(money.by_method);
  const cash = record(r.cash);
  const checkIns = record(r.check_ins);
  const byHour = list(checkIns.by_hour).map((n) => int(n, 0, 1_000_000));
  if (byHour.length !== 24) return bad();
  const subs = record(r.new_subscriptions);
  const debts = record(r.debts);
  return {
    asOf: whenOrNull(r.as_of),
    desk: { state: desk.state, deviceName: textOrNull(desk.device_name, 80), lastSeenAt: whenOrNull(desk.last_seen_at) },
    date: r.date,
    moneyIn: {
      total: int(money.total),
      subscriptions: int(money.subscriptions),
      sales: int(money.sales),
      collections: int(money.collections),
      byMethod: { cash: int(methods.cash), card: int(methods.card), wallet: int(methods.wallet), transfer: int(methods.transfer) },
    },
    refunds: int(r.refunds),
    moneyOut: int(r.money_out),
    cash: {
      open: typeof cash.open === 'boolean' ? cash.open : bad(),
      expected: cash.expected === null || cash.expected === undefined ? null : int(cash.expected, -MAX_MONEY),
      openedAt: whenOrNull(cash.opened_at),
      staffName: textOrNull(cash.staff_name, 80),
    },
    checkIns: { today: int(checkIns.today, 0, 1_000_000), yesterday: int(checkIns.yesterday, 0, 1_000_000), byHour },
    newSubscriptions: { total: int(subs.total, 0, 1_000_000), renewals: int(subs.renewals, 0, 1_000_000), new: int(subs.new, 0, 1_000_000) },
    expiringWeek: int(r.expiring_week, 0, 1_000_000),
    debts: { total: int(debts.total), customers: int(debts.customers, 0, 1_000_000) },
    attention: readableRows(list(r.attention).slice(0, 3), toAttention),
  };
}

/** The answer of weekly_summary_latest: null when there is no recent summary (the card stays hidden). */
export function toWeeklySummary(raw: unknown): WeeklySummary | null {
  if (raw === null || raw === undefined) return null;
  const r = record(raw);
  if (r.v !== 1 || typeof r.week_start !== 'string' || !DATE.test(r.week_start) || typeof r.week_end !== 'string' || !DATE.test(r.week_end)) return bad();
  return {
    weekStart: r.week_start,
    weekEnd: r.week_end,
    asOf: whenOrNull(r.as_of),
    moneyIn: int(r.money_in),
    prevMoneyIn: int(r.prev_money_in),
    changePct: r.change_pct === null || r.change_pct === undefined ? null : int(r.change_pct, -100_000, 1_000_000),
    net: int(r.net, -MAX_MONEY),
    newSubs: int(r.new, 0, 1_000_000),
    renewals: int(r.renewals, 0, 1_000_000),
    inactive: int(r.inactive, 0, 1_000_000),
    flagged: int(r.flagged, 0, 1_000_000),
  };
}

const methodsOf = (raw: unknown): Record<Method, number> => {
  const m = record(raw);
  return { cash: int(m.cash), card: int(m.card), wallet: int(m.wallet), transfer: int(m.transfer) };
};

const dateOnly = (value: unknown): string => (typeof value === 'string' && DATE.test(value) && !Number.isNaN(Date.parse(`${value}T00:00:00Z`)) ? value : bad());

const nameOf = (value: unknown): string => (typeof value === 'string' ? value.slice(0, 80) : bad());

function toCashSession(raw: unknown): CashSession {
  const row = record(raw);
  return {
    openedAt: when(row.opened_at),
    closedAt: when(row.closed_at),
    businessDate: dateOnly(row.business_date),
    staffName: textOrNull(row.staff_name, 80),
    expected: int(row.expected, -MAX_MONEY),
    counted: int(row.counted, -MAX_MONEY),
    difference: int(row.difference, -MAX_MONEY),
    flagged: typeof row.flagged === 'boolean' ? row.flagged : bad(),
    note: 'note' in row ? textOrNull(row.note, 500) : undefined,
  };
}

function toRangePrevious(raw: unknown): RangePrevious | null {
  if (raw === null || raw === undefined) return null;
  const p = record(raw);
  return {
    from: dateOnly(p.from),
    to: dateOnly(p.to),
    moneyIn: int(p.money_in),
    refunds: int(p.refunds),
    moneyOut: int(p.money_out),
    net: int(p.net, -MAX_MONEY),
    subscriptions: int(p.subscriptions, 0, 1_000_000),
  };
}

export function toReportRange(raw: unknown): ReportRange {
  const r = record(raw);
  const money = record(r.money_in);
  const refunds = record(r.refunds);
  const out = record(r.money_out);
  const subs = record(r.subscriptions);
  const days = list(r.days);
  if (days.length < 1 || days.length > RANGE_MAX_DAYS + 1) return bad();
  if (typeof r.time_zone !== 'string' || r.time_zone.length < 1 || r.time_zone.length > 64) return bad();
  return {
    asOf: whenOrNull(r.as_of),
    from: dateOnly(r.from),
    to: dateOnly(r.to),
    timeZone: r.time_zone,
    moneyIn: { total: int(money.total), subscriptions: int(money.subscriptions), sales: int(money.sales), collections: int(money.collections), byMethod: methodsOf(money.by_method) },
    refunds: { total: int(refunds.total), byMethod: methodsOf(refunds.by_method) },
    moneyOut: {
      total: int(out.total),
      stockPurchases: int(out.stock_purchases),
      byCategory: out.by_category === undefined ? null : list(out.by_category).slice(0, 13).map((c) => {
        const row = record(c);
        return { category: nameOf(row.category), amount: int(row.amount) };
      }),
    },
    net: int(r.net, -MAX_MONEY),
    days: days.map((d) => {
      const row = record(d);
      return { date: dateOnly(row.date), in: int(row.in), refunds: int(row.refunds), out: int(row.out), net: int(row.net, -MAX_MONEY) };
    }),
    subscriptions: {
      count: int(subs.count, 0, 1_000_000),
      new: int(subs.new, 0, 1_000_000),
      renewals: int(subs.renewals, 0, 1_000_000),
      value: int(subs.value),
      byPackage: list(subs.by_package).slice(0, 10).map((p) => {
        const row = record(p);
        return { package: nameOf(row.package), count: int(row.count, 0, 1_000_000), value: int(row.value) };
      }),
    },
    products: list(r.products).slice(0, 10).map((p) => {
      const row = record(p);
      return { name: nameOf(row.name), qty: int(row.qty, 0, 1_000_000_000), revenue: int(row.revenue) };
    }),
    cashSessions: list(r.cash_sessions).slice(0, 200).map(toCashSession),
    cashSessionsTruncated: r.cash_sessions_truncated === true,
    previous: toRangePrevious(r.previous),
  };
}

const countsOf = (raw: unknown): Record<FollowupList, number> => {
  const c = record(raw);
  return { expiring: int(c.expiring, 0, 1_000_000), expired: int(c.expired, 0, 1_000_000), debt: int(c.debt, 0, 1_000_000), inactive: int(c.inactive, 0, 1_000_000) };
};

const isList = (value: unknown): value is FollowupList => value === 'expiring' || value === 'expired' || value === 'debt' || value === 'inactive';

const dateOrNull = (value: unknown): string | null => (value === null || value === undefined ? null : dateOnly(value));

function toFollowupItem(raw: unknown): FollowupItem {
  const row = record(raw);
  if (typeof row.customer_id !== 'string' || row.customer_id.length < 1 || row.customer_id.length > 64) return bad();
  if (typeof row.archived !== 'boolean' || typeof row.deleted !== 'boolean') return bad();
  const c = row.contacted === null || row.contacted === undefined ? null : record(row.contacted);
  if (c !== null && c.channel !== 'whatsapp' && c.channel !== 'other') return bad();
  return {
    customerId: row.customer_id,
    // Plain text only; a deleted member has no name or phone whatever the reply says.
    name: row.deleted ? '' : typeof row.name === 'string' ? row.name.slice(0, 80) : bad(),
    phone: row.deleted ? null : textOrNull(row.phone, 40),
    packageName: textOrNull(row.package, 80),
    endDate: dateOrNull(row.end_date),
    days: row.days === null || row.days === undefined ? null : int(row.days, -1_000_000, 1_000_000),
    debt: int(row.debt),
    lastVisit: dateOrNull(row.last_visit),
    archived: row.archived,
    deleted: row.deleted,
    contacted: c === null ? null : { at: when(c.at), staffName: textOrNull(c.staff_name, 80), channel: c.channel as 'whatsapp' | 'other' },
  };
}

export function toFollowupReply(raw: unknown): FollowupReply {
  const r = record(raw);
  if (typeof r.date !== 'string' || !DATE.test(r.date) || !isList(r.list)) return bad();
  let detail: FollowupReply['detail'] = null;
  if ('rows' in r || 'total' in r || 'truncated' in r || 'templates' in r) {
    const rows = list(r.rows);
    if (rows.length > FOLLOWUP_CAP || typeof r.truncated !== 'boolean') return bad();
    const stored = record(r.templates);
    const templates: Partial<Record<FollowupList, string>> = {};
    for (const key of FOLLOWUP_LISTS) {
      const value = stored[key];
      if (typeof value === 'string') templates[key] = value.slice(0, 1000);
    }
    detail = { rows: rows.map(toFollowupItem), total: int(r.total, 0, 1_000_000), truncated: r.truncated, templates };
  }
  return { date: r.date, asOf: whenOrNull(r.as_of), list: r.list, counts: countsOf(r.counts), contacted: countsOf(r.contacted), detail };
}

function toRefs(raw: unknown): Record<string, string | number | boolean> {
  const out: Record<string, string | number | boolean> = {};
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return out;
  for (const [key, value] of Object.entries(raw as Record<string, unknown>).slice(0, 20)) {
    if (!/^[a-z_]{1,40}$/.test(key)) continue;
    if (typeof value === 'string') out[key] = value.slice(0, 80);
    else if (typeof value === 'number' && Number.isFinite(value)) out[key] = value;
    else if (typeof value === 'boolean') out[key] = value;
  }
  return out;
}

export function toGymAlert(raw: unknown): GymAlert {
  const row = record(raw);
  const alert = toAttention(row);
  return { ...alert, refs: toRefs(row.refs), seen: typeof row.seen === 'boolean' ? row.seen : bad() };
}

/**
 * Rows the page can show; a row it cannot read (a kind added on the server before this
 * page was updated, a field out of range) is left out instead of failing the whole list.
 * Only the kind is logged, never the row.
 */
export function readableRows<T>(rows: readonly unknown[], read: (row: unknown) => T): T[] {
  const out: T[] = [];
  for (const row of rows) {
    try {
      out.push(read(row));
    } catch {
      const kind = typeof row === 'object' && row !== null ? (row as { kind?: unknown }).kind : undefined;
      console.warn('alert row skipped', typeof kind === 'string' ? kind.slice(0, 40) : typeof kind);
    }
  }
  return out;
}

export function toAlertsPage(raw: unknown): AlertsPage {
  const r = record(raw);
  const rows = list(r.alerts);
  const alerts = readableRows(rows, toGymAlert);
  // The cursor is the last row the server sent, even when the page could not read it.
  const lastRaw: unknown = rows[rows.length - 1];
  const lastId = typeof lastRaw === 'object' && lastRaw !== null ? (lastRaw as { id?: unknown }).id : undefined;
  return {
    alerts,
    next: r.has_more === true && typeof lastId === 'number' && Number.isSafeInteger(lastId) ? lastId : null,
    unseen: int(r.unseen, 0, 1_000_000_000),
    held: int(r.held, 0, 1_000_000_000),
  };
}

// ---- member requests (migration 0048) ----

const KIND_OF: ReadonlySet<string> = new Set(REQUEST_KINDS);
const STATUS_OF: ReadonlySet<string> = new Set(REQUEST_STATUSES);

/** A text of a member or of staff: plain text only, capped; anything else is `null`. */
const plain = (value: unknown, max: number): string | null => (typeof value === 'string' && value.length > 0 ? value.slice(0, max) : null);

export function toMemberRequest(raw: unknown): MemberRequest {
  const r = record(raw);
  if (typeof r.id !== 'string' || !isGymId(r.id)) return bad();
  if (typeof r.kind !== 'string' || !KIND_OF.has(r.kind) || typeof r.status !== 'string' || !STATUS_OF.has(r.status)) return bad();
  if (typeof r.created_at !== 'string') return bad();
  const seen = r.reference_seen_on;
  if (seen !== null && seen !== undefined && (typeof seen !== 'string' || !DATE.test(seen))) return bad();
  return {
    id: r.id,
    kind: r.kind as RequestKind,
    status: r.status as RequestStatus,
    createdAt: when(r.created_at),
    cursor: r.created_at,
    closedAt: whenOrNull(r.closed_at),
    name: plain(r.name, 80),
    phone: plain(r.phone, 30),
    packageName: plain(r.package_name, 80),
    price: r.price === null || r.price === undefined ? null : int(r.price, 0, 50_000_000),
    method: r.method === 'transfer' || r.method === 'wallet' ? r.method : null,
    payer: plain(r.payer, 60),
    reference: plain(r.reference, 40),
    referenceSeenOn: typeof seen === 'string' ? seen : null,
    reason: plain(r.reason, 200),
    decidedBy: plain(r.decided_by, 80),
    declineReason: plain(r.decline_reason, REQUEST_TEXT_MAX),
    checkingNote: plain(r.checking_note, REQUEST_TEXT_MAX),
    failCode: plain(r.fail_code, 30),
    closeNote: plain(r.close_note, REQUEST_TEXT_MAX),
  };
}

export function toRequestsPage(raw: unknown): RequestsPage {
  const r = record(raw);
  const items = list(r.items);
  if (items.length > REQUESTS_PAGE_SIZE || typeof r.more !== 'boolean') return bad();
  return { items: items.map(toMemberRequest), more: r.more };
}

const ANSWER_ERRORS: ReadonlySet<string> = new Set(['not_found', 'already_decided', 'not_open', 'bad_text']);

export function toRequestAnswer(raw: unknown): RequestAnswer {
  const r = record(raw);
  if (r.ok === true) return { ok: true };
  if (r.ok === false && typeof r.error === 'string' && ANSWER_ERRORS.has(r.error)) return { ok: false, error: r.error as Extract<RequestAnswer, { ok: false }>['error'] };
  return bad();
}

export function toPayOptions(raw: unknown): PayOptions {
  const r = record(raw);
  if (typeof r.renew_enabled !== 'boolean' || typeof r.freeze_enabled !== 'boolean') return bad();
  return { instapay: plain(r.instapay, 80), wallet: plain(r.wallet, 11), note: plain(r.note, 200), renewEnabled: r.renew_enabled, freezeEnabled: r.freeze_enabled };
}

const PAY_ERRORS: ReadonlySet<string> = new Set(['bad_instapay', 'bad_wallet', 'bad_note', 'bad_switch']);

export function toPayOptionsAnswer(raw: unknown): PayOptionsAnswer {
  const r = record(raw);
  if (r.ok === true) return { ok: true };
  if (r.ok === false && typeof r.error === 'string' && PAY_ERRORS.has(r.error)) return { ok: false, error: r.error as Extract<PayOptionsAnswer, { ok: false }>['error'] };
  return bad();
}

// ---- announcements (migration 0044) ----

const AUDIENCE_SET: ReadonlySet<string> = new Set(AUDIENCES);
const PUSH_STATES: ReadonlySet<string> = new Set(['none', 'sending', 'sent', 'failed']);
const ZONE = /^[A-Za-z][A-Za-z0-9_+\-/]{0,63}$/;
const COUNT_MAX = 1_000_000;

function pushCount(raw: unknown): number {
  return typeof raw === 'number' && Number.isInteger(raw) && raw >= 0 && raw <= COUNT_MAX ? raw : 0;
}

export function toAnnounceReach(raw: unknown): AnnounceReach {
  const r = record(raw);
  if (typeof r.time_zone !== 'string' || !ZONE.test(r.time_zone)) return bad();
  return {
    all: int(r.all, 0, COUNT_MAX),
    running: int(r.running, 0, COUNT_MAX),
    ended: int(r.ended, 0, COUNT_MAX),
    linked: int(r.linked, 0, COUNT_MAX),
    // Added by migration 0045: a server without it, or a value that is not a count, reads as none.
    withPush: pushCount(r.with_push),
    timeZone: r.time_zone,
  };
}

export function toTestResult(raw: unknown): TestAnnouncementResult {
  const r = record(raw);
  if (r.ok === true) return { ok: true, devices: int(r.devices, 0, 100), sent: int(r.sent, 0, 100) };
  if (r.ok !== false) return bad();
  switch (r.error) {
    case 'forbidden':
    case 'no_devices':
    case 'push_off':
    case 'invalid':
      return { ok: false, error: r.error };
    case 'throttled':
      return { ok: false, error: 'throttled', retryAt: when(r.retry_at) };
    default:
      return bad();
  }
}

/** The JSON answer of a function that replied with an error status (supabase-js keeps the response in `context`). */
async function answerOf(error: unknown): Promise<unknown> {
  const context = (error as { context?: unknown } | null)?.context;
  if (typeof context === 'object' && context !== null && typeof (context as { json?: unknown }).json === 'function') {
    try {
      return await (context as { json(): Promise<unknown> }).json();
    } catch {
      return undefined;
    }
  }
  return undefined;
}

export function toAnnounceResult(raw: unknown): AnnounceResult {
  const r = record(raw);
  if (r.ok === true) {
    if (typeof r.id !== 'string' || !isGymId(r.id)) return bad();
    return { ok: true, id: r.id, recipients: int(r.recipients, 0, 5000), createdAt: when(r.created_at) };
  }
  if (r.ok !== false) return bad();
  switch (r.error) {
    case 'invalid_text':
      return r.field === 'title' || r.field === 'body' ? { ok: false, error: 'invalid_text', field: r.field } : bad();
    case 'invalid_audience':
    case 'no_recipients':
    case 'too_many_recipients':
      return { ok: false, error: r.error };
    case 'too_many':
      return { ok: false, error: 'too_many', retryAt: when(r.retry_at) };
    default:
      return bad();
  }
}

/** A text of the server, 1 to `max` code points; it is shown as text, never as markup. */
const shownText = (value: unknown, max: number): string => (typeof value === 'string' && codePoints(value) >= 1 && codePoints(value) <= max ? value : bad());

export function toAnnouncementItem(raw: unknown): AnnouncementItem {
  const r = record(raw);
  const push = record(r.push);
  const countOrNull = (v: unknown): number | null => (v === null || v === undefined ? null : int(v, 0, COUNT_MAX));
  if (typeof r.id !== 'string' || !isGymId(r.id) || typeof r.audience !== 'string' || !AUDIENCE_SET.has(r.audience)) return bad();
  if (typeof push.state !== 'string' || !PUSH_STATES.has(push.state)) return bad();
  const createdAt = when(r.created_at);
  return {
    id: r.id,
    title: shownText(r.title, TITLE_MAX),
    body: shownText(r.body, BODY_MAX),
    audience: r.audience as Audience,
    recipients: int(r.recipients, 0, 5000),
    createdAt,
    cursor: r.created_at as string,
    push: { state: push.state as PushState, sent: countOrNull(push.sent), failed: countOrNull(push.failed) },
  };
}

export function toAnnouncementsPage(raw: unknown): AnnouncementsPage {
  const r = record(raw);
  const items = list(r.items);
  if (items.length > ANNOUNCEMENTS_PAGE_SIZE || typeof r.more !== 'boolean') return bad();
  return { items: items.map(toAnnouncementItem), more: r.more };
}

/** A browser's Web Push subscription: the push service's address and the two keys (base64url). */
export interface PushSubscriptionData {
  readonly endpoint: string;
  readonly p256dh: string;
  readonly auth: string;
}

// Only https; the database checks the push service's host (migration 0043).
const PUSH_ENDPOINT = /^https:\/\/[^\s]{1,990}$/;

// ------------------------------------------------------------ repository ----

export type HeldDecision = 'applied' | 'dropped' | 'rejected';

/** Calls the owner and report RPCs. Every call is checked here before it is sent, and never throws. */
export class DeskOwnerRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The gym's PCs, newest first. */
  async status(gymId: string): Promise<Result<readonly DeskEntry[]>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toDeskEntries(this.data(await this.supabase.rpc('gym_desk_status', { p_gym_id: gymId }))));
  }

  /** A new code for a new PC (older unused codes stop working). Owner only. */
  async createPairing(gymId: string): Promise<Result<PairingCode>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toPairingCode(this.data(await this.supabase.rpc('desk_pairing_create', { p_gym_id: gymId }))));
  }

  /** Whether the gym has a check-in QR, when it was made, and the far-alert switch. Owner only. */
  async checkinInfo(gymId: string): Promise<Result<CheckinCodeInfo>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toCheckinInfo(this.data(await this.supabase.rpc('checkin_code_print', { p_gym_id: gymId }))));
  }

  /** A new check-in code; the printed one stops working. The code is in the answer once: keep it in memory only. */
  async rotateCheckin(gymId: string): Promise<Result<CheckinCode>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toCheckinCode(this.data(await this.supabase.rpc('checkin_code_rotate', { p_gym_id: gymId }))));
  }

  /** The switch for the "check-in from far away" alert. */
  async setFarAlert(gymId: string, on: boolean): Promise<Result<boolean>> {
    if (!isGymId(gymId) || typeof on !== 'boolean') return failed({ kind: 'invalid' });
    return guard(async () => {
      const answer = this.data(await this.supabase.rpc('checkin_far_alert_set', { p_gym_id: gymId, p_on: on }));
      return typeof answer === 'boolean' ? answer : bad();
    });
  }

  /** "Stolen or lost": the PC's key stops working at once. Owner only. */
  async revoke(gymId: string, deskId: string): Promise<Result<void>> {
    if (!isGymId(gymId) || !isGymId(deskId)) return failed({ kind: 'invalid' });
    return guard(async () => {
      this.data(await this.supabase.rpc('desk_revoke', { p_gym_id: gymId, p_desk_id: deskId }));
    });
  }

  /** Records from a retired PC, waiting for the owner. */
  async heldTxs(gymId: string): Promise<Result<readonly HeldTx[]>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => list(this.data(await this.supabase.rpc('desk_held_txs', { p_gym_id: gymId }))).map(toHeldTx));
  }

  async decideHeld(txId: string, accept: boolean): Promise<Result<HeldDecision>> {
    if (typeof txId !== 'string' || txId.length < 1 || txId.length > 64) return failed({ kind: 'invalid' });
    return guard(async () => {
      const status = this.data(await this.supabase.rpc('desk_held_decide', { p_tx_id: txId, p_accept: accept }));
      return status === 'applied' || status === 'dropped' || status === 'rejected' ? status : bad();
    });
  }

  /** Today's numbers (owner, or a captain with desk_reports). */
  async reportToday(gymId: string): Promise<Result<ReportToday>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toReportToday(this.data(await this.supabase.rpc('report_today', { p_gym_id: gymId }))));
  }

  /**
   * The money of a date range (owner, or a captain with desk_reports; migration 0038).
   * `previous` is the range to compare with; leave it out and the server uses the
   * same number of days right before. Dates are YYYY-MM-DD, at most 366 days.
   */
  async reportRange(gymId: string, from: string, to: string, previous?: { readonly from: string; readonly to: string } | null): Promise<Result<ReportRange>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (!DATE.test(from) || !DATE.test(to) || from > to || from < RANGE_MIN_DATE) return failed({ kind: 'invalid' });
    if (previous && (!DATE.test(previous.from) || !DATE.test(previous.to) || previous.from > previous.to || previous.to >= from || previous.from < RANGE_MIN_DATE)) return failed({ kind: 'invalid' });
    return guard(async () =>
      toReportRange(
        this.data(
          await this.supabase.rpc('report_range', { p_gym_id: gymId, p_from: from, p_to: to, p_prev_from: previous?.from ?? null, p_prev_to: previous?.to ?? null }),
        ),
      ),
    );
  }

  /** The follow-up lists (owner: rows and templates of `list`; a captain with desk_reports: counts only; migration 0042). */
  async followupList(gymId: string, list: FollowupList): Promise<Result<FollowupReply>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (!isList(list)) return failed({ kind: 'invalid' });
    return guard(async () => toFollowupReply(this.data(await this.supabase.rpc('followup_list', { p_gym_id: gymId, p_list: list }))));
  }

  /** What each audience would reach now, and the gym's zone (owner only; migration 0044). */
  async announceReach(gymId: string): Promise<Result<AnnounceReach>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toAnnounceReach(this.data(await this.supabase.rpc('announce_reach', { p_gym_id: gymId }))));
  }

  /**
   * Sends an announcement to an audience (owner only). A text that is not valid, or an
   * audience that is not one of the three, comes back as `{ ok: false }` without a call.
   * The server cleans the text again; what is sent is what the owner wrote.
   */
  async announce(gymId: string, title: string, body: string, audience: Audience): Promise<Result<AnnounceResult>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (!AUDIENCE_SET.has(audience)) return { ok: true, value: { ok: false, error: 'invalid_audience' } };
    if (cleanAnnounce(title, true) === null) return { ok: true, value: { ok: false, error: 'invalid_text', field: 'title' } };
    if (cleanAnnounce(body, false) === null) return { ok: true, value: { ok: false, error: 'invalid_text', field: 'body' } };
    return guard(async () => {
      const answer = toAnnounceResult(this.data(await this.supabase.rpc('gym_announce', { p_gym_id: gymId, p_title: title, p_body: body, p_audience: audience })));
      if (answer.ok) this.notifyMembers(answer.id);
      return answer;
    });
  }

  /**
   * The test send: pushes the title and message to the owner's own phones only, so they see how members will
   * get it. It stores nothing and does not count toward the daily limit. A text that is not valid comes back
   * as `invalid` without a call.
   */
  async testAnnouncement(gymId: string, title: string, body: string): Promise<Result<TestAnnouncementResult>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (cleanAnnounce(title, true) === null || cleanAnnounce(body, false) === null) return { ok: true, value: { ok: false, error: 'invalid' } };
    return guard(async () => {
      const response = await this.supabase.functions.invoke('notify_members', { body: { test: { gym_id: gymId, title, body } } });
      if (response.error) {
        // A refusal (403) or a bad request (400) still carries the function's answer.
        const answer = await answerOf(response.error);
        if (answer === undefined) throw response.error;
        return toTestResult(answer);
      }
      return toTestResult(response.data);
    });
  }

  /**
   * Asks the `notify_members` function to push a sent announcement (W8b). Fire and forget: the
   * announcement is already saved and the daily/5-minute drain sends it anyway, so a failure here
   * (offline, function not deployed, push not set up) never reaches the owner.
   */
  private notifyMembers(announcementId: string): void {
    try {
      void Promise.resolve(this.supabase.functions.invoke('notify_members', { body: { announcement_id: announcementId } })).catch(() => undefined);
    } catch {
      // Nothing to do: see above.
    }
  }

  /** The gym's announcements, newest first, 20 a page. `before` is the `cursor` and `id` of the last item of the page before. */
  async announcementsList(gymId: string, before?: { readonly cursor: string; readonly id: string }): Promise<Result<AnnouncementsPage>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (before && (!ISO.test(before.cursor) || !isGymId(before.id))) return failed({ kind: 'invalid' });
    return guard(async () =>
      toAnnouncementsPage(
        this.data(await this.supabase.rpc('gym_announcements_list', { p_gym_id: gymId, p_before_at: before?.cursor ?? null, p_before_id: before?.id ?? null })),
      ),
    );
  }

  /** One page of alerts, newest first. `before` is the `next` of the page before. */
  async alerts(gymId: string, before?: number): Promise<Result<AlertsPage>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (before !== undefined && (!Number.isSafeInteger(before) || before < 1)) return failed({ kind: 'invalid' });
    return guard(async () =>
      toAlertsPage(this.data(await this.supabase.rpc('gym_alerts_list', { p_gym_id: gymId, p_before: before ?? null, p_limit: ALERTS_PAGE_SIZE }))),
    );
  }

  /** A page of the gym's member requests, newest first; `before` is the `cursor` of the last one of the page before. Owner only (migration 0048). */
  async requests(gymId: string, filter: RequestFilter, before?: string): Promise<Result<RequestsPage>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (!['open', 'closed'].includes(filter)) return failed({ kind: 'invalid' });
    if (before !== undefined && (typeof before !== 'string' || !ISO.test(before))) return failed({ kind: 'invalid' });
    return guard(async () => toRequestsPage(this.data(await this.supabase.rpc('member_requests_list', { p_gym_id: gymId, p_filter: filter, p_before: before ?? null }))));
  }

  /** How many requests are not closed yet: the badge of the menu. Owner only. */
  async requestsOpenCount(gymId: string): Promise<Result<number>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => int(this.data(await this.supabase.rpc('member_requests_open_count', { p_gym_id: gymId })), 0, 1_000_000));
  }

  /**
   * Accept, decline or put a request on "checking". Decline and checking need a text of 1 to 200 characters (the
   * member sees it). A lost race is `{ ok: false, error: 'already_decided' }`, not a failure.
   */
  async decideRequest(id: string, decision: 'accept' | 'decline' | 'checking', text?: string): Promise<Result<RequestAnswer>> {
    if (!isGymId(id) || !['accept', 'decline', 'checking'].includes(decision)) return failed({ kind: 'invalid' });
    const body = decision === 'accept' ? null : cleanRequestText(text);
    if (decision !== 'accept' && body === null) return failed({ kind: 'invalid' });
    return guard(async () => toRequestAnswer(this.data(await this.supabase.rpc('member_request_decide', { p_id: id, p_decision: decision, p_text: body }))));
  }

  /** Resolves an accepted or failed request by hand, with a note of 1 to 200 characters (the member does not see it). */
  async closeRequest(id: string, note: string): Promise<Result<RequestAnswer>> {
    const body = cleanRequestText(note);
    if (!isGymId(id) || body === null) return failed({ kind: 'invalid' });
    return guard(async () => toRequestAnswer(this.data(await this.supabase.rpc('member_request_close', { p_id: id, p_note: body }))));
  }

  /** How members pay and which requests the gym takes. Owner only. */
  async payOptions(gymId: string): Promise<Result<PayOptions>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toPayOptions(this.data(await this.supabase.rpc('gym_pay_options_get', { p_gym_id: gymId }))));
  }

  /** Saves them. The server checks every field again; its answer names the field that is wrong. */
  async setPayOptions(gymId: string, options: PayOptions): Promise<Result<PayOptionsAnswer>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () =>
      toPayOptionsAnswer(
        this.data(
          await this.supabase.rpc('gym_pay_options_set', {
            p_gym_id: gymId,
            p_instapay: options.instapay,
            p_wallet: options.wallet,
            p_note: options.note,
            p_renew_enabled: options.renewEnabled,
            p_freeze_enabled: options.freezeEnabled,
          }),
        ),
      ),
    );
  }

  /** Marks alerts as seen; returns how many changed. */
  async markSeen(gymId: string, ids: readonly number[]): Promise<Result<number>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if (ids.length > MAX_SEEN_IDS || ids.some((id) => !Number.isSafeInteger(id) || id < 1)) return failed({ kind: 'invalid' });
    return guard(async () => int(this.data(await this.supabase.rpc('gym_alert_seen', { p_gym_id: gymId, p_ids: [...new Set(ids)] })), 0, MAX_SEEN_IDS));
  }

  /**
   * Saves this browser's Web Push subscription for the caller in this gym (migration 0043;
   * owner, or captain with desk_reports). The endpoint and keys go to the server only.
   */
  async pushSubscribe(gymId: string, subscription: PushSubscriptionData, lang: 'en' | 'ar'): Promise<Result<void>> {
    // `lang` is typed, but the value may come from anywhere at run time.
    if (!isGymId(gymId) || !['en', 'ar'].includes(lang)) return failed({ kind: 'invalid' });
    if (!PUSH_ENDPOINT.test(subscription.endpoint) || !/^[A-Za-z0-9_-]{87}$/.test(subscription.p256dh) || !/^[A-Za-z0-9_-]{22}$/.test(subscription.auth)) {
      return failed({ kind: 'invalid' });
    }
    return guard(async () => {
      this.data(await this.supabase.rpc('push_subscribe', { p_gym_id: gymId, p_endpoint: subscription.endpoint, p_p256dh: subscription.p256dh, p_auth: subscription.auth, p_lang: lang }));
    });
  }

  /** The newest weekly summary, or null when there is none from the last 14 days (owner, or captain with desk_reports; migration 0047). */
  async weeklySummary(gymId: string): Promise<Result<WeeklySummary | null>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => toWeeklySummary(this.data(await this.supabase.rpc('weekly_summary_latest', { p_gym: gymId }))));
  }

  /** Whether this browser's subscription gets the weekly summary; null when it has none (the caller's own rows only: RLS). */
  async pushWeekly(endpoint: string): Promise<Result<boolean | null>> {
    if (typeof endpoint !== 'string' || endpoint.length < 1 || endpoint.length > 1000) return failed({ kind: 'invalid' });
    return guard(async () => {
      const response = await this.supabase.from('push_subscriptions').select('weekly').eq('endpoint', endpoint).limit(1);
      const rows = list(unwrap(response));
      if (rows.length === 0) return null;
      const weekly = record(rows[0]).weekly;
      return typeof weekly === 'boolean' ? weekly : bad();
    });
  }

  /** Turns the weekly summary on or off for this browser's subscription (migration 0047). */
  async pushSetWeekly(endpoint: string, on: boolean): Promise<Result<void>> {
    if (typeof endpoint !== 'string' || endpoint.length < 1 || endpoint.length > 1000 || typeof on !== 'boolean') return failed({ kind: 'invalid' });
    return guard(async () => {
      this.data(await this.supabase.rpc('push_set_weekly', { p_endpoint: endpoint, p_on: on }));
    });
  }

  /** Removes this browser's subscription (every gym of the caller). */
  async pushUnsubscribe(endpoint: string): Promise<Result<void>> {
    if (typeof endpoint !== 'string' || endpoint.length < 1 || endpoint.length > 1000) return failed({ kind: 'invalid' });
    return guard(async () => {
      this.data(await this.supabase.rpc('push_unsubscribe', { p_endpoint: endpoint }));
    });
  }

  /** The data of an RPC answer; an error is thrown for guard() to classify. */
  private data(response: { data: unknown; error: unknown }): unknown {
    const error = response.error;
    // The functions come with migrations 0035 / 0036; a server without them is "the feature is not there yet".
    if (error && isMissingFunction(error)) throw new CodedError('XX000', 'not_deployed');
    return unwrap(response);
  }
}

/** "K7QM-R2XD" from "K7QMR2XD". */
export const formatCode = (code: string): string => `${code.slice(0, 4)}-${code.slice(4)}`;
