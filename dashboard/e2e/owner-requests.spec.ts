import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeMemberRequest } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

// The owner's Requests page and the "Pay by transfer" card (migration 0048,
// docs/designs/member_requests.md 6.3). The RPCs are faked in e2e/fixtures/supabase.ts.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const PATH = `/g/${GYM_A.id}/requests`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const calls = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

const ID1 = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const ID2 = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c12';
const ID3 = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c13';

const renewal = (over: Partial<FakeMemberRequest> = {}): FakeMemberRequest => ({
  id: ID1,
  gym_id: GYM_A.id,
  kind: 'renew',
  status: 'pending',
  created_at: new Date(Date.now() - 3_600_000).toISOString(),
  name: 'Sara Ali',
  phone: '01012345678',
  package_name: 'Monthly',
  price: 50_000,
  method: 'transfer',
  payer: 'Sara A.',
  reference: 'ABC-123',
  ...over,
});
const freeze = (over: Partial<FakeMemberRequest> = {}): FakeMemberRequest => ({
  id: ID2,
  gym_id: GYM_A.id,
  kind: 'freeze',
  status: 'pending',
  created_at: new Date(Date.now() - 7_200_000).toISOString(),
  name: 'Omar Hany',
  phone: '01111111111',
  reason: 'Travelling',
  ...over,
});

async function goTo(page: Page, lang: Lang = 'en') {
  if (isPhone(page)) await (await tools(page, lang)).getByRole('link', { name: new RegExp(msg(lang, 'nav.requests')) }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: new RegExp(msg(lang, 'nav.requests')) }).click();
}

