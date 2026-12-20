import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { dateOnly } from './checkins';
import { asRecord, rows, uuid, when } from './coaching';
import { MAX_PIASTRES } from './money';

// Coach fees, the coach's side (migration 0062, docs/designs/online_coaching.md §6.4). The coach records what a client
// paid; the app sells nothing. The rules live in the database; this file asks and parses. A row or field that doesn't
// parse is dropped, never guessed. A note is plain text: parsed as a string, rendered as text only.
// Amounts and notes are never logged and never put in an error.

/** One page of payments. */
export const PAGE_SIZE = 50;
export const NOTE_MAX = 200;
export const METHODS = ['cash', 'instapay', 'wallet', 'bank', 'other'] as const;
export type Method = (typeof METHODS)[number];
export const STATES = ['none', 'paid', 'due_soon', 'due'] as const;
export type FeeState = (typeof STATES)[number];

// Bidi and control characters: the server refuses them (private.plain_text_ok); a row that has them anyway loses them here.
const BIDI = /[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u001f\u007f-\u009f]/;

export interface Fee {
  /** Piastres; 0 = not set. */
  readonly monthlyFee: number;
  /** 'YYYY-MM-DD' or null (nothing recorded in this stay). */
  readonly paidUntil: string | null;
  readonly currency: 'EGP';
}

export interface Payment {
  readonly id: string;
  /** Piastres. */
  readonly amount: number;
  readonly method: Method;
  /** 'YYYY-MM-DD'. */
  readonly paidOn: string;
  readonly coversMonths: number;
  readonly note: string | null;
  readonly createdAt: Date;
  /** `created_at` exactly as the server sent it: half of the keyset for "older payments" (a Date has no microseconds). */
  readonly cursorAt: string;
  readonly voided: boolean;
}

export interface PaymentsPage {
  readonly fee: Fee | null;
  /** Newest first, as the server sends them. */
  readonly payments: readonly Payment[];
  readonly more: boolean;
}

export interface FeeClient {
  /** Piastres, or null when the coach has not set a fee. */
  readonly monthlyFee: number | null;
  readonly paidUntil: string | null;
  readonly state: FeeState;
}

export interface FeesSummary {
  /** The coach's "today" ('YYYY-MM-DD'), by the space's time zone. */
  readonly today: string;
  /** Piastres recorded this month (live payments of active clients). */
  readonly monthTotal: number;
  readonly clients: ReadonlyMap<string, FeeClient>;
}

/** The refusals the server answers inside `{ ok: false, error }`; anything else is `unknown`. */
export type FeeError = 'not_found' | 'invalid' | 'rate_limited' | 'unknown';
const ERRORS: ReadonlySet<string> = new Set<FeeError>(['not_found', 'invalid', 'rate_limited']);

export type FeeAnswer<T = undefined> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly error: FeeError };

export interface PaymentInput {
  readonly membershipId: string;
  /** Made once per form and reused for every retry, so a retry never records twice. */
  readonly clientKey: string;
  /** Piastres. */
  readonly amount: number;
  readonly method: Method;
  /** 'YYYY-MM-DD'. */
  readonly paidOn: string;
  readonly coversMonths: number;
  readonly note: string;
}

export interface Recorded {
  readonly id: string;
  readonly paidUntil: string | null;
  readonly duplicate: boolean;
}

export type PaymentProblem = 'amount' | 'method' | 'date' | 'covers' | 'note';

const isAmount = (value: unknown): value is number => typeof value === 'number' && Number.isSafeInteger(value) && value >= 1 && value <= MAX_PIASTRES;
const isMethod = (value: unknown): value is Method => typeof value === 'string' && (METHODS as readonly string[]).includes(value);

const DAY_MS = 86_400_000;
/** Days from one 'YYYY-MM-DD' date to another (b - a), by calendar. */
export function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / DAY_MS);
}

/** The server's rules for a note: trimmed, at most 200 characters, no control or direction characters (a new line is not allowed in a note's one line). */
export function noteProblem(raw: string): boolean {
  const value = raw.trim();
  return Array.from(value).length > NOTE_MAX || CONTROL.test(value) || new RegExp(BIDI.source).test(value);
}

/**
 * The rules of record_coach_payment, ahead of the call. `today` is the coach's date from the summary: the date may be
 * a year back (366 days) up to tomorrow.
 */
