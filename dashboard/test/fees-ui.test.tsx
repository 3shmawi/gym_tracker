/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ClientsView, type ClientsViewProps } from '../src/coaching/ClientsView';
import { CoachWeekView } from '../src/coaching/CoachWeekView';
import { PaymentsTab } from '../src/coaching/PaymentsTab';
import { PaymentsView, type PaymentsData, type PaymentsViewProps } from '../src/coaching/PaymentsView';
import type { CoachClient, CoachingRepository } from '../src/coaching/coaching';
import type { FeeClient, FeesRepository, FeesSummary, Payment, PaymentsPage } from '../src/coaching/fees';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { MemberPage } from '../src/pages/MemberPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000003';
const pid = (n: number) => `a2000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const mid = (n: number) => `a1000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const NOW = new Date('2026-12-20T12:00:00Z');
const TODAY = '2026-12-20';
const coachGym: ManagedGym = { id: GYM_ID, name: 'Coach Space', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'coach', memberCount: 3 };

const pay = (n: number, over: Partial<Payment> = {}): Payment => {
  const createdAt = new Date(NOW.getTime() - (10 - n) * 86_400_000);
  return { id: pid(n), amount: 150000, method: 'cash', paidOn: `2026-12-${String(10 + n).padStart(2, '0')}`, coversMonths: 1, note: null, createdAt, cursorAt: createdAt.toISOString(), voided: false, ...over };
};
const data = (over: Partial<PaymentsData> = {}): PaymentsData => ({ fee: { monthlyFee: 150000, paidUntil: '2027-01-12', currency: 'EGP' }, today: TODAY, more: false, payments: [pay(2), pay(1)], ...over });

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});
const settle = async () => { for (let i = 0; i < 8; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(null, host); });
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const qa = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
const text = () => host.textContent;
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function fill(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLInputElement | HTMLTextAreaElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
async function choose(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLSelectElement;
    el.value = value;
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
}
const flat = (s: string | null | undefined) => (s ?? '').replace(/\u00a0/g, ' ');
const en = (k: keyof typeof messageTables.en) => messageTables.en[k];

function props(over: Partial<PaymentsViewProps> = {}): PaymentsViewProps {
  return { online: true, clientName: 'Mona Ali', data: { state: 'ready', value: data() }, earlier: 'idle', onRetry: vi.fn(), onEarlier: vi.fn(), onSetFee: vi.fn(() => Promise.resolve(null)), onRecord: vi.fn(() => Promise.resolve(null)), onVoid: vi.fn(() => Promise.resolve(null)), ...over };
}
const view = (over: Partial<PaymentsViewProps> = {}, lang: Lang = 'en') => mount(<PaymentsView {...props(over)} />, lang);

describe('PaymentsView: the top card', () => {
  it('shows the fee, paid until and a record button', async () => {
    await view();
    expect(flat(q('[data-testid=fees-monthly]')?.textContent)).toContain('EGP 1,500');
    expect(q('[data-testid=fees-until]')?.textContent).toContain('Paid until 12 Jan 2027');
    expect(q('[data-testid=fees-due]')).toBeNull();
    expect(q('[data-testid=fees-record]')?.textContent).toContain('Record payment');
  });
  it('says "Not set" and "No payments yet" for a new client', async () => {
    await view({ data: { state: 'ready', value: data({ fee: null, payments: [] }) } });
    expect(q('[data-testid=fees-monthly]')?.textContent).toContain('Not set');
    expect(q('[data-testid=fees-until]')?.textContent).toBe('No payments yet');
    expect(q('[data-testid=fees-empty]')?.textContent).toContain('No payments recorded yet');
  });
  it('says "Due since n days" past the date and "Due in n days" within a week', async () => {
    await view({ data: { state: 'ready', value: data({ fee: { monthlyFee: 150000, paidUntil: '2026-12-17', currency: 'EGP' } }) } });
    expect(q('[data-testid=fees-due]')?.textContent).toBe('Due since 3 days');
    expect(q('[data-testid=fees-due]')?.className).toContain('err');
    await view({ data: { state: 'ready', value: data({ fee: { monthlyFee: 150000, paidUntil: '2026-12-22', currency: 'EGP' } }) } });
    expect(q('[data-testid=fees-due]')?.textContent).toBe('Due in 2 days');
    await view({ data: { state: 'ready', value: data({ fee: { monthlyFee: 0, paidUntil: TODAY, currency: 'EGP' } }) } });
    expect(q('[data-testid=fees-due]')?.textContent).toBe('Due today');
    expect(q('[data-testid=fees-monthly]')?.textContent).toContain('Not set');
  });
  it('is disabled offline and says so', async () => {
    await view({ online: false });
    expect(q('[data-testid=fees-offline]')?.textContent).toBe(en('fees.offline'));
    for (const id of ['fees-record', 'fees-edit']) expect((q(`[data-testid=${id}]`) as HTMLButtonElement).disabled, id).toBe(true);
    expect(qa('[data-testid=fees-void]').every((b) => (b as HTMLButtonElement).disabled)).toBe(true);
  });
});

describe('PaymentsView: states', () => {
  it('shows loading and an error with retry', async () => {
    await view({ data: { state: 'loading' } });
    expect(q('[data-testid=fees-summary]')).toBeNull();
    const onRetry = vi.fn();
    await view({ data: { state: 'failed', failure: { kind: 'server' } }, onRetry });
    await click(q('[data-testid=payments-tab] button'));
    expect(onRetry).toHaveBeenCalled();
  });
  it('shows "not found" without the actions', async () => {
    await view({ data: { state: 'failed', failure: { kind: 'not_found' } } });
    expect(q('[data-testid=fees-record]')).toBeNull();
  });
});

describe('PaymentsView: the list', () => {
  it('lists date, amount, method, months and note as plain text', async () => {
    const html = '<img src=x onerror=alert(1)> https://example.com';
    await view({ data: { state: 'ready', value: data({ payments: [pay(2, { method: 'instapay', coversMonths: 3, note: html }), pay(1)] }) } });
    const rows = qa('[data-testid=fees-payment]');
    expect(rows).toHaveLength(2);
    expect(flat(rows[0]?.textContent)).toContain('EGP 1,500');
    expect(rows[0]?.textContent).toContain('12 Dec 2026');
    expect(rows[0]?.textContent).toContain('InstaPay');
    expect(rows[0]?.textContent).toContain('Covers 3 months');
    expect(rows[0]?.querySelector('[data-testid=fees-payment-note]')?.textContent).toBe(html);
    expect(rows[0]?.querySelector('[data-testid=fees-payment-note]')?.getAttribute('dir')).toBe('auto');
    expect(host.querySelector('[data-testid=fees-list] img, [data-testid=fees-list] a')).toBeNull();
    expect(rows[1]?.textContent).toContain('Covers 1 month');
  });
  it('shows a voided payment with the word "Voided", and no Void button', async () => {
    await view({ data: { state: 'ready', value: data({ payments: [pay(2, { voided: true }), pay(1)] }) } });
    const rows = qa('[data-testid=fees-payment]');
    expect(rows[0]?.getAttribute('data-voided')).toBe('true');
    expect(rows[0]?.querySelector('[data-testid=fees-payment-voided]')?.textContent).toBe('Voided');
    expect(rows[0]?.querySelector('[data-testid=fees-void]')).toBeNull();
    expect(rows[1]?.querySelector('[data-testid=fees-void]')).not.toBeNull();
  });
  it('shows older payments with the keyset button', async () => {
    const onEarlier = vi.fn();
    await view({ data: { state: 'ready', value: data({ more: true }) }, onEarlier });
    await click(q('[data-testid=fees-earlier]'));
    expect(onEarlier).toHaveBeenCalled();
    await view({ data: { state: 'ready', value: data({ more: true }) }, earlier: 'failed' });
    expect(text()).toContain(en('fees.earlierFailed'));
    await view({ data: { state: 'ready', value: data({ more: false }) } });
    expect(q('[data-testid=fees-earlier]')).toBeNull();
  });
});

describe('PaymentsView: void', () => {
  it('asks first; Cancel changes nothing; Void calls onVoid with the payment', async () => {
    const onVoid = vi.fn(() => Promise.resolve(null));
    await view({ onVoid });
    expect(q('[data-testid=fees-void]')?.getAttribute('aria-label')).toMatch(/^Void the payment of EGP.1,500 on /);
    await click(q('[data-testid=fees-void]'));
    expect(q('[role=dialog]')?.textContent).toContain('Void this payment?');
    expect(q('[role=dialog]')?.textContent).toContain('Paid until will be worked out again.');
    await click([...host.querySelectorAll('[role=dialog] button')].find((b) => b.textContent === 'Cancel') ?? null);
    expect(onVoid).not.toHaveBeenCalled();
    await click(q('[data-testid=fees-void]'));
    await click(q('[role=dialog] .danger'));
    expect(onVoid).toHaveBeenCalledWith(expect.objectContaining({ id: pid(2) }));
    expect(q('[role=dialog]')).toBeNull();
    expect(q('[data-testid=fees-notice]')?.textContent).toContain('Payment voided.');
  });
  it('shows a refusal inline', async () => {
    await view({ onVoid: vi.fn(() => Promise.resolve(en('fees.err.notFound'))) });
    await click(q('[data-testid=fees-void]'));
    await click(q('[role=dialog] .danger'));
    expect(q('[data-testid=fees-problem]')?.textContent).toContain(en('fees.err.notFound'));
  });
});

describe('PaymentsView: the fee dialog', () => {
  it('starts with the fee, saves piastres, and closes', async () => {
    const onSetFee = vi.fn(() => Promise.resolve(null));
    await view({ onSetFee });
    await click(q('[data-testid=fees-edit]'));
    expect((q('[data-testid=fees-fee-input]') as HTMLInputElement).value).toBe('1500');
    await fill('[data-testid=fees-fee-input]', '1,750.50');
    await click(q('[data-testid=fees-fee-save]'));
    expect(onSetFee).toHaveBeenCalledWith(175050);
    expect(q('[role=dialog]')).toBeNull();
    expect(q('[data-testid=fees-notice]')?.textContent).toContain('Monthly fee saved.');
  });
  it('accepts Arabic digits and 0 to clear', async () => {
    const onSetFee = vi.fn(() => Promise.resolve(null));
    await view({ onSetFee });
    await click(q('[data-testid=fees-edit]'));
    await fill('[data-testid=fees-fee-input]', '٢٠٠٠');
    await click(q('[data-testid=fees-fee-save]'));
    expect(onSetFee).toHaveBeenLastCalledWith(200000);
    await click(q('[data-testid=fees-edit]'));
    await fill('[data-testid=fees-fee-input]', '0');
    await click(q('[data-testid=fees-fee-save]'));
    expect(onSetFee).toHaveBeenLastCalledWith(0);
  });
  it('refuses hostile and bad amounts without calling', async () => {
    const onSetFee = vi.fn(() => Promise.resolve(null));
    await view({ onSetFee });
    await click(q('[data-testid=fees-edit]'));
    for (const bad of ['', '-5', 'abc', '1.234', '2000000', '<script>alert(1)</script>', "1'; drop table x; --"]) {
      await fill('[data-testid=fees-fee-input]', bad);
      await click(q('[data-testid=fees-fee-save]'));
      expect(q('[data-testid=fees-fee-error]')?.textContent, bad).toContain('Enter an amount');
    }
    expect(onSetFee).not.toHaveBeenCalled();
    expect(q('[role=dialog]')).not.toBeNull();
  });
  it('keeps the dialog open and shows why when the save is refused', async () => {
    await view({ onSetFee: vi.fn(() => Promise.resolve(en('fees.err.invalid'))) });
    await click(q('[data-testid=fees-edit]'));
    await fill('[data-testid=fees-fee-input]', '100');
    await click(q('[data-testid=fees-fee-save]'));
    expect(q('[data-testid=fees-fee-error]')?.textContent).toContain(en('fees.err.invalid'));
    expect((q('[data-testid=fees-fee-save]') as HTMLButtonElement).disabled).toBe(false);
  });
});

describe('PaymentsView: the record dialog', () => {
  it('prefills the fee times the months until the amount is typed over', async () => {
    await view();
    await click(q('[data-testid=fees-record]'));
    expect((q('[data-testid=fees-amount]') as HTMLInputElement).value).toBe('1500');
    expect((q('[data-testid=fees-paid-on]') as HTMLInputElement).value).toBe(TODAY);
    expect((q('[data-testid=fees-paid-on]') as HTMLInputElement).min).toBe('2025-12-19');
    expect((q('[data-testid=fees-paid-on]') as HTMLInputElement).max).toBe('2026-12-21');
    expect(qa('[data-testid=fees-covers] option')).toHaveLength(12);
    await choose('[data-testid=fees-covers]', '3');
    expect((q('[data-testid=fees-amount]') as HTMLInputElement).value).toBe('4500');
    await fill('[data-testid=fees-amount]', '4000');
    await choose('[data-testid=fees-covers]', '2');
    expect((q('[data-testid=fees-amount]') as HTMLInputElement).value).toBe('4000');
  });
  it('starts empty when no fee is set, with cash chosen and five methods', async () => {
    await view({ data: { state: 'ready', value: data({ fee: null }) } });
    await click(q('[data-testid=fees-record]'));
    expect((q('[data-testid=fees-amount]') as HTMLInputElement).value).toBe('');
    const radios = qa('[data-testid=fees-method] input[type=radio]') as HTMLInputElement[];
    expect(radios.map((r) => r.value)).toEqual(['cash', 'instapay', 'wallet', 'bank', 'other']);
    expect(radios.filter((r) => r.checked).map((r) => r.value)).toEqual(['cash']);
  });
  it('sends piastres, method, date, months, a trimmed note and one key for every try', async () => {
    const onRecord = vi.fn().mockResolvedValueOnce(en('fees.err.rateLimited')).mockResolvedValue(null);
    await view({ onRecord });
    await click(q('[data-testid=fees-record]'));
    await fill('[data-testid=fees-amount]', '1,500.50');
    await act(() => { (q('[data-testid=fees-method] input[value=instapay]') as HTMLInputElement).click(); });
    await fill('[data-testid=fees-paid-on]', '2026-12-18');
    await choose('[data-testid=fees-covers]', '2');
    await fill('[data-testid=fees-note]', '  ref 123  ');
    expect(q('[data-testid=fees-note-count]')?.textContent).toBe('11 of 200');
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain(en('fees.err.rateLimited'));
    expect(q('[role=dialog]')).not.toBeNull();
    await click(q('[data-testid=fees-record-save]'));
    expect(onRecord).toHaveBeenCalledTimes(2);
    const first = onRecord.mock.calls[0]?.[0] as Record<string, unknown>;
    expect(first).toMatchObject({ amount: 150050, method: 'instapay', paidOn: '2026-12-18', coversMonths: 2, note: 'ref 123' });
    expect(String(first.clientKey)).toMatch(/^[0-9a-f-]{36}$/);
    expect((onRecord.mock.calls[1]?.[0] as Record<string, unknown>).clientKey).toBe(first.clientKey);
    expect(q('[role=dialog]')).toBeNull();
    expect(q('[data-testid=fees-notice]')?.textContent).toContain('Payment recorded.');
  });
  it('a new form gets a new key', async () => {
    const onRecord = vi.fn<(form: { clientKey: string }) => Promise<string | null>>(() => Promise.resolve(null));
    await view({ onRecord });
    for (let i = 0; i < 2; i++) {
      await click(q('[data-testid=fees-record]'));
      await click(q('[data-testid=fees-record-save]'));
    }
    const keys = onRecord.mock.calls.map((c) => c[0].clientKey);
    expect(keys).toHaveLength(2);
    expect(keys[0]).not.toBe(keys[1]);
  });
  it('validates like the server and never calls on bad input', async () => {
    const onRecord = vi.fn(() => Promise.resolve(null));
    await view({ onRecord, data: { state: 'ready', value: data({ fee: null }) } });
    await click(q('[data-testid=fees-record]'));
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain('Enter an amount');
    for (const bad of ['0', '-1', '1.999', 'free', '1000001', '<b>1</b>']) {
      await fill('[data-testid=fees-amount]', bad);
      await click(q('[data-testid=fees-record-save]'));
      expect(q('[data-testid=fees-record-error]')?.textContent, bad).toContain('Enter an amount');
    }
    await fill('[data-testid=fees-amount]', '100');
    await fill('[data-testid=fees-paid-on]', '2026-12-25');
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain('Pick a date');
    await fill('[data-testid=fees-paid-on]', '');
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain('Pick a date');
    await fill('[data-testid=fees-paid-on]', TODAY);
    await fill('[data-testid=fees-note]', 'x'.repeat(201));
    expect((q('[data-testid=fees-record-save]') as HTMLButtonElement).disabled).toBe(true);
    expect(q('[data-testid=fees-note-count]')?.className).toContain('errt');
    await fill('[data-testid=fees-note]', 'a\u0000b');
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain('up to 200 characters');
    expect(onRecord).not.toHaveBeenCalled();
  });
});

describe('PaymentsView: Arabic and RTL', () => {
  it('shows Arabic labels, dir=auto on notes and plural forms', async () => {
    await view({ clientName: 'منى علي', data: { state: 'ready', value: data({ fee: { monthlyFee: 150000, paidUntil: '2026-12-17', currency: 'EGP' }, payments: [pay(2, { coversMonths: 2, note: 'دفعت كاش' }), pay(1, { coversMonths: 12 })] }) } }, 'ar');
    expect(q('[data-testid=fees-record]')?.textContent).toContain('سجّل دفعة');
    expect(q('[data-testid=fees-due]')?.textContent).toBe('متأخر من 3 أيام');
    const rows = qa('[data-testid=fees-payment]');
    expect(rows[0]?.textContent).toContain('بتغطي شهرين');
    expect(rows[1]?.textContent).toContain('بتغطي 12 شهر');
    expect(rows[0]?.querySelector('[data-testid=fees-payment-note]')?.getAttribute('dir')).toBe('auto');
    expect(rows[0]?.textContent).toContain('ج.م');
    await click(q('[data-testid=fees-record]'));
    expect(q('[role=dialog]')?.textContent).toContain('كاش');
    expect(q('[role=dialog]')?.textContent).toContain('إنستا باي');
  });
});

type Repo = Record<'page' | 'summary' | 'setFee' | 'record' | 'void', ReturnType<typeof vi.fn>>;
const page = (payments: Payment[], over: Partial<PaymentsPage> = {}): PaymentsPage => ({ fee: { monthlyFee: 150000, paidUntil: '2027-01-12', currency: 'EGP' }, payments, more: false, ...over });
const summary = (clients: [number, Partial<FeeClient>][] = [], over: Partial<FeesSummary> = {}): FeesSummary => ({ today: TODAY, monthTotal: 1200000, clients: new Map(clients.map(([n, c]) => [mid(n), { monthlyFee: 150000, paidUntil: null, state: 'none' as const, ...c }])), ...over });
function fakeRepo(over: Partial<Repo> = {}) {
  const repo: Repo = {
    page: vi.fn(() => Promise.resolve(ok(page([pay(2), pay(1)])))),
    summary: vi.fn(() => Promise.resolve(ok(summary()))),
    setFee: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    record: vi.fn(() => Promise.resolve(ok({ ok: true, value: { id: pid(9), paidUntil: '2027-02-12', duplicate: false } }))),
    void: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    ...over,
  };
  return repo as unknown as FeesRepository & Repo;
}
const tab = (repo: FeesRepository, lang: Lang = 'en') => mount(<PaymentsTab gym={coachGym} membershipId={MEMBER} clientName="Mona Ali" fees={repo} />, lang);

describe('PaymentsTab', () => {
  it('loads the page and the summary, newest first', async () => {
    const repo = fakeRepo();
    await tab(repo);
    expect(repo.page).toHaveBeenCalledWith(MEMBER);
    expect(repo.summary).toHaveBeenCalledWith(GYM_ID);
    expect(qa('[data-testid=fees-payment]').map((r) => r.getAttribute('data-id'))).toEqual([pid(2), pid(1)]);
  });
  it('shows an error with retry', async () => {
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(page([pay(1)]))) });
    await tab(repo);
    expect(q('[data-testid=fees-summary]')).toBeNull();
    await click(q('[data-testid=payments-tab] button'));
    expect(repo.page).toHaveBeenCalledTimes(2);
    expect(qa('[data-testid=fees-payment]')).toHaveLength(1);
  });
  it('still shows the page when the summary fails (this browser\'s date is used)', async () => {
    await tab(fakeRepo({ summary: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) }));
    expect(q('[data-testid=fees-summary]')).not.toBeNull();
  });
  it('records, then reloads: the new payment and "paid until" show', async () => {
    const after = page([pay(3), pay(2), pay(1)], { fee: { monthlyFee: 150000, paidUntil: '2027-02-12', currency: 'EGP' } });
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(ok(page([pay(2), pay(1)]))).mockResolvedValue(ok(after)) });
    await tab(repo);
    await click(q('[data-testid=fees-record]'));
    await click(q('[data-testid=fees-record-save]'));
    expect(repo.record).toHaveBeenCalledWith(expect.objectContaining({ membershipId: MEMBER, amount: 150000, method: 'cash', paidOn: TODAY, coversMonths: 1 }), TODAY);
    expect(qa('[data-testid=fees-payment]')).toHaveLength(3);
    expect(q('[data-testid=fees-until]')?.textContent).toContain('12 Feb 2027');
  });
  it('shows the server\'s refusal and keeps the dialog', async () => {
    const record = vi.fn().mockResolvedValue(ok({ ok: false, error: 'rate_limited' }));
    await tab(fakeRepo({ record }));
    await click(q('[data-testid=fees-record]'));
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toContain(en('fees.err.rateLimited'));
    expect(q('[role=dialog]')).not.toBeNull();
  });
  it('shows a network failure as a fixed message', async () => {
    const record = vi.fn().mockResolvedValue(failed({ kind: 'offline' }));
    await tab(fakeRepo({ record }));
    await click(q('[data-testid=fees-record]'));
    await click(q('[data-testid=fees-record-save]'));
    expect(q('[data-testid=fees-record-error]')?.textContent).toBeTruthy();
    expect(q('[role=dialog]')).not.toBeNull();
  });
  it('voids, then reloads: "paid until" moves back', async () => {
    const after = page([pay(2, { voided: true }), pay(1)], { fee: { monthlyFee: 150000, paidUntil: '2027-01-11', currency: 'EGP' } });
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(ok(page([pay(2), pay(1)]))).mockResolvedValue(ok(after)) });
    await tab(repo);
    await click(qa('[data-testid=fees-void]')[0] ?? null);
    await click(q('[role=dialog] .danger'));
    expect(repo.void).toHaveBeenCalledWith(pid(2));
    expect(qa('[data-testid=fees-payment]')[0]?.getAttribute('data-voided')).toBe('true');
    expect(q('[data-testid=fees-until]')?.textContent).toContain('11 Jan 2027');
  });
  it('sets the fee and reloads', async () => {
    const repo = fakeRepo();
    await tab(repo);
    await click(q('[data-testid=fees-edit]'));
    await fill('[data-testid=fees-fee-input]', '2000');
    await click(q('[data-testid=fees-fee-save]'));
    expect(repo.setFee).toHaveBeenCalledWith(MEMBER, 200000);
    expect(repo.page.mock.calls.length).toBeGreaterThan(1);
  });
  it('loads older pages with the keyset and keeps them on a quiet reload', async () => {
    const newer = page([pay(5), pay(4)], { more: true });
    const older = page([pay(2), pay(1)], { more: false });
    const pageFn = vi.fn((_m: string, before?: unknown) => Promise.resolve(ok(before ? older : newer)));
    const repo = fakeRepo({ page: pageFn });
    await tab(repo);
    expect(qa('[data-testid=fees-payment]')).toHaveLength(2);
    await click(q('[data-testid=fees-earlier]'));
    expect(pageFn).toHaveBeenLastCalledWith(MEMBER, { paidOn: pay(4).paidOn, at: pay(4).cursorAt });
    expect(qa('[data-testid=fees-payment]').map((r) => r.getAttribute('data-id'))).toEqual([pid(5), pid(4), pid(2), pid(1)]);
    expect(q('[data-testid=fees-earlier]')).toBeNull();
  });
});

