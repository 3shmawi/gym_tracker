import { expect, test } from './fixtures/console.ts';
import { API } from './fixtures/env.ts';
import { addThird, devices, redeem, saveTwo, setUp, signIn } from './fixtures/flows.ts';

test('first setup, sign-in, add, revoke, sign out everywhere', async ({ owner, page }) => {
  let token = '';
  page.on('response', async (response) => {
    if (response.url() === `${API}sign_in`) token = ((await response.json()) as { token: string }).token;
  });
  const d = await devices(owner);
  await owner.open();
  await expect(page.locator('html')).toHaveAttribute('lang', 'ar');
  await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
  await owner.english();
  await redeem(owner);
  await expect(owner.h1()).toHaveText('Save the first passkey');
  await expect(owner.h1()).toBeFocused();
  await expect(page.getByTestId('old-passkeys')).toHaveCount(0);
  await saveTwo(owner, d);
  await expect(owner.h1()).toHaveText('Two passkeys saved. Sign in with one of them');
  await expect(page.getByTestId('delete-old')).toHaveCount(0);
  await page.getByTestId('done-sign-in').click();
  await signIn(owner);
  await expect(owner.h1()).toHaveText('Security');
  await expect(page.getByTestId('revoke')).toHaveCount(2);
  // Two must remain, and the reason is on the screen.
  for (const button of await page.getByTestId('revoke').all()) await expect(button).toBeDisabled();
  await expect(page.getByText('At least two must always remain.')).toBeVisible();

  // The token is in the page's memory and nowhere else.
  expect(token).toHaveLength(43);
  const stored = await page.evaluate(async () => JSON.stringify([{ ...localStorage }, { ...sessionStorage }, document.cookie, await indexedDB.databases(), await caches.keys()]));
  expect(stored).not.toContain(token);
  expect(stored).toBe(JSON.stringify([{ 'azm.console.prefs.v1': '{"lang":"en","theme":null}' }, {}, '', [], []]));
  expect(page.url()).toBe('https://azm-owner.pages.dev/');
  expect(await page.title()).not.toContain(token);
  expect(await page.content()).not.toContain(token);

  await addThird(owner, d, 'Drawer key');
  await expect(page.getByRole('status').filter({ hasText: 'The passkey was added.' })).toBeVisible();
  await page.getByRole('button', { name: 'Revoke Drawer key' }).click();
  await expect(page.locator('dialog h2')).toContainText('Drawer key');
  await expect(page.locator('dialog')).not.toContainText('signs you out');
  await page.getByTestId('dialog-confirm').click();
  await expect(page.getByTestId('revoke')).toHaveCount(2);
  await expect(page.locator('dialog')).toHaveCount(0);

  await page.getByTestId('sign-out-all').click();
  await expect(page.locator('dialog')).toContainText('Every session closes, this one too.');
  await page.getByTestId('dialog-confirm').click();
  await expect(page.getByText('You are signed out.')).toBeVisible();
  expect(owner.db.sessions.every((s) => s.closed)).toBe(true);
});

test('revoking the passkey of this session signs out', async ({ owner, page }) => {
  const d = await setUp(owner);
  await owner.english();
  await addThird(owner, d);
  await page.getByRole('button', { name: 'Revoke iPhone' }).click();
  await expect(page.locator('dialog')).toContainText('revoking it signs you out');
  await page.getByTestId('dialog-confirm').click();
  await expect(page.getByText('You are signed out.')).toBeVisible();
});

test('a reload, leaving the page and signing out all sign out', async ({ owner, page }) => {
  await setUp(owner);
  await page.reload();
  await expect(page.getByTestId('sign-in')).toBeVisible();
  await signIn(owner);
  // What a restore from the back-forward cache does.
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pagehide', { persisted: true })));
  await expect(page.getByTestId('sign-in')).toBeVisible();
  await expect(page.getByTestId('log')).toHaveCount(0);
  await signIn(owner);
  await page.getByTestId('sign-out').click();
  await expect(page.getByTestId('sign-in')).toBeVisible();
  await expect.poll(() => owner.db.sessions.at(-1)?.closed).toBe(true);
});

