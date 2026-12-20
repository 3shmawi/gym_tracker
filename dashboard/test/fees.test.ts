import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { FeesRepository, daysBetween, noteProblem, paymentProblem, toFee, toFeesSummary, toPayment, toPaymentsPage, type PaymentInput } from '../src/coaching/fees';
import { dueText, stateOf } from '../src/coaching/feesText';
import { MAX_PIASTRES, amountField, formatMoney, parseAmount } from '../src/coaching/money';
import { makeI18n, translate } from '../src/i18n';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const M = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const PAY = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c12';
const RETRY_ID = '2b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c13';
const AT = '2026-12-13T10:15:00.123456+00:00';
const TODAY = '2026-12-20';

const rpcFake = () => {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>?]) => Promise.resolve<{ data: unknown; error: unknown }>({ data: null, error: null }));
  return { rpc, repo: new FeesRepository({ rpc } as unknown as SupabaseClient) };
};
const answer = (rpc: ReturnType<typeof rpcFake>['rpc'], data: unknown) => rpc.mockResolvedValueOnce({ data, error: null });
const row = (over: Record<string, unknown> = {}) => ({ id: PAY, amount: 150000, method: 'cash', paid_on: '2026-12-10', covers_months: 1, note: null, created_at: AT, voided: false, ...over });
const page = (over: Record<string, unknown> = {}) => ({ ok: true, fee: { monthly_fee: 150000, paid_until: '2027-01-10', currency: 'EGP' }, payments: [row()], more: false, ...over });
const input = (over: Partial<PaymentInput> = {}): PaymentInput => ({ membershipId: M, clientKey: RETRY_ID, amount: 150000, method: 'cash', paidOn: TODAY, coversMonths: 1, note: '', ...over });

describe('money: parseAmount', () => {
  it('reads plain, grouped and decimal amounts as piastres', () => {
    expect(parseAmount('1500')).toBe(150000);
    expect(parseAmount('1,500')).toBe(150000);
    expect(parseAmount(' 1 500 ')).toBe(150000);
    expect(parseAmount('1500.5')).toBe(150050);
    expect(parseAmount('1,500.50')).toBe(150050);
    expect(parseAmount('0.05')).toBe(5);
    expect(parseAmount('1000000')).toBe(MAX_PIASTRES);
  });
  it('reads Arabic-Indic and Persian digits and separators', () => {
    expect(parseAmount('١٥٠٠')).toBe(150000);
    expect(parseAmount('١٬٥٠٠')).toBe(150000);
    expect(parseAmount('١٥٠٠٫٥٠')).toBe(150050);
    expect(parseAmount('۱۵۰۰')).toBe(150000);
  });
  it('refuses what is not an amount', () => {
    const bad = ['', ' ', '0', '0.00', '-5', '+5', '1500.123', '1.2.3', '1e3', '1500 EGP', 'abc', '١٥٠٠ج', '1000000.01', '1000001', '99999999', '12345678', '.5', '5.', '1,,5x', '<script>', "1; drop table coach_payments", '9'.repeat(40), 'NaN', 'Infinity', '0x10'];
    for (const raw of bad) expect(parseAmount(raw), JSON.stringify(raw)).toBeNull();
    expect(parseAmount(5 as unknown as string)).toBeNull();
    expect(parseAmount(null as unknown as string)).toBeNull();
  });
  it('allows zero only when asked (clearing a fee)', () => {
    expect(parseAmount('0', { zero: true })).toBe(0);
    expect(parseAmount('0.00', { zero: true })).toBe(0);
    expect(parseAmount('', { zero: true })).toBeNull();
  });
});

const flat = (s: string) => s.replace(/\u00a0/g, ' ');

describe('money: format', () => {
  it('formats with the page language, whole pounds without decimals', () => {
    expect(flat(formatMoney('en', 150000))).toBe('EGP 1,500');
    expect(flat(formatMoney('en', 150050))).toBe('EGP 1,500.50');
    expect(flat(formatMoney('en', 5))).toBe('EGP 0.05');
    const ar = formatMoney('ar', 150000);
    expect(ar).toContain('1,500');
    expect(ar).toContain('ج.م');
    expect(flat(formatMoney('en', MAX_PIASTRES))).toBe('EGP 1,000,000');
  });
  it('turns piastres into the text of a field and back', () => {
    expect(amountField(150000)).toBe('1500');
    expect(amountField(150050)).toBe('1500.50');
    for (const p of [1, 99, 100, 150050, MAX_PIASTRES]) expect(parseAmount(amountField(p))).toBe(p);
  });
});

