import AxeBuilder from '@axe-core/playwright';
import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk follow-up (${lang})`, () => {
    test('the owner sees the lists, presses WhatsApp, and the row moves to Contacted', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      await desk.member('Omar Nabil', { start: -28, days: 30, pay: 50_000 });
      await desk.member('Hady Fouad', { phone: '01212345678', start: -2, days: 30, pay: 10_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.fu.title'), level: 1 })).toBeVisible();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(2);
      await expect(page.locator('.dk-table tbody tr', { hasText: 'Omar Nabil' })).toContainText(dk(lang, 'dk.fu.noMobile'));

      await page.getByRole('button', { name: dk(lang, 'dk.fu.wa.to', { name: 'Sara Ali' }) }).click();
      await expect.poll(() => desk.whatsapp.length).toBe(1);
      expect(desk.whatsapp[0]?.digits).toBe('201012345678');
      expect(desk.whatsapp[0]?.text).toContain('Sara Ali');
      expect(desk.whatsapp[0]?.text).not.toMatch(/[{}]/);
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.fu.state.done')) }).click();
      await expect(page.locator('.dk-table tbody tr')).toContainText('Sara Ali');
      expect(await desk.db.query("SELECT list, channel FROM reminders")).toEqual([{ list: 'expiring', channel: 'whatsapp' }]);

      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.fu.list.debt')) }).click();
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.fu.state.all')) }).click();
      await expect(page.locator('.dk-table tbody tr')).toContainText('Hady Fouad');

      await page.getByRole('button', { name: dk(lang, 'dk.nav.today'), exact: true }).click();
      await expect(page.getByTestId('dk-expiring-contacted')).toContainText('1');
    });

    test('a failed open writes no mark', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      desk.whatsappError = 'open_failed';
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.fu.wa.to', { name: 'Sara Ali' }) }).click();
      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.fu.err.open'));
      expect(await desk.db.query('SELECT 1 FROM reminders')).toEqual([]);
    });

    test('staff without remind have no page; the Today tile asks the owner PIN', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.nav.followup') })).toHaveCount(0);
      await page.getByRole('button', { name: dk(lang, 'dk.today.kpi.open') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.fu.title'), level: 1 })).toBeVisible();
      await page.getByRole('button', { name: dk(lang, 'dk.fu.wa.to', { name: 'Sara Ali' }) }).click();
      await expect.poll(() => desk.whatsapp.length).toBe(1);
      await expect.poll(async () => (await desk.db.query('SELECT staff_id FROM reminders')).length).toBe(1);
    });

    test('staff with remind see the page in the menu', async ({ page, desk }) => {
      await desk.seed({ anaRemind: true });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.fu.title'), level: 1 })).toBeVisible();
      await expect(page.getByText(dk(lang, 'dk.fu.empty.expiring.title'))).toBeVisible();
    });

    test('the template editor shows a preview and the budget, and saves a template', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      const box = page.locator('#dk-set-wa-debt');
      await box.fill('Hi {name} - {amount}');
      await expect(page.getByTestId('dk-wa-preview-debt')).not.toContainText('{name}');
      await expect(page.locator('#dk-set-wa-debt-count')).toContainText('1,800');
      await page.locator('#dk-set-whatsapp').getByRole('button', { name: dk(lang, 'dk.set.save') }).click();
      await expect.poll(async () => JSON.stringify(await desk.db.query('SELECT wa_templates FROM settings'))).toContain('Hi {name} - {amount}');
    });

    test('has no accessibility violations', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    });
  });
}
