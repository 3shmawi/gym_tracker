// The audit log screen: pages, the filter, the chain and the ways out.
import { expect, test, type Console } from './fixtures/console.ts';
import { setUp, signIn } from './fixtures/flows.ts';

const rows = (owner: Console) => owner.page.locator('[data-row]');

/** Signed in, in English, with `extra` more entries in the log. */
async function start(owner: Console, extra = 0): Promise<void> {
  await setUp(owner);
  await owner.english();
  for (let i = 0; i < extra; i++) owner.db.write('sign_in');
}

async function openAudit(owner: Console): Promise<void> {
  await owner.page.getByTestId('nav-audit').click();
  await expect(owner.page.getByTestId('audit')).toBeVisible();
}

const failed = { status: 500, headers: { 'access-control-allow-origin': 'https://azm-owner.pages.dev' }, body: '{"ok":false,"error":"error"}' };

test('the tabs: the address stays, the focus moves to the title, the full log opens', async ({ owner, page }) => {
  await start(owner);
  const first = page.viewportSize()!.width <= 700 ? 'Gyms' : 'Gyms and coaches';
  await expect(page.getByRole('navigation', { name: 'Menu' }).getByRole('button')).toHaveText([first, 'Audit log', 'Security'], { useInnerText: true });
  await expect(page.getByTestId('nav-security')).toHaveAttribute('aria-current', 'page');
  await openAudit(owner);
  await expect(owner.h1()).toHaveText('Audit log');
  await expect(owner.h1()).toBeFocused();
  await expect(page.getByTestId('nav-audit')).toHaveAttribute('aria-current', 'page');
  await expect(page.getByTestId('nav-security')).not.toHaveAttribute('aria-current', 'page');
  expect(page.url()).toBe('https://azm-owner.pages.dev/');
  await page.getByTestId('nav-security').click();
  await expect(owner.h1()).toBeFocused();
  await page.getByTestId('full-log').click();
  await expect(owner.h1()).toHaveText('Audit log');
  await expect(owner.h1()).toBeFocused();
  for (const name of ['What', 'Gym', 'Why', 'Passkey', 'When']) await expect(page.getByRole('columnheader', { name })).toBeAttached();
  await expect(page.getByTestId('chain')).toContainText('Chain verified');
  const end = owner.db.log.at(-1)!;
  await expect(page.getByTestId('chain-end')).toContainText(`last_id: ${end.id}`);
  await expect(page.getByTestId('chain-end')).toContainText(`last_hash: ${end.hash!}`);
  await expect(page.getByTestId('older')).toHaveCount(0);
});

test('older entries: every one once, the count said, a failure keeps the rows', async ({ owner, page }) => {
  await start(owner, 120);
  await openAudit(owner);
  await expect(rows(owner)).toHaveCount(50);
  const total = owner.db.log.length;

  owner.override = (route, name) => (name === 'audit' ? route.fulfill(failed) : null);
  await page.getByTestId('older').click();
  await expect(page.getByRole('alert').filter({ hasText: 'Something went wrong' })).toBeVisible();
  await expect(rows(owner)).toHaveCount(50);
  await expect(page.getByTestId('older')).toHaveText('Try again');
  await expect(page.getByTestId('older')).toBeFocused();
  owner.override = null;

  await page.getByTestId('older').click();
  await expect(rows(owner)).toHaveCount(100);
  await expect(page.getByTestId('older-added')).toHaveText('Older entries loaded: 50.');
  await expect(page.getByTestId('older')).toBeFocused();
  await page.getByTestId('older').click();
  await expect(rows(owner)).toHaveCount(total);
  await expect(page.getByTestId('older')).toHaveCount(0);
  // The focus lands on the first of the new entries.
  await expect(rows(owner).nth(100)).toBeFocused();
  const ids = await rows(owner).evaluateAll((all) => all.map((row) => Number(row.getAttribute('data-row'))));
  expect(ids).toEqual(owner.db.log.map((e) => e.id).reverse());
  // The chain still belongs to the newest page.
  await expect(page.getByTestId('chain')).toContainText('Chain verified');
});

test('the filter starts again at the newest, and a late answer is ignored', async ({ owner, page }) => {
  await start(owner);
  owner.db.write('revoke_passkey', 'refused');
  owner.db.write('passkey_added', 'failed');
  await openAudit(owner);
  await page.getByTestId('filter-problems').click();
  await expect(page.getByTestId('filter-problems')).toHaveAttribute('aria-pressed', 'true');
  await expect(rows(owner)).toHaveCount(2);
  await expect(page.getByTestId('audit')).toContainText('Refused');
  await expect(page.getByTestId('audit')).toContainText('Failed');

  let release = () => {};
  const held = new Promise<void>((done) => (release = done));
  let late: Promise<void> | undefined;
  owner.override = (route, name) => {
    if (name !== 'audit' || late) return null;
    late = held.then(() => route.fulfill({ ...failed, status: 200, body: '{"ok":true,"rows":[],"more":false,"chain":null}' }));
    return late;
  };
  await page.getByTestId('filter-all').click();
  await expect(page.getByTestId('loading')).toBeVisible();
  await page.getByTestId('filter-problems').click();
  await expect(rows(owner)).toHaveCount(2);
  release();
  await late;
  await expect(rows(owner)).toHaveCount(2);
  await expect(page.getByTestId('audit-empty')).toHaveCount(0);
});