describe('parsing', () => {
  it('parses a fee and drops a bad one', () => {
    expect(toFee({ monthly_fee: 150000, paid_until: '2027-01-10', currency: 'EGP' })).toEqual({ monthlyFee: 150000, paidUntil: '2027-01-10', currency: 'EGP' });
    expect(toFee({ monthly_fee: 0, paid_until: null, currency: 'EGP' })).toEqual({ monthlyFee: 0, paidUntil: null, currency: 'EGP' });
    for (const bad of [null, 5, {}, { monthly_fee: -1, currency: 'EGP' }, { monthly_fee: 1.5, currency: 'EGP' }, { monthly_fee: '5', currency: 'EGP' }, { monthly_fee: MAX_PIASTRES + 1, currency: 'EGP' }, { monthly_fee: 5, currency: 'USD' }, { monthly_fee: 5, paid_until: '2027-02-30', currency: 'EGP' }, { monthly_fee: 5, paid_until: 5, currency: 'EGP' }]) {
      expect(toFee(bad), JSON.stringify(bad)).toBeNull();
    }
  });
  it('parses a payment and keeps the raw time for the keyset', () => {
    expect(toPayment(row())).toEqual({ id: PAY, amount: 150000, method: 'cash', paidOn: '2026-12-10', coversMonths: 1, note: null, createdAt: new Date(AT), cursorAt: AT, voided: false });
    expect(toPayment(row({ note: '  paid at the gym  ', voided: true }))).toMatchObject({ note: 'paid at the gym', voided: true });
    expect(toPayment(row({ note: '   ' }))?.note).toBeNull();
  });
  it('drops payments with a bad field', () => {
    const bad = [null, 5, [], {}, row({ id: 'nope' }), row({ amount: 0 }), row({ amount: -5 }), row({ amount: 1.5 }), row({ amount: '5' }), row({ amount: MAX_PIASTRES + 1 }), row({ amount: Number.MAX_SAFE_INTEGER + 2 }), row({ method: 'bitcoin' }), row({ paid_on: '2026-13-01' }), row({ paid_on: 'today' }), row({ covers_months: 0 }), row({ covers_months: 13 }), row({ covers_months: 1.5 }), row({ created_at: 'x' }), row({ voided: 'no' }), row({ note: 7 }), row({ note: 'x'.repeat(201) })];
    for (const b of bad) expect(toPayment(b), JSON.stringify(b)).toBeNull();
    expect(toPayment(row({ note: 'x'.repeat(200) }))).not.toBeNull();
  });
  it('keeps hostile notes as plain text and removes direction controls', () => {
    const html = '<img src=x onerror=alert(1)> javascript:alert(1)';
    expect(toPayment(row({ note: html }))?.note).toBe(html);
    expect(toPayment(row({ note: `a${String.fromCharCode(0x202e)}b` }))?.note).toBe('ab');
  });
  it('parses a page and drops bad and repeated rows', () => {
    const parsed = toPaymentsPage(page({ more: true, payments: [row(), row(), row({ id: 'bad' }), row({ id: RETRY_ID })] }));
    expect(parsed?.more).toBe(true);
    expect(parsed?.payments.map((p) => p.id)).toEqual([PAY, RETRY_ID]);
    expect(parsed?.fee?.paidUntil).toBe('2027-01-10');
    expect(toPaymentsPage(page({ fee: null }))?.fee).toBeNull();
    for (const bad of [null, {}, { ok: false }, page({ more: 'no' }), { ok: true, payments: [] }]) expect(toPaymentsPage(bad)).toBeNull();
  });
  it('parses the summary and drops clients that do not add up', () => {
    const c = (over: Record<string, unknown>) => ({ membership_id: M, monthly_fee: 150000, paid_until: '2026-12-25', state: 'due_soon', ...over });
    const parsed = toFeesSummary({ ok: true, today: TODAY, month_total: 450000, clients: [c({}), c({ membership_id: PAY, monthly_fee: null, paid_until: null, state: 'none' }), c({ membership_id: RETRY_ID, state: 'weird' }), c({ membership_id: 'nope' }), c({ membership_id: GYM, paid_until: null }), c({ membership_id: GYM, state: 'none' }), c({ membership_id: GYM, monthly_fee: -4 }), null] });
    expect(parsed?.today).toBe(TODAY);
    expect(parsed?.monthTotal).toBe(450000);
    expect([...(parsed?.clients ?? [])]).toEqual([
      [M, { monthlyFee: 150000, paidUntil: '2026-12-25', state: 'due_soon' }],
      [PAY, { monthlyFee: null, paidUntil: null, state: 'none' }],
    ]);
    for (const bad of [null, {}, { ok: true, today: 'x', month_total: 0, clients: [] }, { ok: true, today: TODAY, month_total: -1, clients: [] }, { ok: true, today: TODAY, month_total: '5', clients: [] }, { ok: false }]) expect(toFeesSummary(bad)).toBeNull();
  });
});

