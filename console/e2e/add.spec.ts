// Adding a gym or a coach, the invite to send, and resending it.
import { expect, test, type Console } from './fixtures/console.ts';
import { API } from './fixtures/env.ts';
import { devices, redeem, saveTwo, signInToGyms, type Devices } from './fixtures/flows.ts';

const DAY = 24 * 60 * 60_000;
const DASHBOARD = 'https://azmm-dash.pages.dev';
const added = (owner: Console) => owner.db.gyms.filter((g) => !g.deleted);
const message = (owner: Console) => owner.page.getByTestId('invite-message');
const alert = (owner: Console, text: string) => owner.page.getByRole('alert').filter({ hasText: text });

/** Signed in, in English, on the list. */
async function start(owner: Console, prepare: (owner: Console) => void = () => undefined): Promise<Devices> {
  const d = await devices(owner);
  await owner.open();
  await redeem(owner);
  await saveTwo(owner, d);
  await owner.page.getByTestId('done-sign-in').click();
  await owner.english();
  prepare(owner);
  await signInToGyms(owner);
  return d;
}

async function openForm(owner: Console, name = 'Lean Studio', email = 'owner@example.com'): Promise<void> {
  await owner.page.getByTestId('add-place').click();
  await owner.page.getByTestId('place-name').fill(name);
  await owner.page.getByTestId('place-email').fill(email);
}

async function kept(owner: Console, name = 'Lean Studio', email = 'owner@example.com'): Promise<void> {
  await expect(owner.page.getByTestId('place-name')).toHaveValue(name);
  await expect(owner.page.getByTestId('place-email')).toHaveValue(email);
  await expect(owner.page.getByTestId('added')).toHaveCount(0);
}

test('add a gym: the preview, the passkey, the message in both languages, its page', async ({ owner, page }) => {
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(owner);
  await page.getByTestId('add-place').click();
  await expect(owner.h1()).toHaveText('Add a gym or a coach');
  await expect(owner.h1()).toBeFocused();
  await expect(page.getByTestId('days-14')).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByTestId('desk-hint')).toBeVisible();
  await page.getByTestId('place-name').pressSequentially('  Lean Studio ');
  await page.getByTestId('place-email').pressSequentially('Owner@Example.com');
  await expect(page.getByTestId('preview')).toContainText('Invitation to manage');
  await expect(page.getByTestId('preview')).toContainText('The trial lasts 14 days.');
  await page.getByTestId('add-confirm').click();

  await expect(page.getByTestId('added')).toBeVisible();
  await expect(owner.h1()).toContainText('Lean Studio');
  await expect(owner.h1()).toBeFocused();
  const [gym] = added(owner);
  expect(gym).toMatchObject({ name: 'Lean Studio', kind: 'gym', ownerEmail: 'owner@example.com', license: 'trial' });
  const text = await message(owner).inputValue();
  expect(text).toContain(`Sign in at ${DASHBOARD} with owner@example.com.`);
  expect(text).toContain('The trial lasts 14 days.');
  expect(text).toContain('may be deleted after 90 days');
  await page.getByTestId('copy-message').click();
  await expect(page.getByTestId('message-copied')).toHaveText('Copied.');
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(text);
  await page.getByTestId('message-ar').click();
  await expect(message(owner)).toHaveAttribute('dir', 'rtl');
  await expect(message(owner)).toHaveValue(/دعوة لإدارة/);

  await page.getByTestId('open-added').click();
  await expect(page.getByTestId('notes')).toBeVisible();
  await expect(page.getByTestId('invite-state')).toHaveText('Invite not accepted');
  await expect(page.getByTestId('invite-until')).toBeVisible();
  await page.getByTestId('nav-audit').click();
  await expect(page.getByTestId('audit')).toContainText('Gym or coach added');
  expect(JSON.stringify(owner.db.log)).not.toContain('@');
});

test('add a coach for 30 days, in Arabic', async ({ owner, page }) => {
  await start(owner);
  await page.getByTestId('lang').click();
  await openForm(owner, 'مدرب تجريبي', 'coach@example.com');
  await page.getByTestId('kind-coach').click();
  await page.getByTestId('days-30').click();
  await expect(page.getByTestId('desk-hint')).toHaveCount(0);
  await page.getByTestId('add-confirm').click();
  await expect(message(owner)).toHaveAttribute('dir', 'rtl');
  await expect(message(owner)).toHaveValue(/التجربة مدتها 30 يوم\./);
  expect(added(owner)[0]).toMatchObject({ name: 'مدرب تجريبي', kind: 'coach' });
});