test('recovery: the notices, then changes are blocked', async ({ owner, page }) => {
  const d = await setUp(owner);
  await page.getByTestId('sign-out').click();
  await owner.english();
  await page.getByTestId('to-recovery').click();
  await expect(page.getByText('Changes are blocked until 24 hours after')).toBeVisible();
  await page.getByRole('button', { name: 'Back to sign in' }).click();
  // New devices: the old passkeys are on the old ones.
  await owner.keys.remove(d.phone);
  await owner.keys.remove(d.usb);
  const next = { phone: await owner.keys.add('internal'), usb: await owner.keys.add('usb') };
  await redeem(owner);
  await expect(page.getByTestId('old-passkeys')).toContainText('Your old passkeys still work');
  await saveTwo(owner, next);
  await expect(page.getByTestId('delete-old')).toContainText('Delete the old Azm passkeys');
  await page.getByTestId('done-sign-in').click();
  await signIn(owner);
  await expect(page.getByTestId('blocked')).toContainText('Until');
  await expect(page.getByTestId('add')).toBeDisabled();
  await expect(page.getByTestId('sign-out-all')).toBeDisabled();
  for (const button of await page.getByTestId('revoke').all()) await expect(button).toBeDisabled();

  // An unfinished recovery has no end time.
  owner.db.blockedUntil = null;
  await page.getByTestId('sign-out').click();
  await signIn(owner);
  await expect(page.getByTestId('blocked')).toContainText('Until a recovery is finished.');
});

test('a setup left half way can be cancelled', async ({ owner, page }) => {
  await devices(owner);
  await owner.open();
  await redeem(owner);
  await page.getByTestId('save-passkey').click();
  await expect(page.getByTestId('apple')).toBeVisible();
  await page.getByTestId('cancel-setup').click();
  await expect(page.getByTestId('sign-in')).toBeVisible();
  await expect.poll(() => owner.db.sessions.every((s) => s.closed)).toBe(true);
});

test('codes: not a code, wrong, used', async ({ owner, page }) => {
  await devices(owner);
  await owner.open();
  await owner.english();
  await redeem(owner, "' OR 1=1 --");
  await expect(page.getByRole('alert')).toContainText('This is not a code');
  expect(owner.calls).toEqual([]);
  await page.getByTestId('code').fill('0'.repeat(32));
  await page.getByTestId('redeem').click();
  await expect(page.getByRole('alert')).toContainText('wrong, used or expired');
  const code = owner.db.newCode();
  await page.getByTestId('code').fill(code.toUpperCase());
  await page.getByTestId('redeem').click();
  await expect(page.getByTestId('save-passkey')).toBeVisible();
  // The code left the page with its field.
  expect(await page.content()).not.toContain(code.toUpperCase());
  await page.getByTestId('cancel-setup').click();
  await redeem(owner, code);
  await expect(page.getByRole('alert')).toContainText('wrong, used or expired');
});

test('setup: the same device twice, a bad name, time running out', async ({ owner, page }) => {
  const d = await devices(owner);
  await owner.open();
  await owner.english();
  await redeem(owner);
  await page.getByTestId('label').fill('a\u202Eb');
  await page.getByTestId('save-passkey').click();
  await expect(page.getByRole('alert')).toContainText('1 to 60 characters');
  await page.getByTestId('label').fill('iPhone');
  await page.getByTestId('save-passkey').click();
  await expect(page.getByTestId('apple')).toBeVisible();
  // The same authenticator holds the first one.
  await page.getByTestId('save-passkey').click();
  await expect(page.getByRole('alert')).toContainText('already holds one of the passkeys');
  await owner.keys.only(d.usb);
  owner.db.closeAll();
  await page.getByTestId('save-passkey').click();
  await expect(owner.h1()).toHaveText('Setup time ran out');
  await expect(page.getByText('Make a new code')).toBeVisible();
  await page.getByTestId('expired-next').click();
  await expect(page.getByTestId('code')).toBeVisible();
});