export function paymentProblem(input: Omit<PaymentInput, 'membershipId' | 'clientKey'>, today: string): PaymentProblem | null {
  if (!isAmount(input.amount)) return 'amount';
  if (!isMethod(input.method)) return 'method';
  const paidOn = dateOnly(input.paidOn);
  const base = dateOnly(today);
  if (!paidOn || !base) return 'date';
  const ago = daysBetween(paidOn, base);
  if (ago > 366 || ago < -1) return 'date';
  if (!Number.isInteger(input.coversMonths) || input.coversMonths < 1 || input.coversMonths > 12) return 'covers';
  if (noteProblem(input.note)) return 'note';
  return null;
}

export function toFee(raw: unknown): Fee | null {
  const row = asRecord(raw);
  const monthlyFee = row.monthly_fee;
  if (typeof monthlyFee !== 'number' || !Number.isSafeInteger(monthlyFee) || monthlyFee < 0 || monthlyFee > MAX_PIASTRES) return null;
  if (row.currency !== 'EGP') return null;
  const paidUntil = row.paid_until === null || row.paid_until === undefined ? null : dateOnly(row.paid_until);
  if (row.paid_until !== null && row.paid_until !== undefined && paidUntil === null) return null;
  return { monthlyFee, paidUntil, currency: 'EGP' };
}

export function toPayment(raw: unknown): Payment | null {
  const row = asRecord(raw);
  const id = uuid(row.id);
  const createdAt = when(row.created_at);
  const paidOn = dateOnly(row.paid_on);
  const covers = row.covers_months;
  if (!id || !createdAt || !paidOn || !isAmount(row.amount) || !isMethod(row.method) || typeof row.voided !== 'boolean') return null;
  if (typeof covers !== 'number' || !Number.isInteger(covers) || covers < 1 || covers > 12) return null;
  let note: string | null = null;
  if (row.note !== null && row.note !== undefined) {
    if (typeof row.note !== 'string') return null;
    const clean = row.note.replace(BIDI, '').trim();
    if (Array.from(clean).length > NOTE_MAX) return null;
    note = clean === '' ? null : clean;
  }
  return { id, amount: row.amount, method: row.method, paidOn, coversMonths: covers, note, createdAt, cursorAt: String(row.created_at), voided: row.voided };
}

export function toPaymentsPage(raw: unknown): PaymentsPage | null {
  const body = asRecord(raw);
  if (body.ok !== true || typeof body.more !== 'boolean') return null;
  const seen = new Set<string>();
  const payments = rows(body.payments).flatMap((row) => {
    const payment = toPayment(row);
    if (!payment || seen.has(payment.id)) return [];
    seen.add(payment.id);
    return [payment];
  });
  const fee = body.fee === null || body.fee === undefined ? null : toFee(body.fee);
  return { fee, payments, more: body.more };
}

export function toFeesSummary(raw: unknown): FeesSummary | null {
  const body = asRecord(raw);
  const today = dateOnly(body.today);
  const total = body.month_total;
  if (body.ok !== true || !today || typeof total !== 'number' || !Number.isSafeInteger(total) || total < 0) return null;
  const clients = new Map<string, FeeClient>();
  for (const row of rows(body.clients)) {
    const r = asRecord(row);
    const id = uuid(r.membership_id);
    const state = typeof r.state === 'string' && (STATES as readonly string[]).includes(r.state) ? (r.state as FeeState) : null;
    const fee = r.monthly_fee;
    if (!id || !state) continue;
    if (fee !== null && fee !== undefined && (typeof fee !== 'number' || !Number.isSafeInteger(fee) || fee < 0 || fee > MAX_PIASTRES)) continue;
    const paidUntil = r.paid_until === null || r.paid_until === undefined ? null : dateOnly(r.paid_until);
    if (r.paid_until !== null && r.paid_until !== undefined && paidUntil === null) continue;
    // A state that needs a date and has none (or the reverse) doesn't add up: drop it.
    if ((state === 'none') !== (paidUntil === null)) continue;
    clients.set(id, { monthlyFee: typeof fee === 'number' ? fee : null, paidUntil, state });
  }
  return { today, monthTotal: total, clients };
}

