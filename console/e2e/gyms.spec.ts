// The list of gyms and coaches, a gym's page and the private note.
import { expect, test, type Console } from './fixtures/console.ts';
import { API } from './fixtures/env.ts';
import { setUp, signIn, signInToGyms } from './fixtures/flows.ts';

const DAY = 24 * 60 * 60_000;
const rows = (owner: Console) => owner.page.getByTestId('gym-row');
const failed = { status: 500, headers: { 'access-control-allow-origin': 'https://azm-owner.pages.dev' }, body: '{"ok":false,"error":"error"}' };

/** Signed in, in English, on the list, with whatever `add` put in it. */
async function start(owner: Console, add: (owner: Console) => void = sample): Promise<void> {
  await setUp(owner);
  await owner.english();
  add(owner);
  // The empty list of the sign-in shows until this answer arrives.
  const answered = owner.page.waitForResponse(`${API}gyms`);
  await owner.page.getByTestId('nav-gyms').click();
  await (await answered).finished();
  if (owner.db.gyms.length > 0) await expect(rows(owner).first()).toBeVisible();
}

function sample(owner: Console): void {
  const now = Date.now();
  owner.db.addGym('صالة الأبطال', { owner: 'إيمان', license: 'trial', trialUntil: now + 10 * DAY, members: 12 });
  owner.db.addGym('Sample Coach', { kind: 'coach', owner: 'Sample Trainer', license: 'perpetual', cloudUntil: now + 200 * DAY, members: 4 });
  owner.db.addGym('Quiet Place', { lastActivity: now - 20 * DAY, license: 'none', owner: 'Sample Invitee', ownerPending: true });
  owner.db.addGym('Demo Place', { demo: true });
  owner.db.addGym('Gone Place', { deleted: true });
}

async function open(owner: Console, name: string): Promise<void> {
  await owner.page.getByRole('button', { name }).click();
  await expect(owner.page.getByTestId('notes')).toBeVisible();
}

test('sign-in lands on the list: what a row says, search, filters, demos', async ({ owner, page }) => {
  await setUp(owner);
  await page.getByTestId('sign-out').click();
  await owner.english();
  sample(owner);
  await signInToGyms(owner);
  await expect(owner.h1()).toHaveText('Gyms and coaches');
  await expect(owner.h1()).toBeFocused();
  await expect(rows(owner)).toHaveCount(3);
  await expect(page.getByTestId('count')).toHaveText('3 of 3');
  await expect(rows(owner).filter({ hasText: 'صالة الأبطال' })).toContainText('Trial');
  await expect(rows(owner).filter({ hasText: 'Sample Coach' })).toContainText('Desk, permanent');
  await expect(rows(owner).filter({ hasText: 'Quiet Place' })).toContainText('No license');
  await expect(rows(owner).filter({ hasText: 'Quiet Place' })).toContainText('Invite not accepted');

  const search = page.getByRole('searchbox', { name: 'Search' });
  await search.fill('الابطال');
  await expect(rows(owner)).toHaveCount(1);
  await search.fill('ايمان');
  await expect(rows(owner)).toHaveCount(1);
  await search.fill('sample TRAINER');
  await expect(rows(owner)).toContainText(['Sample Coach']);
  await search.fill('nobody at all');
  await expect(page.getByTestId('no-match')).toHaveText('No match. Try another name or clear the filter.');
  await expect(page.getByTestId('count')).toHaveText('0 of 3');
  await search.fill('');

  for (const [filter, names] of [
    ['gym', ['Quiet Place', 'صالة الأبطال']],
    ['coach', ['Sample Coach']],
    ['renews', ['صالة الأبطال']],
    ['quiet', ['Quiet Place']],
    ['all', ['Quiet Place', 'Sample Coach', 'صالة الأبطال']],
  ] as const) {
    await page.getByTestId(`filter-${filter}`).click();
    await expect(page.getByTestId(`filter-${filter}`)).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('open-gym')).toHaveText([...names]);
  }
  await page.getByTestId('filter-demo').click();
  await expect(rows(owner)).toHaveCount(4);
  await expect(page.getByTestId('count')).toHaveText('4 of 4');
  expect(page.url()).toBe('https://azm-owner.pages.dev/');
});

