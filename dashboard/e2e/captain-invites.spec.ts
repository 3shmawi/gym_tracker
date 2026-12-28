import AxeBuilder from '@axe-core/playwright';
import { GYM_A, expect, test, type FakeMyInvite } from './fixtures/supabase';
import { msg, type Lang, type Theme } from './fixtures/helpers';
import { ADD_CAPTAIN_PATH, open, rowOf } from './fixtures/members';

// Captain email invites (migration 0030): the owner adds a captain by email,
// the captain signs in and answers on the invites page.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const DAY = 86_400_000;
const INVITE_ID = 'bbbbbbbb-0000-4000-8000-000000000001';
const myInvite = (over: Partial<FakeMyInvite> = {}): FakeMyInvite => ({
  membership_id: INVITE_ID,
  gym: { id: GYM_A.id, name: GYM_A.name },
  inviter_name: 'Sara Owner',
  expires_at: new Date(Date.now() + 5 * DAY).toISOString(),
  ...over,
});

test.describe('owner: add a captain by email', () => {
  test('fill the form, copy the message, go back and see the pending invite', async ({ page }) => {
    await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
    const mock = await open(page);
    await page.getByRole('link', { name: en('members.addCaptain') }).click();
    await expect(page.getByRole('heading', { level: 1, name: en('add.titleCaptain') })).toBeVisible();

    await page.getByTestId('captain-name').pressSequentially('Mariam Captain', { delay: 15 });
    await page.getByTestId('captain-email').pressSequentially('Mariam@Example.com', { delay: 15 });
    await page.getByRole('button', { name: en('staff.presetPlans') }).click();
    await page.getByTestId('captain-save').click();

    await expect(page.getByRole('heading', { name: en('addCaptain.readyTitle') })).toBeVisible();
    const message = page.getByTestId('invite-message');
    await expect(message).toHaveValue(`You were added as a captain of ${GYM_A.name}. Open ${new URL(page.url()).origin} and sign in with mariam@example.com.`);
    expect(mock.rpcs.filter((r) => r.name === 'invite_captain')).toEqual([
      {
        name: 'invite_captain',
        body: { p_gym: GYM_A.id, p_name: 'Mariam Captain', p_email: 'mariam@example.com', p_permissions: ['templates_exercises', 'members_view', 'members_plans'], p_all_trainees: true, p_trainees: [] },
      },
    ]);
    // No code, no direct insert: captains are invited by email only.
    expect(mock.inserts).toHaveLength(0);
    expect(mock.codes).toHaveLength(0);

    await page.getByTestId('invite-copy').click();
    await expect(page.getByText(en('addCaptain.copied'))).toBeVisible();
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(await message.inputValue());

    await page.getByRole('button', { name: en('addCaptain.toMembers') }).click();
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await expect(rowOf(page, 'Mariam Captain')).toContainText(/Invite sent · expires \d{1,2} \w+ \d{4}/);
  });

  test('an invite for an email that already has one says so and keeps the form', async ({ page }) => {
    await open(page, { path: ADD_CAPTAIN_PATH });
    for (const attempt of [1, 2]) {
      await page.getByTestId('captain-name').fill(`Mariam ${attempt}`);
      await page.getByTestId('captain-email').fill('mariam@example.com');
      await page.getByTestId('captain-save').click();
      if (attempt === 1) await page.getByRole('button', { name: en('addCaptain.another') }).click();
    }
    await expect(page.getByRole('alert').filter({ hasText: en('fail.alreadyInvited') })).toBeVisible();
    await expect(page.getByTestId('captain-name')).toHaveValue('Mariam 2');
  });

  test('a bad email is caught before the server', async ({ page }) => {
    const mock = await open(page, { path: ADD_CAPTAIN_PATH });
    await page.getByTestId('captain-name').fill('Mariam');
    await page.getByTestId('captain-email').fill('not an email');
    await page.getByTestId('captain-save').click();
    await expect(page.getByText(en('addCaptain.emailInvalid'))).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'invite_captain')).toHaveLength(0);
  });

  test('the member page of a pending captain: resend, then revoke', async ({ page }) => {
    const mock = await open(page, { path: ADD_CAPTAIN_PATH });
    await page.getByTestId('captain-name').fill('Mariam Captain');
    await page.getByTestId('captain-email').fill('mariam@example.com');
    await page.getByTestId('captain-save').click();
    await page.getByRole('button', { name: en('addCaptain.toMembers') }).click();
    await rowOf(page, 'Mariam Captain').getByRole('link', { name: /Mariam Captain/ }).first().click();

    const panel = page.getByTestId('captain-invite');
    await expect(panel).toContainText('mariam@example.com');
    await panel.getByRole('button', { name: en('captainInvite.resend') }).click();
    await expect(panel.getByText(/Invite renewed/)).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'resend_captain_invite')).toHaveLength(1);

    await panel.getByRole('button', { name: en('captainInvite.revoke') }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('captainInvite.revoke') }).click();
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    expect(mock.captainInvites).toHaveLength(0);
    expect(mock.members.find((m) => m.display_name === 'Mariam Captain')?.status).toBe('ended');
  });
});

