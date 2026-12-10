import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk check-in (${lang})`, () => {
    test('add a member, scan the card: allowed, then "already in"', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);

      // F3 opens the form; the new card number is shown and the member page opens.
      await page.keyboard.press('F3');
      await page.getByLabel(dk(lang, 'dk.mf.name')).fill('Mona Said');
      await page.getByLabel(dk(lang, 'dk.mf.phone')).fill('01001234567');
      await page.keyboard.press('Enter');
      const notice = page.locator('.dk-notice');
      await expect(notice).toContainText('A00000001');
      await expect(page.locator('.dk-panel h2')).toHaveText('Mona Said');

      // Selling is not on screen yet (W2b-2): the fixture stands in for it.
      await desk.sellTo('A00000001');

      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await page.keyboard.type('a00000001');
      await page.keyboard.press('Enter');
      const result = page.locator('.dk-result-wrap');
      await expect(result).toContainText('Mona Said');
      await expect(result.locator('.dk-result')).toHaveClass(/tone-ok/);
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toHaveValue('');

      // the cursor is back in the field: the next scan needs no click
      await page.keyboard.type('A00000001');
      await page.keyboard.press('Enter');
      await expect(result.locator('.dk-result')).toHaveClass(/tone-keep/);
      await expect(page.locator('.dk-today-list .dk-item')).toHaveCount(1);
    });

    test('an unknown card offers a new member', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await page.keyboard.type('A99999999');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-result-wrap')).toContainText('A99999999');
      await page.locator('.dk-result-acts .btn').click();
      await expect(page.getByRole('dialog')).toBeVisible();
    });

    test('a refused member is let in with the owner PIN and a reason; the owner is told', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Karim Sami', { start: -20, days: 10 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await page.keyboard.type('Karim');
      await page.keyboard.press('Enter');
      await page.locator('.dk-matches .dk-row').first().click();
      await expect(page.locator('.dk-result')).toHaveClass(/tone-err/);

      await page.keyboard.press('F8');
      const owner = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await owner.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      const reason = page.getByLabel(dk(lang, 'dk.ci.reason'), { exact: true });
      await expect(reason).toBeFocused();
      await page.keyboard.press('Enter');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.err.required'));
      await reason.fill('will renew tomorrow');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-result')).toHaveClass(/tone-new/);
      await expect(page.locator('.dk-today-list')).toContainText('will renew tomorrow');
      const events = await desk.db.query<{ details: string }>("SELECT details FROM staff_events WHERE kind = 'owner_pin_used'");
      expect(events).toHaveLength(1);
      // wrong PIN first would have kept the reason dialog closed: covered by the unit tests.
    });

    test('a check-in is voided with a reason', async ({ page, desk }) => {
      await desk.seed();
      const m = await desk.member('Sara Adel', { start: 0 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await page.keyboard.type(m.barcode);
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-item')).toHaveCount(1);
      await page.getByRole('button', { name: dk(lang, 'dk.ci.void.row', { name: 'Sara Adel' }) }).click();
      await page.getByLabel(dk(lang, 'dk.ci.reason'), { exact: true }).fill('scanned twice');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-item.voided')).toHaveCount(1);
    });
  });
}