describe('payment rules (ahead of the server)', () => {
  const base = { amount: 150000, method: 'cash' as const, paidOn: TODAY, coversMonths: 1, note: '' };
  it('accepts a good payment and the edges of the date range', () => {
    expect(paymentProblem(base, TODAY)).toBeNull();
    expect(paymentProblem({ ...base, paidOn: '2026-12-21' }, TODAY)).toBeNull();
    expect(paymentProblem({ ...base, paidOn: '2025-12-19' }, TODAY)).toBeNull();
    expect(paymentProblem({ ...base, coversMonths: 12, amount: MAX_PIASTRES }, TODAY)).toBeNull();
  });
  it('names the first thing that is wrong', () => {
    expect(paymentProblem({ ...base, amount: 0 }, TODAY)).toBe('amount');
    expect(paymentProblem({ ...base, amount: 1.5 }, TODAY)).toBe('amount');
    expect(paymentProblem({ ...base, amount: MAX_PIASTRES + 1 }, TODAY)).toBe('amount');
    expect(paymentProblem({ ...base, method: 'crypto' as never }, TODAY)).toBe('method');
    expect(paymentProblem({ ...base, paidOn: '2026-12-22' }, TODAY)).toBe('date');
    expect(paymentProblem({ ...base, paidOn: '2025-12-18' }, TODAY)).toBe('date');
    expect(paymentProblem({ ...base, paidOn: '' }, TODAY)).toBe('date');
    expect(paymentProblem({ ...base, paidOn: '2026-02-30' }, TODAY)).toBe('date');
    expect(paymentProblem({ ...base, coversMonths: 0 }, TODAY)).toBe('covers');
    expect(paymentProblem({ ...base, coversMonths: 13 }, TODAY)).toBe('covers');
    expect(paymentProblem({ ...base, coversMonths: 1.5 }, TODAY)).toBe('covers');
    expect(paymentProblem({ ...base, note: 'x'.repeat(201) }, TODAY)).toBe('note');
    expect(paymentProblem({ ...base, note: 'a\u0000b' }, TODAY)).toBe('note');
    expect(paymentProblem({ ...base, note: 'two\nlines' }, TODAY)).toBe('note');
  });
  it('notes: 200 characters, emoji count once, no controls, no direction marks', () => {
    expect(noteProblem('x'.repeat(200))).toBe(false);
    expect(noteProblem('😀'.repeat(200))).toBe(false);
    expect(noteProblem('x'.repeat(201))).toBe(true);
    expect(noteProblem(`a${String.fromCharCode(0x202e)}b`)).toBe(true);
    expect(noteProblem('مدفوع كاش')).toBe(false);
    expect(noteProblem("'; drop table coach_payments; --")).toBe(false);
  });
  it('counts days between calendar dates', () => {
    expect(daysBetween('2026-12-20', '2026-12-25')).toBe(5);
    expect(daysBetween('2026-12-25', '2026-12-20')).toBe(-5);
    expect(daysBetween('2026-03-01', '2026-02-28')).toBe(-1);
  });
});