test('unpublished terms: the button is there, the form says why and sends nothing', async ({ owner, page }) => {
  await start(owner, (o) => { o.db.terms = null; });
  await expect(page.getByTestId('gyms-empty')).toBeVisible();
  await openForm(owner);
  await expect(page.getByTestId('no-terms')).toContainText("The new terms aren't published yet");
  await expect(page.getByTestId('no-terms')).toContainText('No gym or coach can be added until they are.');
  await expect(page.getByTestId('add-confirm')).toBeDisabled();
  await page.getByTestId('place-email').press('Enter');
  expect(owner.calls).not.toContain('confirm_options');
});

test('terms that go away while the form is open', async ({ owner, page }) => {
  await start(owner);
  await openForm(owner);
  owner.db.terms = null;
  await page.getByTestId('add-confirm').click();
  await expect(page.getByTestId('no-terms')).toBeVisible();
  await expect(alert(owner, 'Nothing was added.')).toBeVisible();
  await kept(owner);
});

test('each refusal says why and keeps what was typed', async ({ owner, page }) => {
  await start(owner, (o) => {
    o.db.addGym('Lean Studio', { ownerEmail: 'owner@example.com', ownerPending: true });
    o.db.coaches.add('coach@example.com');
  });
  await openForm(owner);
  await page.getByTestId('add-confirm').click();
  await expect(alert(owner, 'This place is already there.')).toBeVisible();
  await kept(owner);

  await page.getByTestId('kind-coach').click();
  await page.getByTestId('place-email').fill('coach@example.com');
  await page.getByTestId('add-confirm').click();
  await expect(alert(owner, 'This email already has a coaching space.')).toBeVisible();
  await kept(owner, 'Lean Studio', 'coach@example.com');

  await page.getByTestId('kind-gym').click();
  await page.getByTestId('place-email').fill('new@example.com');
  for (const [status, text] of [
    ['invalid_place', 'Check the name and the email.'],
    ['throttled', 'Too many tries.'],
    ['error', 'Something went wrong.'],
  ] as const) {
    owner.override = (route, name) =>
      name === 'add_place'
        ? route.fulfill({ status: 409, headers: { 'access-control-allow-origin': 'https://azm-owner.pages.dev' }, body: JSON.stringify({ ok: false, error: status }) })
        : null;
    await page.getByTestId('add-confirm').click();
    await expect(alert(owner, text)).toBeVisible();
    await kept(owner, 'Lean Studio', 'new@example.com');
  }
  owner.override = null;
  expect(added(owner)).toHaveLength(1);
});

test('a bad name or email is caught before any request', async ({ owner, page }) => {
  await start(owner);
  await openForm(owner, '   ', 'not an email');
  await page.getByTestId('add-confirm').click();
  await expect(alert(owner, 'Write a name of 1 to 60 characters.')).toBeVisible();
  await expect(alert(owner, 'Write one email address.')).toBeVisible();
  await page.getByTestId('place-name').fill('x'.repeat(61));
  await page.getByTestId('add-confirm').click();
  await expect(alert(owner, 'Write a name of 1 to 60 characters.')).toBeVisible();
  expect(owner.calls).not.toContain('confirm_options');
});

test('a cancelled passkey adds nothing and keeps the form', async ({ owner, page }) => {
  const d = await start(owner);
  await openForm(owner);
  await owner.keys.refuse(d.phone, true);
  await page.getByTestId('add-confirm').click();
  await expect(alert(owner, 'Cancelled or timed out.')).toBeVisible();
  await kept(owner);
  expect(owner.calls).not.toContain('add_place');
  await owner.keys.refuse(d.phone, false);
  await page.getByTestId('add-confirm').click();
  await expect(page.getByTestId('added')).toBeVisible();
});

test('a double tap adds once', async ({ owner, page }) => {
  await start(owner);
  await openForm(owner);
  await page.getByTestId('add-confirm').dblclick();
  await expect(page.getByTestId('added')).toBeVisible();
  expect(owner.calls.filter((c) => c === 'add_place')).toHaveLength(1);
  expect(added(owner)).toHaveLength(1);
});