test('open and back: the search, filter and scroll are still there, and nothing is stored', async ({ owner, page }) => {
  await start(owner, (o) => {
    for (let i = 10; i < 50; i++) o.db.addGym(`Sample Gym ${i}`);
    o.db.addGym('Sample Coach', { kind: 'coach' });
  });
  await page.getByTestId('search').fill('sample gym');
  await page.getByTestId('filter-gym').click();
  await rows(owner).last().scrollIntoViewIfNeeded();
  const scrolled = await page.evaluate(() => window.scrollY);
  expect(scrolled).toBeGreaterThan(0);
  await page.getByRole('button', { name: 'Sample Gym 49' }).click();
  await expect(owner.h1()).toHaveText('Sample Gym 49');
  await expect(owner.h1()).toBeFocused();
  expect(await page.evaluate(() => window.scrollY)).toBe(0);
  await page.getByTestId('back').click();
  await expect(page.getByTestId('search')).toHaveValue('sample gym');
  await expect(page.getByTestId('filter-gym')).toHaveAttribute('aria-pressed', 'true');
  await expect(rows(owner)).toHaveCount(40);
  expect(await page.evaluate(() => window.scrollY)).toBe(scrolled);
  expect(page.url()).toBe('https://azm-owner.pages.dev/');
  const stored = await page.evaluate(() => JSON.stringify([{ ...localStorage }, { ...sessionStorage }, history.state]));
  expect(stored).not.toContain('sample');
  // Signing out forgets it.
  await page.getByTestId('sign-out').click();
  await signInToGyms(owner);
  await expect(page.getByTestId('search')).toHaveValue('');
});

test('empty, loading, a server error with retry, offline, more than 500, alerts', async ({ owner, page, context }) => {
  await start(owner, () => undefined);
  await expect(page.getByTestId('gyms-empty')).toContainText('No gyms or coaches yet');
  await expect(page.getByTestId('gyms-empty')).toContainText('The first one added appears here.');

  await page.getByTestId('nav-security').click();
  let release = () => {};
  const held = new Promise<void>((done) => (release = done));
  owner.override = (route, name) => (name === 'gyms' ? held.then(() => route.fulfill(failed)) : null);
  await page.getByTestId('nav-gyms').click();
  // The rows of before stay while they are asked for again.
  await expect(page.getByTestId('gyms-empty')).toBeVisible();
  release();
  await expect(page.getByRole('alert')).toContainText('Something went wrong');
  owner.override = null;
  for (let i = 0; i < 501; i++) owner.db.addGym(`Sample ${1000 + i}`);
  owner.db.alertsFailing = 2;
  await page.getByTestId('retry').click();
  await expect(rows(owner)).toHaveCount(500);
  await expect(page.getByTestId('gyms-more')).toHaveText('Only the first 500 are shown.');
  await expect(page.getByTestId('alerts-failing')).toContainText('Waiting: 2.');

  await context.setOffline(true);
  await expect(page.getByTestId('offline')).toBeVisible();
  await page.getByRole('button', { name: 'Sample 1000' }).click();
  await expect(page.getByRole('alert')).toContainText("You're offline");
  await context.setOffline(false);
  await page.getByTestId('retry').click();
  await expect(page.getByTestId('notes')).toBeVisible();
});

test('a busy gym: repeats fold, the rest opens on request, and the note stays near', async ({ owner, page }) => {
  // Noon, so that the minutes below stay within one day.
  const noon = new Date().setHours(12, 0, 0, 0) - DAY;
  const run = (what: string, days: number, times: number) => Array.from({ length: times }, (_, i) => ({ at: noon - days * DAY - i * 60_000, what }));
  await start(owner, (o) => {
    o.db.addGym('Busy Gym', {
      activity: [...run('exercises', 0, 9), ...run('exercises', 1, 1), ...run('staff', 2, 1), ...run('desk', 3, 5), ...run('plans', 4, 1), ...run('invites', 5, 1), ...run('members', 6, 2)],
    });
  });
  await open(owner, 'Busy Gym');
  const lines = page.getByTestId('activity');
  await expect(lines).toHaveCount(6);
  await expect(page.getByTestId('times')).toHaveText(['9 times', '5 times']);
  await page.getByTestId('recent-all').click();
  await expect(lines).toHaveCount(7);
  await expect(page.getByTestId('recent-all')).toHaveCount(0);

  // A long list beside it opens no gap above the note.
  const people = await page.getByTestId('people').boundingBox();
  const notes = await page.getByTestId('notes').boundingBox();
  expect(notes!.y - (people!.y + people!.height)).toBeLessThan(24);
});