test('empty, loading, a server error with retry, offline', async ({ owner, page, context }) => {
  await start(owner);
  await openAudit(owner);
  await page.getByTestId('filter-problems').click();
  await expect(page.getByTestId('audit-empty')).toHaveText('Nothing was refused or failed.');

  owner.override = (route, name) => (name === 'audit' ? route.fulfill(failed) : null);
  await page.getByTestId('filter-all').click();
  await expect(page.getByRole('alert')).toContainText('Something went wrong');
  await expect(page.getByTestId('audit')).toHaveCount(0);
  owner.override = null;
  await page.getByTestId('retry').click();
  await expect(page.getByTestId('audit')).toBeVisible();

  await context.setOffline(true);
  await expect(page.getByTestId('offline')).toBeVisible();
  await page.getByTestId('filter-problems').click();
  await expect(page.getByRole('alert')).toContainText("You're offline");
  await context.setOffline(false);
  await page.getByTestId('retry').click();
  await expect(page.getByTestId('audit-empty')).toBeVisible();
});

test('a changed log is said loudly, with the first entry that does not fit', async ({ owner, page }) => {
  await start(owner);
  owner.db.log[1]!.action = 'sign_out';
  await openAudit(owner);
  await expect(page.getByTestId('chain-broken')).toContainText('The log was changed outside the console');
  await expect(page.getByTestId('chain-broken')).toContainText(`is number ${owner.db.log[1]!.id}.`);
  await expect(page.getByTestId('chain')).not.toContainText('Chain verified');
  await expect(page.getByTestId('chain-end')).toBeVisible();
});

test('gym names, reasons and labels are text, however hostile', async ({ owner, page }) => {
  await start(owner);
  const hostile = { gym: '<img src=x onerror=alert(1)>', reason: '<script>alert(2)</script>', passkey: 'x'.repeat(200), about: '\u202e"><b>label</b>' };
  owner.db.write('gym_<i>renamed</i>', '<b>odd</b>', hostile);
  await openAudit(owner);
  const first = rows(owner).first();
  for (const value of Object.values(hostile)) await expect(first.locator('bdi', { hasText: value })).toBeVisible();
  await expect(first).toContainText('gym_<i>renamed</i>');
  await expect(first).toContainText('<b>odd</b>');
  await expect(page.locator('main img, main script, main b, main i')).toHaveCount(0);
  await page.setViewportSize({ width: 320, height: 700 });
  const wide = () => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  expect(await wide()).toBeLessThanOrEqual(0);
  await page.evaluate(() => (document.documentElement.style.fontSize = '200%'));
  expect(await wide()).toBeLessThanOrEqual(0);
});

test('the navigation never covers the end of the page', async ({ owner, page }) => {
  await start(owner, 60);
  await openAudit(owner);
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  const nav = (await page.getByRole('navigation').boundingBox())!;
  const last = (await page.getByTestId('chain').boundingBox())!;
  const phone = page.viewportSize()!.width <= 700;
  if (phone) expect(last.y + last.height).toBeLessThanOrEqual(nav.y);
  else expect(nav.x + nav.width).toBeLessThanOrEqual(last.x);
});

test('the session ends on the audit tab too: elsewhere, by the clock, by leaving', async ({ owner, page }) => {
  await page.clock.install();
  await start(owner, 60);
  await openAudit(owner);
  owner.db.closeAll();
  await page.getByTestId('older').click();
  await expect(owner.h1()).toHaveText('Your session ended');
  await expect(rows(owner)).toHaveCount(0);

  await page.getByTestId('expired-next').click();
  await signIn(owner);
  await openAudit(owner);
  await page.clock.fastForward('13:30');
  await expect(page.getByTestId('session-warning')).toBeVisible();
  const asked = owner.calls.length;
  await page.getByTestId('stay').click();
  await expect(page.getByTestId('session-warning')).toHaveCount(0);
  expect(owner.calls.slice(asked)).toEqual(['audit']);
  // Changing the tab does not start the time again.
  await page.clock.fastForward('10:00');
  await page.getByTestId('nav-security').click();
  await page.getByTestId('nav-audit').click();
  await page.clock.setSystemTime(Date.now() + 60 * 60_000);
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await expect(owner.h1()).toHaveText('Your session ended');
  await expect(rows(owner)).toHaveCount(0);

  await page.getByTestId('expired-next').click();
  await signIn(owner);
  await openAudit(owner);
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true })));
  await expect(page.getByTestId('sign-in')).toBeVisible();
  await expect(rows(owner)).toHaveCount(0);
});

test('signing out from the audit tab', async ({ owner, page }) => {
  await start(owner);
  await openAudit(owner);
  await page.getByTestId('sign-out').click();
  await expect(page.getByText('You are signed out.')).toBeVisible();
  await expect.poll(() => owner.db.sessions.at(-1)?.closed).toBe(true);
  await signIn(owner);
});
