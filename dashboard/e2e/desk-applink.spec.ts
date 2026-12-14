import { dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

// Gym card links and check-ins from the Azm app (docs/designs/gym_desk.md §6.14):
// the link code on the member page, and a pulled request that becomes a check-in.

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk app link (${lang})`, () => {
    test('the member page makes a link code, shows it once and forgets it', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Karim Sami', { start: 0 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      // The member must have reached the server first (the fake push marks the outbox sent).
      await expect.poll(() => desk.calls.some((c) => c.route === 'push')).toBe(true);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await expect(page.locator('.dk-panel h2')).toHaveText('Karim Sami');
      await page.getByRole('button', { name: dk(lang, 'dk.link.open') }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog.locator('.dk-linkcode')).toHaveText('K7QMR2');
      await expect(dialog).toContainText(dk(lang, 'dk.link.valid'));
      expect(desk.calls.filter((c) => c.route === 'link_code')).toHaveLength(1);
      await dialog.getByRole('button', { name: dk(lang, 'dk.link.done') }).click();
      await expect(dialog).toHaveCount(0);
      expect(await page.content()).not.toContain('K7QMR2');
    });

    test('a throttled server says so and offers to try again', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Karim Sami', { start: 0 });
      desk.linkCode = { status: 429, error: 'throttled' };
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await expect.poll(() => desk.calls.some((c) => c.route === 'push')).toBe(true);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.link.open') }).click();
      await expect(page.getByRole('dialog').getByRole('alert')).toContainText(dk(lang, 'dk.link.err.throttled'));
      desk.linkCode = { code: 'M4NPQ8' };
      await page.getByRole('button', { name: dk(lang, 'dk.link.retry') }).click();
      await expect(page.locator('.dk-linkcode')).toHaveText('M4NPQ8');
    });

    test('a pulled request becomes a check-in marked "from the app", and is sent back with its request id', async ({ page, desk }) => {
      await desk.seed();
      const member = await desk.member('Mona Said', { start: -20, days: 10 });
      const requestId = '0194a1b2-0000-7000-8000-0000000000c1';
      desk.pullRows.push({
        table: 'checkin_requests',
        row: { id: requestId, customer_id: member.id, at: Date.now() - 60_000, business_date: new Date().toISOString().slice(0, 10), hint: 'active', status: 'pending', recorded_at: null, server_seq: 1 },
      });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.keyboard.press('F2');
      const item = page.locator('.dk-today-list .dk-item');
      await expect(item).toHaveCount(1);
      await expect(item).toContainText('Mona Said');
      await expect(item).toContainText(dk(lang, 'dk.ci.fromApp'));
      await expect.poll(() => JSON.stringify(desk.calls.filter((c) => c.route === 'push').map((c) => c.body))).toContain(requestId);
    });
  });
}