test("a gym's page: plan, Desk, people, activity, copy, and a coach's", async ({ owner, page, context }) => {
  const now = Date.now();
  await start(owner, (o) => {
    o.db.addGym('Sample Gym', {
      license: 'trial',
      trialUntil: now + 10 * DAY,
      members: 214,
      staff: 3,
      desk: { appVersion: '1.8.2', latestVersion: '1.9.0', lastSeenAt: now - 3 * DAY, pairedAt: now - 60 * DAY },
      activity: [{ at: now - DAY, what: 'plans' }, { at: now - 2 * DAY, what: 'constructor' }],
    });
    o.db.addGym('Sample Coach', { kind: 'coach', members: 31, lastActivity: null, ownerEmail: null });
  });
  await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: 'https://azm-owner.pages.dev' });
  await open(owner, 'Sample Gym');
  await expect(owner.h1()).toHaveText('Sample Gym');
  await expect(page.getByTestId('subscription')).toContainText('Trial');
  await expect(page.getByTestId('desk')).toContainText('1.8.2');
  await expect(page.getByTestId('desk')).toContainText('Behind');
  await expect(page.getByTestId('desk')).toContainText('No sync for 48 hours');
  await expect(page.getByTestId('desk')).toContainText('3 days ago');
  await expect(page.getByTestId('people')).toContainText('214');
  await expect(page.getByTestId('people')).toContainText('Captains');
  await expect(page.getByTestId('activity')).toContainText(['Plans changed', 'Other activity']);
  await expect(page.getByTestId('recent')).toContainText('No member names, no content.');
  await expect(page.getByTestId('owner-email')).toHaveAttribute('dir', 'ltr');
  await page.getByTestId('copy-email').click();
  await expect(page.getByTestId('people').getByRole('status')).toHaveText('Copied.');
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('owner@example.com');

  await page.getByTestId('back').click();
  await open(owner, 'Sample Coach');
  await expect(page.getByTestId('desk')).toContainText('No Desk paired');
  await expect(page.getByTestId('people')).toContainText('Clients');
  await expect(page.getByTestId('people')).not.toContainText('Captains');
  await expect(page.getByTestId('last-activity')).toContainText('None yet');
  await expect(page.getByTestId('copy-email')).toHaveCount(0);

  // The nav button of the open tab goes back to the list, in Arabic too.
  await page.getByTestId('lang').click();
  await expect(page.getByTestId('back')).toContainText('كل الصالات والمدربين');
  await page.getByTestId('nav-gyms').click();
  await expect(rows(owner)).toHaveCount(2);
});

test('a gym that is gone says so, with a way back', async ({ owner, page }) => {
  await start(owner);
  owner.db.gyms.find((g) => g.name === 'Sample Coach')!.deleted = true;
  await page.getByRole('button', { name: 'Sample Coach' }).click();
  await expect(page.getByTestId('gym-gone')).toHaveText('This gym or coach is no longer there.');
  await page.getByTestId('back').click();
  await expect(rows(owner)).toHaveCount(2);
});

test('the note: save, delete, conflict, limit, blocked', async ({ owner, page }) => {
  await start(owner);
  await open(owner, 'Sample Coach');
  const note = page.getByTestId('note');
  const save = page.getByTestId('save-note');
  const saved = page.getByTestId('note-saved');
  const gym = owner.db.gyms.find((g) => g.name === 'Sample Coach')!;
  await expect(save).toBeDisabled();
  await note.fill('   ');
  await expect(save).toBeDisabled();
  await note.fill(' First line\nsecond ');
  await save.click();
  await expect(saved).toHaveText('Note saved.');
  await expect(note).toHaveValue('First line\nsecond');
  await expect(save).toBeDisabled();
  expect(gym.note).toMatchObject({ body: 'First line\nsecond', version: 1 });

  // Changed somewhere else: the typed text stays until the saved one is asked for.
  await note.fill('Mine');
  gym.note = { body: 'Theirs', version: 2, updatedAt: Date.now() };
  await save.click();
  await expect(page.getByTestId('notes').getByRole('alert')).toContainText('changed somewhere else');
  await expect(note).toHaveValue('Mine');
  expect(gym.note.body).toBe('Theirs');
  await page.getByTestId('load-note').click();
  await expect(note).toHaveValue('Theirs');
  await expect(page.getByTestId('load-note')).toHaveCount(0);

  await expect(page.getByTestId('note-count')).toHaveCount(0);
  await note.fill('ن'.repeat(3501));
  await expect(page.getByTestId('note-count')).toContainText('3501 / 4000');
  await note.fill('ن'.repeat(4001));
  await expect(save).toBeDisabled();
  await expect(page.getByTestId('note-count')).toContainText('at most');
  await note.fill('ن'.repeat(4000));
  await save.click();
  await expect(saved).toHaveText('Note saved.');

  await note.fill('');
  await save.click();
  await expect(saved).toHaveText('Note saved.');
  expect(gym.note).toBeNull();

  owner.db.blockedAt = Date.now();
  await note.fill('During a recovery');
  await save.click();
  await expect(page.getByTestId('notes').getByRole('alert')).toContainText('Changes are blocked');
  await expect(save).toBeDisabled();
  await expect(note).toHaveValue('During a recovery');
  expect(gym.note).toBeNull();
});