test('a hostile name is only text', async ({ owner, page }) => {
  await start(owner);
  const name = `<img src=x onerror=alert(1)>'; drop--\u202e`;
  await openForm(owner, name);
  await expect(page.getByTestId('preview')).toContainText('<img src=x onerror=alert(1)>');
  await page.getByTestId('add-confirm').click();
  await expect(message(owner)).toHaveValue(/<img src=x onerror=alert\(1\)>/);
  await page.getByTestId('open-added').click();
  await expect(owner.h1()).toContainText('<img src=x');
  await expect(page.locator('main img')).toHaveCount(0);
});

test('a session that ended sends the owner to sign in, and adds nothing', async ({ owner, page }) => {
  await start(owner);
  await openForm(owner);
  owner.db.closeAll();
  await page.getByTestId('add-confirm').click();
  await expect(page.getByTestId('expired-next')).toBeVisible();
  expect(added(owner)).toHaveLength(0);
});

test('leaving with typed text asks first', async ({ owner, page }) => {
  await start(owner);
  await openForm(owner);
  await page.getByTestId('nav-audit').click();
  await expect(page.getByRole('dialog')).toContainText('What you typed is not saved and will be lost.');
  await page.getByTestId('leave-stay').click();
  await kept(owner);
  await page.getByTestId('back').click();
  await page.getByTestId('leave-go').click();
  await expect(owner.h1()).toHaveText('Gyms and coaches');
});

function expiredPlace(owner: Console): void {
  const now = Date.now();
  owner.db.addGym('Typo Gym', {
    owner: 'Typo Gym', ownerPending: true, ownerEmail: 'wrong@example.com', license: 'trial',
    createdAt: now - 8 * DAY, trialUntil: now + 6 * DAY, invite: { sentAt: now - 8 * DAY, expiresAt: now - DAY },
  });
}

async function openPlace(owner: Console): Promise<void> {
  const answered = owner.page.waitForResponse(`${API}gym`);
  await owner.page.getByRole('button', { name: 'Typo Gym' }).click();
  await (await answered).finished();
}

test('resend an expired invite to the same address', async ({ owner, page }) => {
  await start(owner, expiredPlace);
  await openPlace(owner);
  await expect(page.getByTestId('invite-state')).toHaveText('Invite expired');
  await page.getByTestId('resend-invite').click();
  await expect(page.getByTestId('resend-email')).toHaveValue('wrong@example.com');
  await page.getByTestId('dialog-confirm').click();
  await expect(message(owner)).toHaveValue(/with wrong@example\.com\./);
  await expect(message(owner)).toHaveValue(/The trial lasts 14 days\./);
  await page.getByTestId('dialog-cancel').click();
  await expect(page.getByTestId('invite-state')).toHaveText('Invite not accepted');
});

test('correct the email: refusals keep it, then the new one is sent', async ({ owner, page }) => {
  const d = await start(owner, expiredPlace);
  await openPlace(owner);
  await page.getByTestId('resend-invite').click();
  const field = page.getByTestId('resend-email');
  await field.fill('nobody');
  await page.getByTestId('dialog-confirm').click();
  await expect(alert(owner, 'Write one email address.')).toBeVisible();
  await field.fill('right@example.com');
  await owner.keys.refuse(d.phone, true);
  await page.getByTestId('dialog-confirm').click();
  await expect(alert(owner, 'Cancelled or timed out.')).toBeVisible();
  await expect(field).toHaveValue('right@example.com');
  await owner.keys.refuse(d.phone, false);
  await page.getByTestId('dialog-confirm').click();
  await expect(message(owner)).toHaveValue(/with right@example\.com\./);
  await page.getByTestId('dialog-cancel').click();
  await expect(page.getByTestId('owner-email')).toHaveText('right@example.com');
  expect(JSON.stringify(owner.db.log)).not.toContain('@');
});

test('an invite that is gone says so', async ({ owner, page }) => {
  await start(owner, expiredPlace);
  await openPlace(owner);
  await page.getByTestId('resend-invite').click();
  added(owner)[0]!.invite = null;
  await page.getByTestId('dialog-confirm').click();
  await expect(alert(owner, 'There is no invite waiting any more.')).toBeVisible();
});