describe('due text', () => {
  const t = makeI18n('en').t;
  it('says since, in and today', () => {
    expect(dueText(t, '2026-12-17', TODAY)).toBe('Due since 3 days');
    expect(dueText(t, '2026-12-19', TODAY)).toBe('Due since 1 day');
    expect(dueText(t, TODAY, TODAY)).toBe('Due today');
    expect(dueText(t, '2026-12-22', TODAY)).toBe('Due in 2 days');
    expect(dueText(t, '2026-12-21', TODAY)).toBe('Due in 1 day');
    expect(dueText(t, '2026-12-27', TODAY)).toBe('Due in 7 days');
    expect(dueText(t, '2026-12-28', TODAY)).toBeNull();
    expect(dueText(t, null, TODAY)).toBeNull();
  });
  it('matches the server states', () => {
    expect(stateOf(null, TODAY)).toBe('none');
    expect(stateOf('2026-12-19', TODAY)).toBe('due');
    expect(stateOf(TODAY, TODAY)).toBe('due_soon');
    expect(stateOf('2026-12-27', TODAY)).toBe('due_soon');
    expect(stateOf('2026-12-28', TODAY)).toBe('paid');
  });
  it('uses the Arabic plural forms', () => {
    const forms: [number, string][] = [[1, 'متأخر من يوم واحد'], [2, 'متأخر من يومين'], [3, 'متأخر من 3 أيام'], [10, 'متأخر من 10 أيام'], [11, 'متأخر من 11 يوم']];
    for (const [n, expected] of forms) expect(translate('ar', 'fees.dueSince', { n }), String(n)).toBe(expected);
    expect(translate('ar', 'fees.coversShort', { n: 12 })).toBe('بتغطي 12 شهر');
    expect(translate('en', 'fees.coversShort', { n: 3 })).toBe('Covers 3 months');
  });
});