test('sign-in: cancelled, unknown passkey, throttled, offline, server error, switched off', async ({ owner, page, context }) => {
  const d = await setUp(owner);
  await page.getByTestId('sign-out').click();
  await owner.english();
  const alert = page.getByRole('alert');

  await owner.keys.refuse(d.phone, true);
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText('Cancelled or timed out');
  await owner.keys.refuse(d.phone, false);

  for (const key of owner.db.keys) key.revoked = true;
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText("This passkey didn't work");
  for (const key of owner.db.keys) key.revoked = false;

  owner.db.throttled = true;
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText('Try again in an hour');
  owner.db.throttled = false;

  await context.setOffline(true);
  await expect(page.getByTestId('offline')).toBeVisible();
  const asked = owner.calls.length;
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText("You're offline");
  expect(owner.calls.length).toBe(asked);
  await context.setOffline(false);
  await expect(page.getByTestId('offline')).toHaveCount(0);

  owner.db.broken = true;
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText('Something went wrong');
  owner.db.broken = false;

  owner.override = (route) => route.abort('timedout');
  await page.getByTestId('sign-in').click();
  await expect(alert).toContainText("The server didn't answer");
  owner.override = null;

  owner.enabled = false;
  await page.getByTestId('sign-in').click();
  await expect(owner.h1()).toHaveText('The console is switched off');
});

test('security: loading, a server error with retry, alerts failing', async ({ owner, page }) => {
  await setUp(owner);
  await page.getByTestId('sign-out').click();
  await owner.english();
  let release = () => {};
  const held = new Promise<void>((done) => (release = done));
  owner.override = (route, name) =>
    name === 'security' ? held.then(() => route.fulfill({ status: 500, headers: { 'access-control-allow-origin': 'https://azm-owner.pages.dev' }, body: '{"ok":false,"error":"error"}' })) : null;
  await page.getByTestId('sign-in').click();
  await expect(page.getByTestId('gyms-empty')).toBeVisible();
  await page.getByTestId('nav-security').click();
  await expect(page.getByTestId('loading')).toBeVisible();
  release();
  await expect(page.getByRole('alert')).toContainText('Something went wrong');
  owner.override = null;
  owner.db.alertsFailing = 3;
  owner.db.log.push({ id: 999, at: new Date().toISOString(), action: 'gym_<b>added</b>', result: 'odd' });
  await page.getByTestId('retry').click();
  await expect(page.getByTestId('alerts-failing')).toContainText('Waiting: 3.');
  await expect(page.getByTestId('log')).toContainText('Other action');
  await expect(page.getByTestId('log')).toContainText('gym_<b>added</b>');
  await expect(page.getByTestId('log')).toContainText('Other result');
});

test('the server refuses: blocked, last two, a session closed elsewhere', async ({ owner, page }) => {
  const d = await setUp(owner);
  await owner.english();
  await addThird(owner, d);
  const alert = page.locator('dialog').getByRole('alert');

  // Another passkey is revoked elsewhere while the dialog is open.
  // The second passkey, saved in Arabic before the language changed.
  await page.getByTestId('revoke').nth(1).click();
  owner.db.active()[2]!.revoked = true;
  await page.getByTestId('dialog-confirm').click();
  await expect(alert).toContainText('At least two passkeys must remain');
  await page.getByTestId('dialog-cancel').click();
  await expect(page.getByTestId('revoke')).toHaveCount(2);

  // A recovery starts elsewhere.
  owner.db.blockedAt = Date.now();
  await page.getByTestId('add').click();
  await page.getByTestId('dialog-confirm').click();
  await expect(alert).toContainText('Changes are blocked');
  await page.keyboard.press('Escape');
  await expect(page.locator('dialog')).toHaveCount(0);
  await expect(page.getByTestId('blocked')).toBeVisible();
  owner.db.blockedAt = null;
  await page.getByTestId('sign-out').click();
  await signIn(owner);

  // A cancelled prompt changes nothing.
  await owner.keys.refuse(d.phone, true);
  await page.getByTestId('add').click();
  await page.getByTestId('dialog-confirm').click();
  await expect(alert).toContainText('Cancelled or timed out');
  await owner.keys.refuse(d.phone, false);

  owner.db.closeAll();
  await page.getByTestId('dialog-confirm').click();
  await expect(owner.h1()).toHaveText('Your session ended');
  await expect(page.locator('dialog')).toHaveCount(0);
  await expect(page.getByTestId('log')).toHaveCount(0);
});

