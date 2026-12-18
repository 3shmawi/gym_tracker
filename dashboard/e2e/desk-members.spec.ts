import { dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk members (${lang})`, () => {
    test('search (Arabic letters fold), tabs with counts, member panel', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('أحمد علي', { start: 0, pay: 50_000 });
      await desk.member('Soon Sara', { start: -25, days: 30, pay: 50_000 });
      await desk.member('Old Omar', { start: -20, days: 10 });
      await desk.member('Nobody Nour');
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(4);
      await expect(page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.active')) })).toContainText('2');

      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.debt')) }).click();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.all')) }).click();

      await page.getByRole('searchbox', { name: dk(lang, 'dk.members.search') }).fill('احمد');
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
      await expect(page.locator('.dk-panel h2')).toHaveText('أحمد علي');
    });

    test('Ctrl K search opens Members; edit a member; archive and undo', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said', { start: 0 });
      await desk.member('Omar Adel', { start: 0 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.keyboard.press('Control+k');
      await expect(page.getByRole('searchbox', { name: dk(lang, 'dk.search.label') })).toBeFocused();
      await page.keyboard.type('mona');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);

      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).click();
      await page.getByLabel(dk(lang, 'dk.mf.name')).fill('Mona Renamed');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-panel h2')).toHaveText('Mona Renamed');

      await page.getByRole('button', { name: dk(lang, 'dk.mp.archive') }).click();
      // The search still finds the archived member, badged, so it can be unarchived later.
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
      await expect(page.locator('.dk-table tbody tr')).toContainText(dk(lang, 'dk.mp.archived'));
      await page.getByRole('button', { name: dk(lang, 'dk.undo') }).click();
      await expect(page.locator('.dk-table tbody tr')).not.toContainText(dk(lang, 'dk.mp.archived'));
    });

    test('deleting a member needs the owner PIN for staff and asks to confirm', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said', { start: 0, phone: '01012345678' });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', '111111');
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.mp.delete') }).click();
      const owner = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await owner.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.mp.delete.title') })).toContainText(dk(lang, 'dk.mp.anonNote'));
      await page.getByRole('dialog', { name: dk(lang, 'dk.mp.delete.title') }).getByRole('button', { name: new RegExp(dk(lang, 'dk.mp.delete.confirm')) }).click();
      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.mp.deleted.note'));
      expect(await desk.db.query("SELECT phone FROM customers WHERE name = 'Deleted customer'")).toEqual([{ phone: null }]);
    });
  });
}

for (const [lang, other] of [['ar', 'Mona Said'], ['en', 'أحمد علي']] as const) {
  test(`a name in the other script and the barcode line up with the page (${lang})`, async ({ page, desk }) => {
    await desk.seed();
    await desk.member(other, { start: 0 });
    await openDesk(page, desk, lang);
    await signInReady(page, 'Owner', OWNER_PIN);
    await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
    const cell = page.locator('.dk-table tbody tr .dk-name-btn .dk-row-main').first();
    const edges = await cell.evaluate((el) => {
      const box = el.getBoundingClientRect();
      return [...el.querySelectorAll('bdi, [dir]')].map((child) => {
        const r = child.getBoundingClientRect();
        return document.documentElement.dir === 'rtl' ? Math.abs(box.right - r.right) : Math.abs(r.left - box.left);
      });
    });
    expect(edges.length).toBe(2);
    for (const gap of edges) expect(gap).toBeLessThan(20);
  });
}
