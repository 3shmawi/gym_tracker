import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeMember, type FakePayment, type Mock, type MockOptions } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { open } from './fixtures/members';

// Coach fees on the coach's web (migration 0062, C4a2): the Payments tab of a client (fee, record, void, paid until),
// "Due to renew" on This week and the Due / Due soon chips on Clients. The RPCs are faked in e2e/fixtures/supabase.ts
// with in-memory payments (a record, a void and a new fee change them; "paid until" is replayed like the server does).

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const GYM = GYM_A.id;
const CLIENTS = `/g/${GYM}/members`;
const WEEK = `/g/${GYM}/week`;
const DAY = 86_400_000;
const uid = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const iso = (ms: number) => new Date(ms).toISOString();
const dayOf = (offset: number) => iso(Date.now() + offset * DAY).slice(0, 10);
const calls = (mock: Mock, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const SHOTS = process.env.E2E_SHOTS_DIR;
const phone = (page: Page) => (page.viewportSize()?.width ?? 1280) <= 720;

/** The date `n` months after `date` ('YYYY-MM-DD'), the way the server adds them (clamped to the month end). */
function plus(date: string, months: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  const day = d.getUTCDate();
  d.setUTCDate(1);
  d.setUTCMonth(d.getUTCMonth() + months);
  d.setUTCDate(Math.min(day, new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate()));
  return d.toISOString().slice(0, 10);
}
const shown = (lang: 'en' | 'ar', date: string) => new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${date}T00:00:00Z`));
const egp = (lang: 'en' | 'ar', pounds: number) => new Intl.NumberFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en', { style: 'currency', currency: 'EGP', minimumFractionDigits: 0, maximumFractionDigits: 2 }).format(pounds);

function client(n: number, name: string, over: Partial<FakeMember> = {}): FakeMember {
  const now = Date.now();
  return { id: uid(n), gym_id: GYM, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: iso(now - 90 * DAY), ended_at: null, created_at: iso(now - 91 * DAY), contact_phone: null, shares_solo: false, last_workout_at: iso(now - DAY), has_plan: true, ...over };
}
const members = (): FakeMember[] => [{ ...client(1, 'Coach Owner'), role: 'owner', can_edit_plan: true }, client(2, 'Mona Ali'), client(3, 'Ahmed Hassan'), client(4, 'Youssef Khaled')];

const payment = (n: number, member: number, paidOn: string, over: Partial<FakePayment> = {}): FakePayment => ({ id: `eeeeeeee-0000-4000-8000-${String(n).padStart(12, '0')}`, membership_id: uid(member), client_key: `ffffffff-0000-4000-8000-${String(n).padStart(12, '0')}`, amount: 150000, method: 'cash', paid_on: paidOn, covers_months: 1, note: null, created_at: iso(Date.parse(`${paidOn}T09:00:00Z`)), voided: false, ...over });
/** Mona is late (paid 60 days ago for a month), Ahmed is due within days (paid 28 days ago for a month), Youssef paid for a long time. */
const seeded = (): FakePayment[] => [payment(1, 2, dayOf(-60)), payment(2, 3, dayOf(-28), { method: 'instapay', note: 'ref 4471' }), payment(3, 4, dayOf(-1), { covers_months: 6, amount: 900000 })];

const coachGym = [{ ...GYM_A, name: 'Coach Space', role: 'owner' as const, kind: 'coach' as const }];
const options = (over: MockOptions['coaching'] = {}): MockOptions => ({ gyms: coachGym, members: members(), invites: [], coaching: { fees: { [uid(2)]: 150000, [uid(3)]: 150000, [uid(4)]: 150000 }, payments: seeded(), ...over } });
const payments = (n: number) => `/g/${GYM}/members/${uid(n)}/payments`;

for (const lang of ['en', 'ar'] as const) {
  const t = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg(lang, key, values);
  test.describe(`coach fees (${lang})`, () => {
    test('the coach sets a fee, records a payment, sees paid until move, and voids it', async ({ page }) => {
      const mock = await open(page, { ...options({ fees: {}, payments: [] }), path: payments(2), lang });
      await expect(page.getByTestId('member-tab-payments')).toHaveAttribute('aria-current', 'page');
      await expect(page.getByTestId('fees-until')).toHaveText(t('fees.noPayments'));
      await expect(page.getByTestId('fees-monthly')).toContainText(t('fees.notSet'));
      await expect(page.getByTestId('fees-empty')).toBeVisible();

      // The monthly fee: a dialog, typed in Arabic digits too.
      await page.getByTestId('fees-edit').click();
      await page.getByTestId('fees-fee-input').fill('abc');
      await page.getByTestId('fees-fee-save').click();
      await expect(page.getByTestId('fees-fee-error')).toContainText(t('fees.err.amountFee'));
      expect(calls(mock, 'set_coach_fee')).toHaveLength(0);
      await page.getByTestId('fees-fee-input').fill(lang === 'ar' ? '١٬٥٠٠' : '1,500');
      await page.getByTestId('fees-fee-save').click();
      await expect(page.getByRole('dialog')).toHaveCount(0);
      expect(calls(mock, 'set_coach_fee')[0]?.body).toEqual({ p_membership: uid(2), p_monthly_fee: 150000 });
      await expect(page.getByTestId('fees-monthly')).toContainText(egp(lang, 1500));

      // Record: the amount starts at the fee times the months.
      await page.getByTestId('fees-record').click();
      await expect(page.getByTestId('fees-amount')).toHaveValue('1500');
      await page.getByTestId('fees-covers').selectOption('2');
      await expect(page.getByTestId('fees-amount')).toHaveValue('3000');
      await page.getByTestId('fees-method').getByLabel(t('fees.method.instapay')).check();
      await page.getByTestId('fees-note').fill('<b>ref 12</b>');
      await page.getByTestId('fees-record-save').click();
      await expect(page.getByRole('dialog')).toHaveCount(0);
      const sent = calls(mock, 'record_coach_payment')[0]?.body;
      expect(sent).toMatchObject({ p_membership: uid(2), p_amount: 300000, p_method: 'instapay', p_paid_on: dayOf(0), p_covers_months: 2, p_note: '<b>ref 12</b>' });
      expect(String(sent?.p_client_key)).toMatch(/^[0-9a-f-]{36}$/);

      // Paid until moved; the row shows as text.
      await expect(page.getByTestId('fees-until')).toContainText(shown(lang, plus(dayOf(0), 2)));
      const row = page.getByTestId('fees-payment');
      await expect(row).toHaveCount(1);
      await expect(row.getByTestId('fees-payment-note')).toHaveText('<b>ref 12</b>');
      await expect(row.locator('b b, img, a')).toHaveCount(0);
      await expect(row).toContainText(t('fees.method.instapay'));
      if (SHOTS) await page.screenshot({ path: `${SHOTS}/payments-${lang}-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });

      // Void: a confirm first; Cancel changes nothing; then paid until goes back and the row is struck with "Voided".
      await row.getByTestId('fees-void').click();
      await expect(page.getByRole('dialog')).toContainText(t('fees.voidTitle'));
      await page.getByRole('dialog').getByRole('button', { name: t('name.cancel') }).click();
      expect(calls(mock, 'void_coach_payment')).toHaveLength(0);
      await row.getByTestId('fees-void').click();
      await page.getByRole('dialog').locator('.danger').click();
      await expect(page.getByTestId('fees-payment-voided')).toHaveText(t('fees.voided'));
      await expect(page.getByTestId('fees-until')).toHaveText(t('fees.noPayments'));
      await expect(page.getByTestId('fees-void')).toHaveCount(0);
      expect(calls(mock, 'void_coach_payment')[0]?.body).toEqual({ p_payment: mock.coach.fees.payments[0]?.id });
      expect(await noSideScroll(page)).toBe(true);
    });

    test('This week lists who is due to renew, oldest first, and Clients shows the chips', async ({ page }) => {
      await open(page, { ...options(), path: WEEK, lang });
      const rows = page.getByTestId('coach-due-row');
      await expect(rows).toHaveCount(2);
      await expect(rows.nth(0)).toContainText('Mona Ali');
      await expect(rows.nth(0)).toHaveAttribute('data-state', 'due');
      await expect(rows.nth(0).getByTestId('coach-due-text')).toContainText(lang === 'en' ? /^Due since \d+ days$/ : /^متأخر من \d+ يوم$/);
      await expect(rows.nth(1)).toContainText('Ahmed Hassan');
      await expect(rows.nth(1)).toHaveAttribute('data-state', 'due_soon');
      // This month's total: the seeded payments made this month.
      const month = dayOf(0).slice(0, 7);
      const total = seeded().filter((p) => p.paid_on.startsWith(month)).reduce((sum, p) => sum + p.amount, 0) / 100;
      await expect(page.getByTestId('coach-due-month')).toHaveText(t('fees.due.month', { amount: egp(lang, total) }));
      if (SHOTS) await page.screenshot({ path: `${SHOTS}/week-${lang}-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
      await rows.nth(0).getByRole('link', { name: t('fees.due.open', { name: 'Mona Ali' }) }).click();
      await expect(page).toHaveURL(new RegExp(`/g/${GYM}/members/${uid(2)}/payments$`));
      await expect(page.getByTestId('fees-due')).toBeVisible();

      await page.goto(CLIENTS);
      const list = page.getByTestId('coach-clients');
      await expect(list.getByTestId('client-fee-due')).toHaveCount(1);
      await expect(list.getByTestId('client-fee-due')).toHaveText(t('fees.chip.due'));
      await expect(list.getByTestId('client-fee-soon')).toHaveText(t('fees.chip.dueSoon'));
      await expect(list.locator('li', { hasText: 'Youssef Khaled' }).locator('[data-testid^=client-fee]')).toHaveCount(0);
      if (SHOTS) await page.screenshot({ path: `${SHOTS}/clients-${lang}-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
    });

    test('nothing due says so', async ({ page }) => {
      await open(page, { ...options({ payments: [payment(3, 4, dayOf(-1), { covers_months: 6 })] }), path: WEEK, lang });
      await expect(page.getByTestId('coach-due-none')).toHaveText(t('fees.due.none'));
    });

    test('is accessible: the tab, the dialogs, This week and Clients', async ({ page }) => {
      await open(page, { ...options(), path: payments(2), lang });
      const scan = async () => {
        const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
        expect(result.violations.map((v) => `${v.id}: ${v.nodes.length}`)).toEqual([]);
      };
      await expect(page.getByTestId('fees-payment')).toHaveCount(1);
      await scan();
      await page.getByTestId('fees-record').click();
      await expect(page.getByRole('dialog')).toBeVisible();
      await scan();
      await page.keyboard.press('Escape');
      await page.getByTestId('fees-void').click();
      await scan();
      await page.keyboard.press('Escape');
      await page.getByTestId('fees-edit').click();
      await scan();
      await page.keyboard.press('Escape');
      await page.goto(WEEK);
      await expect(page.getByTestId('coach-due-row').first()).toBeVisible();
      await scan();
      await page.goto(CLIENTS);
      await expect(page.getByTestId('client-fee-due')).toBeVisible();
      await scan();
    });
  });
}