test.describe('invitee: sign in, then accept or decline', () => {
  test('accept: the invite page, then the gym', async ({ page }) => {
    const mock = await open(page, { gyms: [], path: '/', myInvites: [myInvite()] });
    await expect(page.getByTestId('captain-invites')).toBeVisible();
    await expect(page.getByRole('heading', { level: 2, name: en('invites.card', { gym: GYM_A.name }) })).toBeVisible();
    await expect(page.getByText(en('invites.by', { name: 'Sara Owner' }))).toBeVisible();
    // No gym yet: no "Not now".
    await expect(page.getByRole('button', { name: en('invites.notNow') })).toHaveCount(0);

    await page.getByTestId('invite-accept').click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/members$`));
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'answer_captain_invite')).toEqual([{ name: 'answer_captain_invite', body: { p_membership: INVITE_ID, p_accept: true } }]);
    expect(mock.myInvites).toHaveLength(0);
  });

  test('decline asks first, then the person is left with "No gym"', async ({ page }) => {
    const mock = await open(page, { gyms: [], path: '/', myInvites: [myInvite()] });
    await page.getByTestId('invite-decline').click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText(en('invites.declineTitle', { gym: GYM_A.name }));
    await dialog.getByRole('button', { name: en('member.cancel') }).click();
    expect(mock.rpcs.filter((r) => r.name === 'answer_captain_invite')).toHaveLength(0);

    await page.getByTestId('invite-decline').click();
    await page.getByRole('dialog').getByRole('button', { name: en('invites.decline') }).click();
    await expect(page.getByRole('heading', { name: en('noGym.title') })).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'answer_captain_invite')).toEqual([{ name: 'answer_captain_invite', body: { p_membership: INVITE_ID, p_accept: false } }]);
  });

  test('an expired invite shows the message on its card', async ({ page }) => {
    await open(page, { gyms: [], path: '/', myInvites: [myInvite()], answerInvite: 'invite_expired' });
    await page.getByTestId('invite-accept').click();
    await expect(page.getByRole('alert').filter({ hasText: en('fail.inviteExpired') })).toBeVisible();
    await expect(page.getByTestId('invite-accept')).toBeEnabled();
  });

  test('a person with a gym can say "Not now" and go on', async ({ page }) => {
    await open(page, { path: '/', myInvites: [myInvite({ gym: { id: '44444444-4444-4444-8444-444444444444', name: 'Iron House' } })] });
    await expect(page.getByRole('heading', { level: 2, name: en('invites.card', { gym: 'Iron House' }) })).toBeVisible();
    await page.getByRole('button', { name: en('invites.notNow') }).click();
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await expect(page.getByTestId('captain-invites')).toHaveCount(0);
  });

  test('no invites: the normal flow, and "No gym" mentions invites', async ({ page }) => {
    await open(page, { gyms: [], path: '/' });
    await expect(page.getByRole('heading', { name: en('noGym.title') })).toBeVisible();
    await expect(page.getByText(/no captain invite/)).toBeVisible();
    await expect(page.getByTestId('captain-invites')).toHaveCount(0);
  });

  test('before migration 0030 the dashboard still works (no invite function)', async ({ page }) => {
    await open(page, { noCaptainInvites: true });
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await expect(page.getByTestId('captain-invites')).toHaveCount(0);
  });
});

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: add a captain, form and invite ready (${lang} ${theme})`, async ({ page }) => {
    await open(page, { path: ADD_CAPTAIN_PATH, lang, theme });
    await expect(page.getByTestId('add-captain-form')).toBeVisible();
    const form = await new AxeBuilder({ page }).withTags(TAGS).analyze();
    expect(form.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);

    await page.getByTestId('captain-name').fill(lang === 'ar' ? 'مريم' : 'Mariam');
    await page.getByTestId('captain-email').fill('mariam@example.com');
    await page.getByTestId('captain-save').click();
    await expect(page.getByTestId('invite-message')).toBeVisible();
    const ready = await new AxeBuilder({ page }).withTags(TAGS).analyze();
    expect(ready.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
  });

  test(`axe: captain invites page (${lang} ${theme})`, async ({ page }) => {
    await open(page, { gyms: [], path: '/', lang, theme, myInvites: [myInvite(), myInvite({ membership_id: 'bbbbbbbb-0000-4000-8000-000000000002', gym: { id: '44444444-4444-4444-8444-444444444444', name: 'جيم النخبة' }, inviter_name: null })] });
    await expect(page.getByTestId('captain-invites')).toBeVisible();
    const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
    expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    await page.getByTestId('invite-decline').first().click();
    await expect(page.getByRole('dialog')).toBeVisible();
    const dialog = await new AxeBuilder({ page }).withTags(TAGS).analyze();
    expect(dialog.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
  });
}

test.describe('owner invites: a gym or a coach, with the terms', () => {
  const GYM_ID = '55555555-5555-4555-8555-555555555555';
  const ownerInvite = (over: Partial<FakeMyInvite> = {}) => myInvite({ gym: { id: GYM_ID, name: 'Lean Studio' }, inviter_name: null, kind: 'owner', terms: '2030-01-01', ...over });

  test('both boxes, then the gym opens', async ({ page }) => {
    const mock = await open(page, { gyms: [], path: '/', myInvites: [ownerInvite()] });
    await expect(page.getByRole('heading', { level: 2, name: en('invites.cardOwner', { gym: 'Lean Studio' }) })).toBeVisible();
    await expect(page.getByRole('link', { name: en('invites.termsLink'), exact: true }).first()).toHaveAttribute('href', 'https://azmm.pages.dev/gym-terms.html');
    await expect(page.getByTestId('invite-accept')).toBeDisabled();
    await page.getByTestId('invite-terms').check();
    await expect(page.getByTestId('invite-accept')).toBeDisabled();
    await page.getByTestId('invite-deletion').check();
    await page.getByTestId('invite-accept').click();
    await expect(page.getByTestId('captain-invites')).toHaveCount(0);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_ID}/`));
    expect(mock.rpcs.filter((r) => r.name.startsWith('answer_'))).toEqual([{ name: 'answer_owner_invite', body: { p_membership: INVITE_ID, p_terms: '2030-01-01' } }]);
  });

  test('new terms while reading: the page reads them again and asks again', async ({ page }) => {
    const mock = await open(page, { gyms: [], path: '/', myInvites: [ownerInvite()] });
    await page.getByTestId('invite-terms').check();
    await page.getByTestId('invite-deletion').check();
    for (const invite of mock.myInvites) invite.terms = '2030-02-01';
    await page.getByTestId('invite-accept').click();
    await expect(page.getByRole('alert').filter({ hasText: en('fail.termsChanged') })).toBeVisible();
    await expect(page.getByTestId('invite-terms')).not.toBeChecked();
    await page.getByTestId('invite-terms').check();
    await page.getByTestId('invite-deletion').check();
    await page.getByTestId('invite-accept').click();
    await expect(page.getByTestId('captain-invites')).toHaveCount(0);
  });

  test('a coach ticks for their coaching space; Arabic, dark, no accessibility problems', async ({ page }) => {
    await open(page, { gyms: [], path: '/', lang: 'ar', theme: 'dark', myInvites: [ownerInvite({ kind: 'coach' })] });
    await expect(page.getByText(msg('ar', 'invites.termsCoach'))).toBeVisible();
    expect((await new AxeBuilder({ page }).analyze()).violations).toEqual([]);
  });

  test('a server without terms keeps accepting a coaching invite as before', async ({ page }) => {
    const mock = await open(page, { gyms: [], path: '/', myInvites: [myInvite({ kind: 'coach', gym: { id: GYM_ID, name: 'Coach Space' } })] });
    await expect(page.getByTestId('invite-terms')).toHaveCount(0);
    await page.getByTestId('invite-accept').click();
    await expect.poll(() => mock.rpcs.filter((r) => r.name === 'answer_captain_invite').length).toBe(1);
  });
});