test.describe('owner: Requests', () => {
  test('shows the open count on the nav and lists the open requests', async ({ page }) => {
    const mock = await open(page, { path: `/g/${GYM_A.id}/alerts`, memberRequests: { items: [renewal(), freeze()] } });
    if (!isPhone(page)) await expect(page.getByTestId('nav-requests-count')).toHaveText('2');
    await goTo(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/requests$`));
    await expect(page.getByRole('heading', { level: 1, name: en('owr.title') })).toBeVisible();
    await expect(page.getByTestId('req-items').getByRole('listitem')).toHaveCount(2);
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText('Sara Ali');
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText('ABC-123');
    await expect(page.getByTestId(`req-item-${ID2}`)).toContainText('Travelling');
    expect(calls(mock, 'member_requests_list')[0]?.body).toEqual({ p_gym_id: GYM_A.id, p_filter: 'open', p_before: null });
  });

  test('accepts a request after asking, and the list and the count follow', async ({ page }) => {
    const mock = await open(page, { path: PATH, memberRequests: { items: [renewal()] } });
    await page.getByTestId('req-accept').click();
    await expect(page.getByRole('dialog')).toContainText(en('owr.accept.renew'));
    await page.getByTestId('req-cancel').click();
    expect(calls(mock, 'member_request_decide')).toHaveLength(0);
    await page.getByTestId('req-accept').click();
    await page.getByTestId('req-submit').click();
    await expect(page.getByTestId('req-ok')).toHaveText(en('owr.done.accept'));
    expect(calls(mock, 'member_request_decide')[0]?.body).toEqual({ p_id: ID1, p_decision: 'accept', p_text: null });
    // an accepted request stays open (the desk has not applied it) and can be closed by hand
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText(en('owr.applying'));
  });

  test('declines with a reason: the reason is needed and goes to the server cleaned', async ({ page }) => {
    const mock = await open(page, { path: PATH, memberRequests: { items: [renewal()] } });
    await page.getByTestId('req-decline').click();
    await expect(page.getByTestId('req-submit')).toBeDisabled();
    await page.getByTestId('req-text').fill('   We did not get the transfer   ');
    await page.getByTestId('req-submit').click();
    await expect(page.getByTestId('req-ok')).toHaveText(en('owr.done.decline'));
    expect(calls(mock, 'member_request_decide')[0]?.body).toEqual({ p_id: ID1, p_decision: 'decline', p_text: 'We did not get the transfer' });
    await expect(page.getByTestId('req-empty')).toBeVisible();
    await page.getByTestId('req-filter-closed').click();
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText('We did not get the transfer');
  });

  test('a lost race says so and shows what is true now', async ({ page }) => {
    await open(page, { path: PATH, memberRequests: { items: [renewal()], decide: 'already_decided' } });
    await page.getByTestId('req-checking').click();
    await page.getByTestId('req-text').fill('Looking at the bank');
    await page.getByTestId('req-submit').click();
    await expect(page.getByTestId('req-error')).toHaveText(en('owr.err.already_decided'));
    await expect(page.getByRole('dialog')).toHaveCount(0);
  });

  test('closes a failed request by hand with a note', async ({ page }) => {
    const mock = await open(page, { path: PATH, memberRequests: { items: [renewal({ status: 'failed', fail_code: 'price_changed' })] } });
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText('the package price changed');
    await page.getByTestId('req-close').click();
    await page.getByTestId('req-text').fill('Called the member');
    await page.getByTestId('req-submit').click();
    await expect(page.getByTestId('req-ok')).toHaveText(en('owr.done.close'));
    expect(calls(mock, 'member_request_close')[0]?.body).toEqual({ p_id: ID1, p_note: 'Called the member' });
  });

  test('warns when the reference was used before, and opens WhatsApp only on wa.me', async ({ page }) => {
    await open(page, { path: PATH, memberRequests: { items: [renewal({ reference_seen_on: '2026-01-05' })] } });
    await expect(page.getByTestId('req-ref-seen')).toContainText('5 Jan 2026');
    await page.evaluate(() => {
      (window as unknown as { __opened: string[] }).__opened = [];
      window.open = (url) => {
        (window as unknown as { __opened: string[] }).__opened.push(String(url));
        return null;
      };
    });
    await page.getByTestId('req-wa').click();
    const opened = await page.evaluate(() => (window as unknown as { __opened: string[] }).__opened);
    expect(opened).toHaveLength(1);
    expect(opened[0]).toMatch(/^https:\/\/wa\.me\/201012345678\?text=/);
  });

  test('hostile text from a member is shown as text', async ({ page }) => {
    await open(page, { path: PATH, memberRequests: { items: [renewal({ payer: '<img src=x onerror=alert(1)>', reference: 'A-1' })] } });
    await expect(page.getByTestId(`req-item-${ID1}`)).toContainText('<img src=x onerror=alert(1)>');
    await expect(page.getByTestId(`req-item-${ID1}`).locator('img')).toHaveCount(0);
  });

  test('the answer buttons are off while offline', async ({ page }) => {
    await open(page, { path: PATH, memberRequests: { items: [renewal()] } });
    await expect(page.getByTestId('req-accept')).toBeVisible();
    await page.context().setOffline(true);
    await expect(page.getByTestId('req-accept')).toBeDisabled();
    await expect(page.getByTestId('req-decline')).toBeDisabled();
  });

  test('a failed list shows an error with retry', async ({ page }) => {
    await open(page, { path: PATH, memberRequests: { fails: true } });
    await expect(page.getByRole('button', { name: en('state.retry') })).toBeVisible();
  });

  test('a captain cannot open Requests', async ({ page }) => {
    await open(page, { path: PATH, gyms: [{ ...GYM_A, role: 'captain', permissions: ['members_view', 'desk_reports'] }] });
    await expect(page.getByRole('heading', { level: 1, name: en('owr.title') })).toHaveCount(0);
  });
});

test.describe('owner: Pay by transfer', () => {
  const DESK = `/g/${GYM_A.id}/desk`;

  test('saves the options the owner typed and shows a preview', async ({ page }) => {
    const mock = await open(page, { path: DESK });
    await expect(page.getByTestId('pay-card')).toBeVisible();
    await page.getByTestId('pay-instapay').fill('gym@instapay');
    await page.getByTestId('pay-wallet').fill('01012345678');
    await page.getByTestId('pay-note').fill('Send a screenshot to the desk');
    await page.getByTestId('pay-renew').check();
    await expect(page.getByTestId('pay-preview')).toContainText('gym@instapay');
    await page.getByTestId('pay-save').click();
    await expect(page.getByTestId('pay-saved')).toBeVisible();
    expect(calls(mock, 'gym_pay_options_set')[0]?.body).toEqual({
      p_gym_id: GYM_A.id,
      p_instapay: 'gym@instapay',
      p_wallet: '01012345678',
      p_note: 'Send a screenshot to the desk',
      p_renew_enabled: true,
      p_freeze_enabled: false,
    });
  });

  test('checks each field before sending and shows the server refusal', async ({ page }) => {
    const mock = await open(page, { path: DESK, memberRequests: { payError: 'bad_instapay' } });
    await page.getByTestId('pay-wallet').fill('12345');
    await expect(page.getByTestId('pay-wallet-hint')).toContainText(en('owd.pay.err.bad_wallet'));
    await expect(page.getByTestId('pay-save')).toBeDisabled();
    await page.getByTestId('pay-wallet').fill('');
    await page.getByTestId('pay-instapay').fill('http://ipn.eg/x');
    await expect(page.getByTestId('pay-save')).toBeDisabled();
    await page.getByTestId('pay-instapay').fill('https://ipn.eg/S/abc');
    await page.getByTestId('pay-save').click();
    await expect(page.getByTestId('pay-error')).toHaveText(en('owd.pay.err.bad_instapay'));
    expect(calls(mock, 'gym_pay_options_set')).toHaveLength(1);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe and layout: Requests, the dialog and Pay by transfer (${lang} ${theme})`, async ({ page }) => {
    const scan = async (target: Page) => {
      const results = await new AxeBuilder({ page: target }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`)).toEqual([]);
    };
    await open(page, {
      path: PATH,
      lang,
      theme,
      memberRequests: { items: [renewal({ reference_seen_on: '2026-01-05' }), freeze(), renewal({ id: ID3, status: 'failed', fail_code: 'price_changed', name: 'Mona Said' })] },
    });
    await expect(page.getByTestId('req-items')).toBeVisible();
    await scan(page);
    expect(await noSideScroll(page)).toBe(true);
    await page.getByTestId('req-decline').first().click();
    await expect(page.getByRole('dialog')).toBeVisible();
    await scan(page);
    await page.getByTestId('req-cancel').click();
    await page.getByTestId('req-filter-closed').click();
    await expect(page.getByTestId('req-empty')).toBeVisible();
    await scan(page);

    const card = await page.context().newPage();
    await open(card, { path: `/g/${GYM_A.id}/desk`, lang, theme, memberRequests: { payOptions: { instapay: 'gym@instapay', renew_enabled: true } } });
    await expect(card.getByTestId('pay-card')).toBeVisible();
    await expect(card.getByTestId('pay-instapay')).toHaveValue('gym@instapay');
    await scan(card);
    expect(await noSideScroll(card)).toBe(true);
  });
}