describe('FeesRepository', () => {
  it('page asks for the newest 50, and for the page before a payment', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, page());
    const result = await repo.page(M);
    expect(rpc).toHaveBeenCalledWith('coach_payments_page', { p_membership: M, p_before_paid_on: null, p_before_created: null, p_limit: 50 });
    expect(result.ok && result.value.payments).toHaveLength(1);
    answer(rpc, page());
    await repo.page(M, { paidOn: '2026-12-10', at: AT });
    expect(rpc).toHaveBeenLastCalledWith('coach_payments_page', { p_membership: M, p_before_paid_on: '2026-12-10', p_before_created: AT, p_limit: 50 });
  });
  it('page maps not_found, a bad answer and a bad id to failures, and makes no call for a bad id or cursor', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.page(M)).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    answer(rpc, { ok: true });
    expect((await repo.page(M)).ok).toBe(false);
    rpc.mockClear();
    expect(await repo.page('nope')).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    expect(await repo.page(M, { paidOn: 'x', at: AT })).toMatchObject({ ok: false });
    expect(await repo.page(M, { paidOn: '2026-12-10', at: 'x' })).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
    rpc.mockResolvedValueOnce({ data: null, error: { code: '500', message: 'boom' } });
    expect((await repo.page(M)).ok).toBe(false);
  });
  it('setFee sends piastres and refuses a bad amount without a call', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true });
    expect(await repo.setFee(M, 150000)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(rpc).toHaveBeenCalledWith('set_coach_fee', { p_membership: M, p_monthly_fee: 150000 });
    rpc.mockClear();
    for (const bad of [-1, 1.5, MAX_PIASTRES + 1, Number.NaN, Number.POSITIVE_INFINITY]) expect(await repo.setFee(M, bad), String(bad)).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    expect(await repo.setFee('nope', 5)).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('record sends the exact arguments with the key it is given, and a trimmed note (null when empty)', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, id: PAY, paid_until: '2027-01-20' });
    const result = await repo.record(input({ note: '  InstaPay ref 12  ', method: 'instapay', coversMonths: 3 }), TODAY);
    expect(rpc).toHaveBeenCalledWith('record_coach_payment', { p_membership: M, p_client_key: RETRY_ID, p_amount: 150000, p_method: 'instapay', p_paid_on: TODAY, p_covers_months: 3, p_note: 'InstaPay ref 12' });
    expect(result).toEqual({ ok: true, value: { ok: true, value: { id: PAY, paidUntil: '2027-01-20', duplicate: false } } });
    answer(rpc, { ok: true, id: PAY, paid_until: null });
    await repo.record(input(), TODAY);
    expect(rpc).toHaveBeenLastCalledWith('record_coach_payment', expect.objectContaining({ p_note: null }));
  });
  it('a retry with the same key is a success when the server says duplicate', async () => {
    const { rpc, repo } = rpcFake();
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'Failed to fetch', name: 'TypeError' } });
    expect((await repo.record(input(), TODAY)).ok).toBe(false);
    answer(rpc, { ok: true, id: PAY, paid_until: '2027-01-20', duplicate: true });
    expect(await repo.record(input(), TODAY)).toMatchObject({ ok: true, value: { ok: true, value: { duplicate: true } } });
    expect(rpc.mock.calls.map((c) => (c[1] as { p_client_key: string }).p_client_key)).toEqual([RETRY_ID, RETRY_ID]);
  });
  it('record makes no call for a payment that breaks the rules', async () => {
    const { rpc, repo } = rpcFake();
    const hostile = [input({ amount: 0 }), input({ amount: -1 }), input({ method: 'x' as never }), input({ paidOn: '2027-01-01' }), input({ paidOn: "2026-12-20'; --" }), input({ coversMonths: 99 }), input({ note: 'x'.repeat(201) }), input({ note: '<b>\u0000</b>' })];
    for (const bad of hostile) expect(await repo.record(bad, TODAY), JSON.stringify(bad)).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    expect(await repo.record(input({ membershipId: 'nope' }), TODAY)).toMatchObject({ ok: false });
    expect(await repo.record(input({ clientKey: 'nope' }), TODAY)).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('record maps the server refusals; an unknown one is unknown; an answer without an id is bad', async () => {
    const { rpc, repo } = rpcFake();
    for (const error of ['rate_limited', 'invalid', 'not_found']) {
      answer(rpc, { ok: false, error });
      expect(await repo.record(input(), TODAY)).toEqual({ ok: true, value: { ok: false, error } });
    }
    answer(rpc, { ok: false, error: 'something <b>else</b>' });
    expect(await repo.record(input(), TODAY)).toEqual({ ok: true, value: { ok: false, error: 'unknown' } });
    answer(rpc, { ok: true });
    expect((await repo.record(input(), TODAY)).ok).toBe(false);
    answer(rpc, 'nope');
    expect((await repo.record(input(), TODAY)).ok).toBe(false);
  });
  it('void answers not_found as an answer and refuses a bad id without a call', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, paid_until: null });
    expect(await repo.void(PAY)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(rpc).toHaveBeenLastCalledWith('void_coach_payment', { p_payment: PAY });
    answer(rpc, { ok: true, duplicate: true });
    expect(await repo.void(PAY)).toMatchObject({ ok: true, value: { ok: true } });
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.void(PAY)).toEqual({ ok: true, value: { ok: false, error: 'not_found' } });
    rpc.mockClear();
    expect(await repo.void('nope')).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('summary asks for the gym and parses it', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, today: TODAY, month_total: 100, clients: [{ membership_id: M, monthly_fee: null, paid_until: null, state: 'none' }] });
    const result = await repo.summary(GYM);
    expect(rpc).toHaveBeenCalledWith('coach_fees_summary', { p_gym: GYM });
    expect(result.ok && result.value.clients.get(M)).toEqual({ monthlyFee: null, paidUntil: null, state: 'none' });
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.summary(GYM)).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    answer(rpc, { ok: true, today: 'x' });
    expect((await repo.summary(GYM)).ok).toBe(false);
    expect(await repo.summary('nope')).toMatchObject({ ok: false });
  });
});

describe('Payments route', () => {
  it('parses and prints the Payments tab path', () => {
    expect(parsePath(`/g/${GYM}/members/${M}/payments`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'payments' });
    expect(parsePath(`/g/${GYM}/members/${M}/payments/`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'payments' });
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M, tab: 'payments' })).toBe(`/g/${GYM}/members/${M}/payments`);
  });
  it('bad ids and extra segments are not found', () => {
    for (const path of [`/g/nope/members/${M}/payments`, `/g/${GYM}/members/nope/payments`, `/g/${GYM}/members/${M}/payments/x`, `/g/${GYM}/members/${M}/payments/<script>`, `/g/${GYM}/members/${M}/Payments`, `/g/${GYM}/members/${M}/payments?x=1/../`]) {
      expect(parsePath(path), path).toEqual({ name: 'not_found' });
    }
  });
});