test('a note that can not be saved now keeps its text', async ({ owner, page, context }) => {
  await start(owner);
  await open(owner, 'Sample Coach');
  await page.getByTestId('note').fill('Kept');
  owner.override = (route, name) => (name === 'save_note' ? route.fulfill(failed) : null);
  await page.getByTestId('save-note').click();
  await expect(page.getByTestId('notes').getByRole('alert')).toContainText('Something went wrong');
  await expect(page.getByTestId('note')).toHaveValue('Kept');
  owner.override = null;
  await context.setOffline(true);
  await expect(page.getByTestId('save-note')).toBeDisabled();
  await context.setOffline(false);
  await page.getByTestId('save-note').click();
  await expect(page.getByTestId('note-saved')).toHaveText('Note saved.');
  await page.getByTestId('nav-audit').click();
  await expect(page.getByTestId('audit')).toContainText('Note saved');
  await expect(page.getByTestId('audit')).toContainText('Sample Coach');
  await expect(page.getByTestId('audit')).not.toContainText('Kept');
});

test('unsaved text: back, another tab and sign-out ask first', async ({ owner, page }) => {
  await start(owner);
  await open(owner, 'Sample Coach');
  const dialog = page.locator('dialog');
  await page.getByTestId('note').fill('Not saved');
  for (const way of ['back', 'nav-security', 'nav-gyms', 'sign-out']) {
    await page.getByTestId(way).click();
    await expect(dialog, way).toContainText('Leave without saving?');
    await page.getByTestId('leave-stay').click();
    await expect(dialog).toHaveCount(0);
    await expect(page.getByTestId('note')).toHaveValue('Not saved');
  }
  await page.getByTestId('back').click();
  await page.getByTestId('leave-go').click();
  await expect(rows(owner)).toHaveCount(3);
  await open(owner, 'Sample Coach');
  await expect(page.getByTestId('note')).toHaveValue('');
  await page.getByTestId('note').fill('Again');
  await page.getByTestId('nav-security').click();
  await page.getByTestId('leave-go').click();
  await expect(owner.h1()).toHaveText('Security');
  await page.getByTestId('nav-gyms').click();
  await open(owner, 'Sample Coach');
  await page.getByTestId('note').fill('Once more');
  await page.getByTestId('sign-out').click();
  await page.getByTestId('leave-go').click();
  await expect(page.getByText('You are signed out.')).toBeVisible();
  expect(owner.db.gyms.every((g) => g.note === null)).toBe(true);
});

test('the session ends while typing: the warning, then nothing is left', async ({ owner, page }) => {
  await page.clock.install();
  await start(owner);
  await open(owner, 'Sample Coach');
  await page.getByTestId('note').fill('Secret draft');
  await page.clock.fastForward('13:30');
  await expect(page.getByTestId('session-warning')).toBeVisible();
  const asked = owner.calls.length;
  await page.getByTestId('stay').click();
  await expect(page.getByTestId('session-warning')).toHaveCount(0);
  expect(owner.calls.slice(asked)).toEqual(['gym']);
  await expect(page.getByTestId('note')).toHaveValue('Secret draft');
  await page.clock.fastForward('15:01');
  await expect(owner.h1()).toHaveText('Your session ended');
  expect(await page.content()).not.toContain('Secret draft');
  expect(await page.content()).not.toContain('Sample Coach');
  await page.getByTestId('expired-next').click();
  await signIn(owner);
  await page.getByTestId('nav-gyms').click();
  await open(owner, 'Sample Coach');
  await expect(page.getByTestId('note')).toHaveValue('');
});

test('names, emails and notes are text, however hostile or long', async ({ owner, page }) => {
  const hostile = { name: '<img src=x onerror=alert(1)>', owner: '\u202e"><b>owner</b>', email: `<script>alert(2)</script>${'x'.repeat(200)}@example.com` };
  const note = '</textarea><i>note</i>';
  await start(owner, (o) => {
    o.db.addGym(hostile.name, { owner: hostile.owner, ownerEmail: hostile.email, license: '<b>odd</b>', note: { body: note, version: 1, updatedAt: Date.now() } });
    o.db.addGym('y'.repeat(60));
  });
  const wide = () => page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
  const fits = async () => {
    const size = page.viewportSize()!;
    await page.setViewportSize({ width: 320, height: 700 });
    expect(await wide()).toBeLessThanOrEqual(0);
    await page.evaluate(() => (document.documentElement.style.fontSize = '200%'));
    expect(await wide()).toBeLessThanOrEqual(0);
    await page.evaluate(() => (document.documentElement.style.fontSize = ''));
    await page.setViewportSize(size);
  };
  await expect(page.locator('bdi', { hasText: hostile.owner })).toBeVisible();
  await expect(page.getByTestId('gyms')).toContainText('<b>odd</b>');
  await fits();
  await open(owner, hostile.name);
  await expect(owner.h1()).toHaveText(hostile.name);
  await expect(page.getByTestId('owner-email')).toHaveText(hostile.email);
  await expect(page.getByTestId('note')).toHaveValue(note);
  await expect(page.locator('main img, main script, main b, main i')).toHaveCount(0);
  await fits();
});
