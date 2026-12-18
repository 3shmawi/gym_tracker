import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type DeskFake, type Lang } from './fixtures/desk';
import { formatMoney } from '../src/desk/format';

/** Ana may sell and renew here (a counter person who cannot give big discounts, freeze past the limit or void). */
async function anaMaySubscribe(desk: DeskFake): Promise<void> {
  await desk.db.tx([{ sql: "UPDATE desk_staff SET permissions = ? WHERE name = 'Ana'", params: [JSON.stringify(['sell', 'subscribe'])] }]);
}

const ownerPin = async (page: Page, lang: Lang): Promise<void> => {
  const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
  await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
  await page.keyboard.press('Enter');
};

const toSell = async (page: Page, lang: Lang, key: 'dk.mp.sell.renew' | 'dk.mp.sell.new' = 'dk.mp.sell.renew'): Promise<void> => {
  await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
  await page.getByRole('button', { name: new RegExp(dk(lang, key)) }).click();
  await expect(page.locator('.dk-sell h1')).toBeVisible();
};

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk subscriptions (${lang})`, () => {
    test('renew as staff: a discount over the limit needs the owner PIN, part is paid, Ctrl+Enter confirms, the debt shows', async ({ page, desk }) => {
      await desk.seed();
      await anaMaySubscribe(desk);
      const mona = await desk.member('Mona Said', { start: -31, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', '111111');
      await toSell(page, lang);
      await expect(page.locator('.dk-sell h1')).toContainText(dk(lang, 'dk.sub.titleRenew1'));
      await expect(page.locator('.dk-pkg[aria-pressed="true"]')).toHaveCount(1);

      const packageName = await page.locator('.dk-pkg[aria-pressed="true"] b').innerText();
      await page.getByLabel(dk(lang, 'dk.sub.discount')).fill('100');
      const strip = page.getByRole('alert').filter({ hasText: '20%' });
      await expect(strip).toContainText('10%');
      await strip.getByRole('button', { name: dk(lang, 'dk.sub.ownerPin') }).click();
      await ownerPin(page, lang);
      await expect(page.locator('.dk-approved')).toHaveText(dk(lang, 'dk.sub.discount.approved'));

      await page.getByLabel(dk(lang, 'dk.sub.paidNow')).fill('200');
      await expect(page.locator('.dk-debt-line')).toHaveText(dk(lang, 'dk.sub.debtLine', { amount: formatMoney(lang, 20_000) }));
      await page.keyboard.press('Control+Enter');

      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.sub.sold', { name: packageName }));
      await expect(page.locator('.dk-panel .dk-stats .debt')).toContainText(formatMoney(lang, 20_000));
      await expect(page.locator('.dk-subs li')).toHaveCount(2);
      const subs = await desk.db.query<{ discount: number; agreed_price: number; discount_approved_by: string | null }>('SELECT discount, agreed_price, discount_approved_by FROM subscriptions WHERE customer_id = ? ORDER BY created_at DESC', [mona.id]);
      expect(subs).toHaveLength(2);
      expect(subs[0]).toMatchObject({ discount: 10_000, agreed_price: 40_000 });
      expect(subs[0]?.discount_approved_by).not.toBeNull();
    });

    test('freeze, unfreeze, extend and void from the sale screen', async ({ page, desk }) => {
      await desk.seed();
      const amr = await desk.member('Amr Hassan', { start: -5, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSell(page, lang);

      await page.getByRole('button', { name: dk(lang, 'dk.sub.freeze.do') }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.sub.freeze.confirmTitle') })).toBeVisible();
      await page.getByRole('dialog').locator('button[type=submit]').click(); // a plain confirmation starts on Cancel
      await expect(page.getByRole('button', { name: dk(lang, 'dk.sub.freeze.undo') })).toBeVisible();
      await page.getByRole('button', { name: dk(lang, 'dk.sub.freeze.undo') }).click();
      await page.getByRole('dialog').locator('button[type=submit]').click(); // a plain confirmation starts on Cancel
      await expect(page.getByRole('button', { name: dk(lang, 'dk.sub.freeze.do') })).toBeVisible();
      expect(await desk.db.query<{ kind: string }>('SELECT kind FROM subscription_events ORDER BY created_at, id')).toEqual([{ kind: 'frozen' }, { kind: 'unfrozen' }]);

      await page.getByRole('button', { name: dk(lang, 'dk.sub.extend') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.sub.extend.title') });
      await dialog.getByLabel(dk(lang, 'dk.sub.extend.days')).fill('4');
      await dialog.getByLabel(dk(lang, 'dk.sub.extend.reason'), { exact: true }).fill('machine broke');
      await page.keyboard.press('Enter');
      await expect(dialog).toBeHidden();
      expect(await desk.db.query<{ days: number; reason: string }>("SELECT days, reason FROM subscription_events WHERE kind = 'extended'")).toEqual([{ days: 4, reason: 'machine broke' }]);

      await page.getByRole('button', { name: dk(lang, 'dk.sub.void.button'), exact: true }).click();
      await expect(page.locator('#dk-void-err')).toHaveText(dk(lang, 'dk.sub.void.reasonRequired'));
      await page.getByLabel(dk(lang, 'dk.sub.void.reason')).fill('entered twice');
      await page.getByRole('button', { name: dk(lang, 'dk.sub.void.button'), exact: true }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.sub.void.confirmTitle') })).toContainText(dk(lang, 'dk.sub.void.confirmBody'));
      await page.getByRole('dialog').locator('button[type=submit]').click(); // a plain confirmation starts on Cancel
      await expect(page.locator('.dk-aside-card')).toHaveCount(0);
      expect(await desk.db.query<{ reason: string }>("SELECT reason FROM subscription_events WHERE kind = 'voided'")).toEqual([{ reason: 'entered twice' }]);
      expect(amr.id).toBeTruthy();
    });

    test('Esc goes back to the member and F5 from the check-in of an expired member opens the sale screen', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Adel', { start: -31, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await page.keyboard.type(sara.barcode);
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-result.tone-err')).toBeVisible();
      await expect(page.getByRole('button', { name: new RegExp(dk(lang, 'dk.ci.renew')) })).toBeVisible();
      await page.keyboard.press('F5');
      await expect(page.locator('.dk-sell h1')).toContainText(dk(lang, 'dk.sub.titleRenew1'));
      await expect(page.getByRole('button', { name: dk(lang, 'dk.nav.members') })).toHaveAttribute('aria-current', 'page');
      await page.keyboard.press('Escape');
      await expect(page.locator('.dk-panel h2')).toHaveText('Sara Adel');
    });
  });
}