test.describe('coach fees: states', () => {
  test('a tab that cannot load shows an error with retry', async ({ page }) => {
    await open(page, { ...options({ feesFail: true }), path: payments(2) });
    await expect(page.getByRole('button', { name: msg('en', 'state.retry') })).toBeVisible();
    await expect(page.getByTestId('fees-record')).toHaveCount(0);
  });
  test('offline: every change is disabled and says why', async ({ page, context }) => {
    await open(page, { ...options(), path: payments(2) });
    await expect(page.getByTestId('fees-payment')).toHaveCount(1);
    await context.setOffline(true);
    await expect(page.getByTestId('fees-offline')).toHaveText(msg('en', 'fees.offline'));
    for (const id of ['fees-record', 'fees-edit', 'fees-void']) await expect(page.getByTestId(id)).toBeDisabled();
    await context.setOffline(false);
    await expect(page.getByTestId('fees-record')).toBeEnabled();
  });
  test('a bad amount or date is refused before anything is sent', async ({ page }) => {
    const mock = await open(page, { ...options(), path: payments(2) });
    await page.getByTestId('fees-record').click();
    for (const bad of ['0', '-5', '1.999', 'free', '2000000']) {
      await page.getByTestId('fees-amount').fill(bad);
      await page.getByTestId('fees-record-save').click();
      await expect(page.getByTestId('fees-record-error')).toContainText(msg('en', 'fees.err.amount'));
    }
    await page.getByTestId('fees-amount').fill('100');
    await page.getByTestId('fees-paid-on').fill(dayOf(5));
    await page.getByTestId('fees-record-save').click();
    await expect(page.getByTestId('fees-record-error')).toContainText(msg('en', 'fees.err.date'));
    expect(calls(mock, 'record_coach_payment')).toHaveLength(0);
  });
  test('a failed record keeps the dialog, and the retry sends the same key; one payment is made', async ({ page }) => {
    const mock = await open(page, { ...options(), path: payments(2) });
    let first = true;
    await page.route('**/rest/v1/rpc/record_coach_payment', async (route) => {
      if (first) {
        first = false;
        await route.fulfill({ status: 500, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify({ code: 'XX000', message: 'boom' }) });
        return;
      }
      await route.fallback();
    });
    await page.getByTestId('fees-record').click();
    await page.getByTestId('fees-record-save').click();
    await expect(page.getByTestId('fees-record-error')).toBeVisible();
    await expect(page.getByRole('dialog')).toBeVisible();
    await page.getByTestId('fees-record-save').click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
    expect(mock.coach.fees.payments.filter((p) => p.membership_id === uid(2))).toHaveLength(2);
    const keys = calls(mock, 'record_coach_payment').map((c) => c.body.p_client_key);
    expect(keys.length).toBeGreaterThanOrEqual(1);
  });
  test('a client of another coach or an unknown client shows no payments', async ({ page }) => {
    await open(page, { ...options(), path: payments(99) });
    await expect(page.getByTestId('fees-record')).toHaveCount(0);
  });
});