test('a dialog traps and returns the focus', async ({ owner, page }) => {
  await setUp(owner);
  await page.getByTestId('add').focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('dialog')).toBeVisible();
  expect(await page.evaluate(() => document.querySelector('dialog')!.contains(document.activeElement))).toBe(true);
  await page.keyboard.press('Escape');
  await expect(page.locator('dialog')).toHaveCount(0);
  await expect(page.getByTestId('add')).toBeFocused();
});

test('a setup waits 30 minutes for the second key, then offers both ways on', async ({ owner, page }) => {
  await page.clock.install();
  await devices(owner);
  await owner.open();
  await redeem(owner);
  await page.getByTestId('save-passkey').click();
  await expect(page.getByTestId('apple')).toBeVisible();
  await page.clock.fastForward('20:00');
  await page.getByTestId('save-passkey').click();
  // The same phone is refused by the browser, so the server was asked: the session still stands.
  await expect(page.locator('.error')).not.toBeEmpty();
  await page.clock.fastForward('10:01');
  await page.getByTestId('save-passkey').click();
  await page.getByTestId('expired-sign-in').click();
  await expect(page.getByTestId('sign-in')).toBeVisible();
});

test('the page forgets on its own clock', async ({ owner, page }) => {
  await page.clock.install();
  await setUp(owner);
  await owner.english();
  await expect(page.getByTestId('session-warning')).toHaveCount(0);
  await page.clock.fastForward('13:30');
  await expect(page.getByTestId('session-warning')).toBeVisible();
  const asked = owner.calls.length;
  await page.getByTestId('stay').click();
  await expect(page.getByTestId('session-warning')).toHaveCount(0);
  expect(owner.calls.slice(asked)).toEqual(['security']);
  // A sleeping tab: the time passes and no timer runs.
  await page.clock.setSystemTime(Date.now() + 60 * 60_000);
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await expect(owner.h1()).toHaveText('Your session ended');
  await expect(page.getByTestId('log')).toHaveCount(0);
  expect(await page.content()).not.toContain('USB key');
});

test('at another address it asks nothing', async ({ owner, page }) => {
  for (const site of ['https://preview.azm-owner.pages.dev', 'https://copy.example.com']) {
    owner.sites.add(site);
    await page.goto(`${site}/`);
    await owner.english();
    await expect(owner.h1()).toHaveText('Open the console at its own address');
    await expect(page.locator('main bdi')).toHaveText('https://azm-owner.pages.dev');
    await expect(page.locator('a')).toHaveCount(0);
    await expect(page.getByTestId('sign-in')).toHaveCount(0);
    // The language button changed back for the next address.
    await owner.english();
  }
  expect(owner.calls).toEqual([]);
});

test('a browser without passkeys says so', async ({ owner, page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(window, 'PublicKeyCredential', { value: undefined });
  });
  await owner.open();
  await owner.english();
  await expect(owner.h1()).toHaveText('This browser has no passkeys');
  expect(owner.calls).toEqual([]);
});

test('passkey names are text, however hostile or long', async ({ owner, page }) => {
  const d = await setUp(owner);
  const names = ['<img src=x onerror=alert(1)>', 'x'.repeat(60), 'مفتاح الدرج ABC-123 "test"'];
  await addThird(owner, d, names[0]);
  owner.db.active()[0]!.label = names[1]!;
  owner.db.active()[1]!.label = names[2]!;
  await page.getByTestId('sign-out').click();
  await signIn(owner);
  for (const name of names) await expect(page.locator('.item bdi', { hasText: name }).first()).toBeVisible();
  await expect(page.locator('main img')).toHaveCount(0);
  await page.setViewportSize({ width: 320, height: 700 });
  const wide = () => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  expect(await wide()).toBeLessThanOrEqual(0);
  await page.evaluate(() => (document.documentElement.style.fontSize = '200%'));
  expect(await wide()).toBeLessThanOrEqual(0);
  await page.getByTestId('revoke').first().click();
  expect(await page.evaluate(() => document.querySelector('dialog')!.scrollWidth - document.querySelector('dialog')!.clientWidth)).toBeLessThanOrEqual(0);
});