type Answered = { readonly ok: true; readonly body: Record<string, unknown> } | { readonly ok: false; readonly error: FeeError };

function answerOf(raw: unknown): Answered {
  const body = asRecord(raw);
  if (body.ok === true) return { ok: true, body };
  if (body.ok === false) return { ok: false, error: typeof body.error === 'string' && ERRORS.has(body.error) ? (body.error as FeeError) : 'unknown' };
  throw new CodedError('XX000', 'bad_coaching_response');
}

const plain = (raw: unknown): FeeAnswer => {
  const a = answerOf(raw);
  return a.ok ? { ok: true, value: undefined } : a;
};

export class FeesRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The newest page, or the page before `before` (a keyset: the oldest payment held). */
  async page(membershipId: string, before?: { readonly paidOn: string; readonly at: string }): Promise<Result<PaymentsPage>> {
    if (!uuid(membershipId)) return failed({ kind: 'not_found' });
    if (before && (dateOnly(before.paidOn) === null || when(before.at) === null)) return failed({ kind: 'invalid' });
    return guard(async () => {
      const raw: unknown = unwrap(await this.supabase.rpc('coach_payments_page', { p_membership: membershipId, p_before_paid_on: before?.paidOn ?? null, p_before_created: before?.at ?? null, p_limit: PAGE_SIZE }));
      if (asRecord(raw).ok === false) throw new CodedError('PGRST116', 'not_found');
      const page = toPaymentsPage(raw);
      if (!page) throw new CodedError('XX000', 'bad_coaching_response');
      return page;
    });
  }

  /** Sets the monthly fee, in piastres (0 = not set). */
  async setFee(membershipId: string, piastres: number): Promise<Result<FeeAnswer>> {
    if (!uuid(membershipId)) return failed({ kind: 'invalid' });
    if (!Number.isSafeInteger(piastres) || piastres < 0 || piastres > MAX_PIASTRES) return { ok: true, value: { ok: false, error: 'invalid' } };
    return guard(async () => plain(unwrap(await this.supabase.rpc('set_coach_fee', { p_membership: membershipId, p_monthly_fee: piastres }))));
  }

  /**
   * Records one payment. `clientKey` is made once per form by the caller and reused for every retry, so a retry never
   * records it twice (a duplicate counts as recorded). A payment that breaks the rules never reaches the server.
   */
  async record(input: PaymentInput, today: string): Promise<Result<FeeAnswer<Recorded>>> {
    if (!uuid(input.membershipId) || !uuid(input.clientKey)) return failed({ kind: 'invalid' });
    if (paymentProblem(input, today) !== null) return { ok: true, value: { ok: false, error: 'invalid' } };
    return guard(async () => {
      const note = input.note.trim();
      const a = answerOf(
        unwrap(
          await this.supabase.rpc('record_coach_payment', {
            p_membership: input.membershipId,
            p_client_key: input.clientKey,
            p_amount: input.amount,
            p_method: input.method,
            p_paid_on: input.paidOn,
            p_covers_months: input.coversMonths,
            p_note: note === '' ? null : note,
          }),
        ),
      );
      if (!a.ok) return a;
      const id = uuid(a.body.id);
      if (!id) throw new CodedError('XX000', 'bad_coaching_response');
      return { ok: true, value: { id, paidUntil: dateOnly(a.body.paid_until), duplicate: a.body.duplicate === true } } as const;
    });
  }

  /** Voids a payment (the server works "paid until" out again). Voiding twice is fine. */
  async void(paymentId: string): Promise<Result<FeeAnswer>> {
    if (!uuid(paymentId)) return failed({ kind: 'invalid' });
    return guard(async () => plain(unwrap(await this.supabase.rpc('void_coach_payment', { p_payment: paymentId }))));
  }

  /** Every active client's fee state, today and this month's total. A client row that doesn't parse is dropped. */
  async summary(gymId: string): Promise<Result<FeesSummary>> {
    if (!uuid(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const raw: unknown = unwrap(await this.supabase.rpc('coach_fees_summary', { p_gym: gymId }));
      if (asRecord(raw).ok === false) throw new CodedError('PGRST116', 'not_found');
      const summary = toFeesSummary(raw);
      if (!summary) throw new CodedError('XX000', 'bad_coaching_response');
      return summary;
    });
  }
}
