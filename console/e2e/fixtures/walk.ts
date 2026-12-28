// Every screen once, for the accessibility checks and the screenshots.
import type { Console } from './console.ts';
import { expect } from './console.ts';
import { addThird, devices, signIn } from './flows.ts';

export const COMBOS = (['ar', 'en'] as const).flatMap((lang) => (['light', 'dark'] as const).map((theme) => ({ lang, theme })));
export type Combo = (typeof COMBOS)[number];

export async function preset(owner: Console, combo: Combo): Promise<void> {
  await owner.page.addInitScript((prefs) => localStorage.setItem('azm.console.prefs.v1', prefs), JSON.stringify(combo));
}

export async function walk(owner: Console, visit: (screen: string) => Promise<void>): Promise<void> {
  const { page } = owner;
  const d = await devices(owner);
  await owner.open();
  await visit('SignIn');
  await page.getByTestId('to-recovery').click();
  await visit('Recovery');
  await page.getByTestId('code').fill('not a code');
  await page.getByTestId('redeem').click();
  await visit('RecoveryError');
  await page.getByTestId('code').fill(owner.db.newCode());
  await page.getByTestId('redeem').click();
  await visit('SetupFirst');
  await page.getByTestId('save-passkey').click();
  await expect(page.getByTestId('apple')).toBeVisible();
  await visit('Setup');
  await owner.keys.only(d.usb);
  await page.getByTestId('save-passkey').click();
  await expect(page.getByTestId('done-sign-in')).toBeVisible();
  await visit('Done');
  await owner.keys.only(d.phone);
  await page.getByTestId('done-sign-in').click();
  await signIn(owner);
  await visit('Security');
  await page.getByTestId('nav-gyms').click();
  await expect(page.getByTestId('gyms-empty')).toBeVisible();
  await visit('GymsEmpty');
  addSampleGyms(owner);
  await page.getByTestId('nav-security').click();
  await page.getByTestId('nav-gyms').click();
  await expect(page.getByTestId('gym-row')).toHaveCount(3);
  // To the end: axe takes a row half under the phone's bottom bar for a small target.
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await visit('Gyms');
  await page.getByRole('button', { name: 'Sample Gym' }).click();
  await expect(page.getByTestId('notes')).toBeVisible();
  await visit('Gym');
  await page.getByTestId('back').click();
  await page.getByRole('button', { name: 'Sample Coach' }).click();
  await expect(page.getByTestId('notes')).toBeVisible();
  await visit('GymCoach');
  await page.getByTestId('back').click();
  await page.getByRole('button', { name: 'A place with a very long sample name, to wrap' }).click();
  await expect(page.getByTestId('resend-invite')).toBeVisible();
  await visit('GymInvite');
  await page.getByTestId('resend-invite').click();
  await visit('DialogResend');
  await page.getByTestId('dialog-confirm').click();
  await expect(page.getByTestId('invite-message')).toBeVisible();
  await visit('DialogResent');
  await page.getByTestId('dialog-cancel').click();
  await page.getByTestId('back').click();
  owner.db.terms = null;
  // The list is read again with the tab.
  await page.getByTestId('nav-security').click();
  const answered = page.waitForResponse((response) => response.url().endsWith('/gyms'));
  await page.getByTestId('nav-gyms').click();
  await (await answered).finished();
  await page.getByTestId('add-place').click();
  await expect(page.getByTestId('no-terms')).toBeVisible();
  await visit('AddNoTerms');
  await page.getByTestId('back').click();
  owner.db.terms = '2030-01-01';
  await page.getByTestId('nav-security').click();
  const published = page.waitForResponse((response) => response.url().endsWith('/gyms'));
  await page.getByTestId('nav-gyms').click();
  await (await published).finished();
  await page.getByTestId('add-place').click();
  await page.getByTestId('place-name').fill('Lean Studio');
  await page.getByTestId('place-email').fill('owner@example.com');
  await visit('Add');
  await page.getByTestId('add-confirm').click();
  await expect(page.getByTestId('added')).toBeVisible();
  await visit('Added');
  await page.getByTestId('nav-audit').click();
  await expect(page.getByTestId('audit')).toBeVisible();
  await page.getByTestId('filter-problems').click();
  await expect(page.getByTestId('audit-empty')).toBeVisible();
  await visit('AuditEmpty');
  for (let i = 0; i < 50; i++) owner.db.write('sign_in', 'ok', { passkey: 'iPhone' });
  owner.db.write('revoke_passkey', 'refused', { gym: 'Sample Gym', reason: 'A sample reason, long enough to wrap onto a second line.', passkey: 'iPhone', about: 'x'.repeat(60) });
  await page.getByTestId('filter-all').click();
  await expect(page.getByTestId('older')).toBeVisible();
  await visit('Audit');
  const entry = owner.db.log[0]!;
  const action = entry.action;
  entry.action = 'sign_out';
  // The chain is read with the newest page.
  await page.getByTestId('nav-security').click();
  await page.getByTestId('nav-audit').click();
  await expect(page.getByTestId('chain-broken')).toBeVisible();
  await visit('AuditBroken');
  entry.action = action;
  await page.getByTestId('nav-security').click();
  await expect(page.getByTestId('log')).toBeVisible();
  await page.getByTestId('add').click();
  await visit('DialogAdd');
  await page.getByTestId('dialog-cancel').click();
  await addThird(owner, d);
  await page.getByTestId('revoke').first().click();
  await visit('DialogRevoke');
  await page.getByTestId('dialog-cancel').click();
  await page.getByTestId('sign-out-all').click();
  await visit('DialogSignOutAll');
  await page.getByTestId('dialog-cancel').click();
  owner.db.alertsFailing = 2;
  owner.db.blockedAt = Date.now();
  owner.db.blockedUntil = Date.now() + 24 * 60 * 60_000;
  await page.getByTestId('sign-out').click();
  await visit('SignedOut');
  await signIn(owner);
  await visit('SecurityBanners');
  owner.db.closeAll();
  await page.reload();
  await signIn(owner);
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent('pagehide')));
  owner.db.blockedAt = null;
  await signIn(owner);
  owner.db.closeAll();
  await page.getByTestId('add').click();
  await page.getByTestId('dialog-confirm').click();
  await expect(page.getByTestId('expired-next')).toBeVisible();
  await visit('Expired');
  await page.getByTestId('expired-next').click();
  owner.enabled = false;
  await page.getByTestId('sign-in').click();
  await expect(page.locator('main .btn')).toHaveCount(1);
  await visit('Off');
}

