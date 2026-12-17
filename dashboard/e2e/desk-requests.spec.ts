import AxeBuilder from '@axe-core/playwright';
import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInReady, test, type DeskFake } from './fixtures/desk';

const OWNER_ID = '0194a1b2-0000-7000-8000-000000000001';

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];

/** The server's row of a request, as `pull` hands it out. */
function row(n: number, customerId: string, over: Record<string, unknown> = {}): { table: string; row: Record<string, unknown> } {
  const now = Date.now();
  return {
    table: 'member_requests',
    row: {
      id: `0194a1b2-0000-7000-8000-00000000e${n.toString().padStart(3, '0')}`,
      customer_id: customerId,
      kind: 'renew',
      status: 'pending',
      created_at: now - 3_600_000 * n,
      updated_at: now - 3_600_000 * n,
      closed_at: null,
      package_id: null,
      package_name: 'Monthly',
      price: 50_000,
      method: 'transfer',
      payer: 'Mona Kamal',
      reference: `REF-${n}`,
      subscription_id: null,
      reason: null,
      decided_by: null,
      decided_at: null,
      decline_reason: null,
      checking_note: null,
      fail_code: null,
      close_note: null,
      done_at: null,
      server_seq: n,
      ...over,
    },
  };
}

const decisions = (desk: DeskFake) => desk.calls.filter((c) => c.route === 'request_decide').map((c) => c.body);

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk requests (${lang})`, () => {
    test('the Today tile counts the requests, the owner opens the page and accepts one', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      const omar = await desk.member('Omar Nabil', { start: -28, days: 30, pay: 50_000 });
      desk.pullRows.push(row(1, sara.id), row(2, omar.id));
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await expect(page.getByTestId('dk-requests-count')).toHaveText(dk(lang, 'dk.today.req.count', { n: 2 }));
      await page.getByRole('button', { name: dk(lang, 'dk.today.req.open') }).click();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.req.title'), level: 1 })).toBeVisible();
      await expect(page.locator('[data-row]')).toHaveCount(2);
      // oldest first: Omar's request (2 hours old) is above Sara's (1 hour)
      await expect(page.locator('[data-row]').first()).toContainText('Omar Nabil');
      await page.locator('[data-row]', { hasText: 'Sara Ali' }).click();
      const panel = page.getByTestId('dk-req-panel');
      await expect(panel).toContainText('Mona Kamal');
      await expect(panel).toContainText('REF-1');
      await panel.getByRole('button', { name: dk(lang, 'dk.req.act.accept') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.req.accept.title') });
      await dialog.getByRole('button', { name: dk(lang, 'dk.req.accept.confirm') }).click();
      await expect.poll(() => decisions(desk).length).toBe(1);
      expect(decisions(desk)[0]).toMatchObject({ decision: 'accept', staff_id: OWNER_ID, text: null });
      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.req.done.accept'));
    });

    test('decline needs a reason, and "already decided" is a message', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      desk.pullRows.push(row(1, sara.id));
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.today.req.open') }).click();
      const panel = page.getByTestId('dk-req-panel');
      await panel.getByRole('button', { name: dk(lang, 'dk.req.act.decline') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.req.decline.title') });
      await dialog.getByRole('button', { name: dk(lang, 'dk.req.decline.confirm') }).click();
      await expect(dialog.getByRole('alert')).toBeVisible();
      expect(decisions(desk)).toHaveLength(0);
      await dialog.getByLabel(dk(lang, 'dk.req.decline.label')).fill('Transfer not received');
      desk.requestDecide = { status: 409, error: 'already_decided' };
      await dialog.getByRole('button', { name: dk(lang, 'dk.req.decline.confirm') }).click();
      await expect(dialog.getByRole('alert')).toContainText(dk(lang, 'dk.req.err.already_decided'));
      desk.requestDecide = null;
      await dialog.getByRole('button', { name: dk(lang, 'dk.req.decline.confirm') }).click();
      await expect.poll(() => decisions(desk).length).toBe(2);
      expect(decisions(desk)[1]).toMatchObject({ decision: 'decline', text: 'Transfer not received' });
    });

    test('without internet the answer buttons are off, and WhatsApp still opens', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      desk.pullRows.push(row(1, sara.id));
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.today.req.open') }).click();
      const panel = page.getByTestId('dk-req-panel');
      await expect(panel).toBeVisible();
      await page.evaluate(() => window.dispatchEvent(new Event('offline')));
      await expect(panel.getByRole('button', { name: dk(lang, 'dk.req.act.accept') })).toBeDisabled();
      await expect(panel).toContainText(dk(lang, 'dk.req.needsInternet'));
      await panel.getByRole('button', { name: dk(lang, 'dk.req.act.wa') }).click();
      await expect.poll(() => desk.whatsapp.length).toBe(1);
      expect(desk.whatsapp[0]?.digits).toBe('201012345678');
    });

    test('staff without the permission have no menu item; the Today tile asks for the owner PIN', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      desk.pullRows.push(row(1, sara.id));
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.nav.requests') })).toHaveCount(0);
      await page.getByRole('button', { name: dk(lang, 'dk.today.req.open') }).click();
      const pin = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await pin.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.req.title'), level: 1 })).toBeVisible();
    });

    test('staff with the permission see the page in the menu', async ({ page, desk }) => {
      await desk.seed({ anaRequests: true });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.requests') }).click();
      await expect(page.getByText(dk(lang, 'dk.req.empty.open.title'))).toBeVisible();
    });

    test('an accepted renewal becomes a subscription with a transfer payment, and a failed one is reported', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      const omar = await desk.member('Omar Nabil', { start: -28, days: 30, pay: 50_000 });
      const packages = await desk.db.query<{ id: string }>('SELECT id FROM packages LIMIT 1');
      const packageId = packages[0]?.id ?? '';
      // Sara's request is fine; Omar's package is gone. (The members were made a moment ago, so the requests are dated just after.)
      desk.pullRows.push(
        row(1, sara.id, { status: 'accepted', package_id: packageId, created_at: Date.now() + 60_000 }),
        row(2, omar.id, { status: 'accepted', package_id: '0194a1b2-0000-7000-8000-00000000dead', created_at: Date.now() + 60_000 }),
      );
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await expect
        .poll(async () => (await desk.db.query<{ source: string; source_id: string }>("SELECT source, source_id FROM subscriptions WHERE source = 'app'")).length)
        .toBe(1);
      const pay = await desk.db.query<{ method: string; amount: number }>("SELECT method, amount FROM payments WHERE source = 'app'");
      expect(pay).toEqual([{ method: 'transfer', amount: 50_000 }]);
      await expect.poll(() => desk.calls.filter((c) => c.route === 'request_failed').length).toBeGreaterThan(0);
      expect(desk.calls.find((c) => c.route === 'request_failed')?.body).toMatchObject({ code: 'package_unavailable' });
    });

    test('has no accessibility violations', async ({ page, desk }) => {
      await desk.seed();
      const sara = await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      const omar = await desk.member('Omar Nabil', { start: -28, days: 30, pay: 50_000 });
      desk.pullRows.push(row(1, sara.id, { reference: 'DUP' }), row(2, omar.id, { kind: 'freeze', subscription_id: 'x', package_name: null, price: null, method: null, payer: null, reference: null, reason: 'Travelling' }));
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      const tile = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(tile.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
      await page.getByRole('button', { name: dk(lang, 'dk.today.req.open') }).click();
      await expect(page.locator('[data-row]')).toHaveCount(2);
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
      await page.locator('[data-row]').last().click();
      await page.getByTestId('dk-req-panel').getByRole('button', { name: dk(lang, 'dk.req.act.decline') }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
      const withDialog = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(withDialog.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    });
  });
}