const client = (n: number, over: Partial<CoachClient> = {}): CoachClient => ({ membershipId: mid(n), name: `Client ${n}`, status: 'active', joinedAt: NOW, phone: null, sharesSolo: false, lastWorkoutAt: NOW, hasPlan: true, ...over });

describe('This week: Due to renew', () => {
  const week = (renewals: Parameters<typeof CoachWeekView>[0]['renewals'], clients: CoachClient[] = [client(1), client(2), client(3), client(4)]) =>
    <CoachWeekView gymId={GYM_ID} now={NOW} clients={{ state: 'ready', value: clients }} checkins={undefined} renewals={renewals} onRetry={vi.fn()} />;
  it('lists due and due soon clients, oldest paid-until first, each a link to Payments', async () => {
    const s = summary([[1, { paidUntil: '2026-12-22', state: 'due_soon' }], [2, { paidUntil: '2026-12-15', state: 'due' }], [3, { paidUntil: '2027-02-01', state: 'paid' }], [4, { state: 'none' }]]);
    await mount(week({ state: 'ready', value: s }));
    const rows = qa('[data-testid=coach-due-row]');
    expect(rows.map((r) => r.querySelector('b')?.textContent)).toEqual(['Client 2', 'Client 1']);
    expect(rows[0]?.querySelector('[data-testid=coach-due-text]')?.textContent).toBe('Due since 5 days');
    expect(rows[1]?.querySelector('[data-testid=coach-due-text]')?.textContent).toBe('Due in 2 days');
    expect(rows[0]?.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${mid(2)}/payments`);
    expect(rows[0]?.querySelector('a')?.getAttribute('aria-label')).toBe('Open payments of Client 2');
    expect(flat(q('[data-testid=coach-due-month]')?.textContent)).toBe('Recorded this month: EGP 12,000');
  });
  it('says so when nothing is due, and still shows the month total', async () => {
    await mount(week({ state: 'ready', value: summary([[1, { paidUntil: '2027-02-01', state: 'paid' }]]) }));
    expect(q('[data-testid=coach-due-none]')?.textContent).toBe('No renewals due this week.');
    expect(q('[data-testid=coach-due-month]')).not.toBeNull();
  });
  it('ignores a client that is not in the list', async () => {
    await mount(week({ state: 'ready', value: summary([[9, { paidUntil: '2026-12-15', state: 'due' }]]) }));
    expect(q('[data-testid=coach-due-row]')).toBeNull();
  });
  it('shows loading, and an error with retry that leaves the rest of the page', async () => {
    await mount(week({ state: 'loading' }));
    expect(q('[data-testid=coach-due]')).toBeNull();
    await mount(week({ state: 'failed', failure: { kind: 'server' } }));
    expect(q('[data-testid=coach-due-failed]')?.textContent).toContain(en('fees.due.failed'));
    expect(q('[data-testid=coach-week-header]')).not.toBeNull();
  });
  it('has no section without renewals (a coach space without the fees repository)', async () => {
    await mount(week(undefined));
    expect(q('[data-testid=coach-due]')).toBeNull();
  });
  it('uses Arabic texts', async () => {
    await mount(week({ state: 'ready', value: summary([[2, { paidUntil: '2026-12-15', state: 'due' }]]) }), 'ar');
    expect(q('[data-testid=coach-due] h2')?.textContent).toBe('مستحق التجديد');
    expect(q('[data-testid=coach-due-text]')?.textContent).toBe('متأخر من 5 أيام');
  });
});

describe('Clients list: fee chips', () => {
  const clientsProps = (fees: ClientsViewProps['fees']): ClientsViewProps => ({
    gymId: GYM_ID, online: true, now: NOW, clients: { state: 'ready', value: [client(1), client(2), client(3), client(4), client(5, { status: 'pending' })] }, requests: { state: 'ready', value: [] }, link: { state: 'ready', value: { hasLink: true, paused: false, createdAt: NOW } },
    shown: null, busy: null, notice: null, fees, onAnswer: vi.fn(), onMakeLink: vi.fn(), onPause: vi.fn(), onCopy: vi.fn(), onShare: vi.fn(), onDismissCode: vi.fn(), onRetryClients: vi.fn(), onRetryRequests: vi.fn(), onRetryLink: vi.fn(),
  });
  it('shows "Due" and "Due soon" as text, and nothing for paid or none', async () => {
    const s = summary([[1, { paidUntil: '2026-12-15', state: 'due' }], [2, { paidUntil: '2026-12-22', state: 'due_soon' }], [3, { paidUntil: '2027-03-01', state: 'paid' }], [4, { state: 'none' }]]);
    await mount(<ClientsView {...clientsProps(s)} />);
    const rows = qa('[data-testid=coach-clients] li');
    expect(rows[0]?.querySelector('[data-testid=client-fee-due]')?.textContent).toBe('Due');
    expect(rows[1]?.querySelector('[data-testid=client-fee-soon]')?.textContent).toBe('Due soon');
    for (const i of [2, 3, 4]) expect(rows[i]?.querySelector('[data-testid^=client-fee]'), String(i)).toBeNull();
  });
  it('shows no chips while the summary is unknown', async () => {
    await mount(<ClientsView {...clientsProps(null)} />);
    expect(qa('[data-testid=coach-clients] li')).toHaveLength(5);
    expect(q('[data-testid^=client-fee]')).toBeNull();
  });
  it('uses Arabic texts', async () => {
    await mount(<ClientsView {...clientsProps(summary([[1, { paidUntil: '2026-12-15', state: 'due' }], [2, { paidUntil: '2026-12-22', state: 'due_soon' }]]))} />, 'ar');
    expect(q('[data-testid=client-fee-due]')?.textContent).toBe('مستحق');
    expect(q('[data-testid=client-fee-soon]')?.textContent).toBe('قرّب موعده');
  });
});

describe('Member page: Payments tab', () => {
  const member: Member = { id: MEMBER, name: 'Sara Ali', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: new Date('2026-10-12T10:00:00Z'), endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
  const members = { list: vi.fn(() => Promise.resolve(ok([member]))) } as unknown as MembersRepository;
  const coaching = { clients: vi.fn(() => Promise.resolve(ok([]))), clientCheckins: vi.fn(() => Promise.resolve(ok([]))), weekStates: vi.fn(() => Promise.resolve(ok([]))), checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map() }))), markSeen: vi.fn() } as unknown as CoachingRepository;
  const memberPage = (g: ManagedGym, repo: FeesRepository | undefined, tabName?: 'payments') => <MemberPage gym={g} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={coaching} {...(repo ? { fees: repo } : {})} {...(tabName ? { tab: tabName } : {})} />;

  it('adds a Payments tab that opens the tab from its path', async () => {
    const repo = fakeRepo();
    await mount(memberPage(coachGym, repo, 'payments'));
    expect(qa('[data-testid=member-tabs] a').map((a) => a.getAttribute('href'))).toEqual([`/g/${GYM_ID}/members/${MEMBER}`, `/g/${GYM_ID}/members/${MEMBER}/checkins`, `/g/${GYM_ID}/members/${MEMBER}/payments`]);
    expect(q('[data-testid=member-tab-payments]')?.textContent).toBe('Payments');
    expect(q('[data-testid=member-tab-payments]')?.getAttribute('aria-current')).toBe('page');
    expect(q('[data-testid=member-tab-overview]')?.getAttribute('aria-current')).toBeNull();
    expect(q('[data-testid=payments-tab]')).not.toBeNull();
    expect(q('#member-name')).toBeNull();
    expect(repo.page).toHaveBeenCalledWith(MEMBER);
  });
  it('has no Payments tab on a gym, for a captain, or without the repository', async () => {
    const repo = fakeRepo();
    await mount(memberPage({ ...coachGym, kind: 'gym' }, repo, 'payments'));
    expect(q('[data-testid=member-tab-payments]')).toBeNull();
    expect(q('[data-testid=payments-tab]')).toBeNull();
    await mount(memberPage({ ...coachGym, role: 'captain' }, repo, 'payments'));
    expect(q('[data-testid=member-tab-payments]')).toBeNull();
    await mount(memberPage(coachGym, undefined, 'payments'));
    expect(q('[data-testid=member-tab-payments]')).toBeNull();
    expect(q('[data-testid=payments-tab]')).toBeNull();
  });
});