const DAY = 24 * 60 * 60_000;

/** Made-up places, one of each sort. */
function addSampleGyms(owner: Console): void {
  const now = Date.now();
  owner.db.addGym('Sample Gym', {
    license: 'trial',
    trialUntil: now + 12 * DAY,
    cloudUntil: now + 40 * DAY,
    members: 214,
    staff: 3,
    createdAt: now - 90 * DAY,
    lastActivity: now - 60 * 60_000,
    desk: { appVersion: '1.8.2', latestVersion: '1.9.0', lastSeenAt: now - 3 * DAY, pairedAt: now - 60 * DAY },
    activity: ['members', 'plans', 'desk', 'something_new', 'exercises', 'exercises', 'exercises', 'staff', 'invites'].map((what, i) => ({ at: now - (what === 'exercises' ? 4 : i) * DAY, what })),
    note: { body: 'A sample note.\nOn two lines.', version: 1, updatedAt: now },
  });
  owner.db.addGym('Sample Coach', { kind: 'coach', owner: 'Sample Trainer', license: 'perpetual', members: 31, lastActivity: now - 20 * DAY });
  owner.db.addGym('A place with a very long sample name, to wrap', { owner: 'Sample Invitee', ownerPending: true, license: 'none', lastActivity: null, invite: { sentAt: now - 8 * DAY, expiresAt: now - DAY } });
}
