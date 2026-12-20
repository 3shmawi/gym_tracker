import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeCheckin, type FakeMember, type Mock, type MockOptions } from './fixtures/supabase';
import { msg, tools, type Lang } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

// Weekly check-ins on the coach's web (migration 0058, C2b): This week shows the counts, the client page has a
// Check-ins tab with the check-in, its photos and a reply box. The RPCs and the signed photo URLs are faked in
// e2e/fixtures/supabase.ts (the photo URL answers with a local image).

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const GYM = GYM_A.id;
const WEEK = `/g/${GYM}/week`;
const calls = (mock: Mock, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const SHOTS = process.env.E2E_SHOTS_DIR;

const uid = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;
const iso = (ms: number) => new Date(ms).toISOString();
const PERSON = 'dddddddd-0000-4000-8000-000000000001';
const photo = (n: number) => `eeeeeeee-0000-4000-8000-${String(n).padStart(12, '0')}`;

/** The Saturday that starts the week that holds now (UTC date, as the fixture's coach_week_checkins). */
function thisWeek(): string {
  const now = new Date();
  const back = (now.getUTCDay() + 1) % 7;
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - back)).toISOString().slice(0, 10);
}
const lastWeek = () => new Date(new Date(`${thisWeek()}T00:00:00Z`).getTime() - 7 * DAY).toISOString().slice(0, 10);
const longDate = (lang: Lang, date: string) => new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${date}T00:00:00Z`));

function client(n: number, name: string, over: Partial<FakeMember> = {}): FakeMember {
  const now = Date.now();
  return { id: uid(n), gym_id: GYM, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: iso(now - 60 * DAY), ended_at: null, created_at: iso(now - 61 * DAY), contact_phone: null, shares_solo: false, last_workout_at: iso(now - DAY), has_plan: true, ...over };
}
const members = (): FakeMember[] => [
  { ...client(1, 'Coach Owner'), role: 'owner', can_edit_plan: true },
  client(2, 'Mona Ali'),
  client(3, 'Ahmed Hassan'),
  client(4, 'Youssef Khaled'),
  client(5, 'Layla Ibrahim', { status: 'pending', joined_at: null }),
];

function checkin(n: number, week: string, over: Partial<FakeCheckin> = {}): FakeCheckin {
  return {
    id: uid(200 + n), gym_id: GYM, membership_id: uid(2), person_id: PERSON, week_start: week, submitted_at: iso(Date.now() - DAY), mood: 4, energy: 3, sleep: 5, hunger: 2, adherence: 80,
    notes: 'Felt strong this week.\nSlept badly on Tuesday.', body: { v: 1, measured_at: iso(Date.now() - 2 * DAY), weight_kg: 81.4, waist_cm: 88, body_fat_pct: 18 }, photo_ids: [photo(1), photo(2)],
    coach_reply: null, replied_at: null, seen_by_coach_at: null, ...over,
  };
}

const coachGym = [{ ...GYM_A, name: 'Coach Space', role: 'owner' as const, kind: 'coach' as const }];
const options = (over: MockOptions = {}): MockOptions => ({
  gyms: coachGym,
  members: members(),
  invites: [],
  coaching: { checkins: [checkin(1, thisWeek()), checkin(2, lastWeek(), { seen_by_coach_at: iso(Date.now() - 6 * DAY), coach_reply: 'Nice work, keep going.', replied_at: iso(Date.now() - 6 * DAY), photo_ids: [], notes: null })], states: { [uid(4)]: 'missed' } },
  ...over,
});

const nav = (page: Page, lang: Lang = 'en') => (isPhone(page) ? tools(page, lang) : Promise.resolve(page.getByRole('navigation', { name: msg(lang, 'app.mainNav') })));

test.describe('coach check-ins', () => {
  test('This week shows the counts, a client\'s check-in opens with its photos, and the coach replies', async ({ page }) => {
    const mock = await open(page, { ...options(), path: WEEK });
    await expect(page.getByTestId('coach-week-page')).toBeVisible();

    // Counts: Mona sent hers, Ahmed is waiting, Youssef missed; nobody is "not yet".
    await expect(page.getByTestId('coach-ci-count-submitted').locator('b')).toHaveText('1');
    await expect(page.getByTestId('coach-ci-count-open').locator('b')).toHaveText('1');
    await expect(page.getByTestId('coach-ci-count-not_yet').locator('b')).toHaveText('0');
    await expect(page.getByTestId('coach-ci-count-missed').locator('b')).toHaveText('1');
    const rows = page.getByTestId('coach-checkin-row');
    await expect(rows).toHaveCount(3);
    await expect(rows.nth(0)).toContainText('Mona Ali');
    await expect(rows.nth(0).getByTestId('coach-ci-new')).toHaveText(en('coach.ci.new'));
    await expect(rows.nth(1)).toContainText('Ahmed Hassan');
    await expect(rows.nth(1)).toContainText(en('coach.ci.dueOn', { day: 'Friday' }));
    await expect(rows.nth(2)).toContainText(en('coach.ci.count.missed'));
    if (SHOTS) await page.screenshot({ path: `${SHOTS}/week-en-${isPhone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });

    // Open Mona's check-in: the Check-ins tab at that week.
    await rows.nth(0).getByRole('link', { name: en('coach.ci.open', { name: 'Mona Ali' }) }).click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM}/members/${uid(2)}/checkins/${thisWeek()}$`));
    await expect(page.getByRole('heading', { level: 1, name: 'Mona Ali' })).toBeVisible();
    await expect(page.getByTestId('member-tab-checkins')).toHaveAttribute('aria-current', 'page');
    const cards = page.getByTestId('checkin');
    await expect(cards).toHaveCount(2);
    const first = cards.first();
    await expect(first.getByRole('heading', { level: 3 })).toHaveText(en('coach.ci.weekOf', { date: longDate('en', thisWeek()) }));
    await expect(first.getByTestId('checkin-mood')).toContainText(en('coach.ci.mood.4'));
    await expect(first.getByTestId('checkin-adherence')).toHaveText('80%');
    await expect(first.getByTestId('checkin-notes')).toHaveText('Felt strong this week.\nSlept badly on Tuesday.');
    await expect(first.getByTestId('checkin-body')).toContainText('81.4 kg');
    await expect(first.getByTestId('checkin-body')).toContainText('88 cm');

    // Opening it marked it seen; the page asked for the signed URLs of its two photos for 60 seconds.
    await expect.poll(() => calls(mock, 'mark_checkin_seen').length).toBe(1);
    expect(calls(mock, 'mark_checkin_seen')[0]?.body).toEqual({ p_checkin: uid(201) });
    const thumbs = first.getByTestId('checkin-photo');
    await expect(thumbs).toHaveCount(2);
    await expect(thumbs.first().locator('img')).toHaveAttribute('alt', en('coach.ci.photoAlt', { n: 1, date: longDate('en', thisWeek()) }));
    await expect.poll(() => thumbs.first().locator('img').evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
    expect(mock.storage).toContain('sign-batch/60/2');
    expect(mock.storage).toContain(`sign/body-photos/${PERSON}/${photo(1)}.jpg`);

    // The larger view: a dialog, closed with Escape; focus goes back to the thumbnail.
    await thumbs.first().click();
    const dialog = page.getByRole('dialog');
    await expect(dialog.locator('img')).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(dialog).toHaveCount(0);
    await expect(thumbs.first()).toBeFocused();

    // The reply: empty is refused with no call, then saved and shown.
    await first.getByTestId('checkin-reply-save').click();
    await expect(first.getByTestId('checkin-reply-error')).toHaveText(en('coach.ci.err.empty'));
    expect(calls(mock, 'reply_checkin')).toHaveLength(0);
    await first.getByTestId('checkin-reply-input').fill('  Great week, Mona. Keep the sleep up.  ');
    await first.getByTestId('checkin-reply-save').click();
    await expect(first.getByTestId('checkin-reply-text')).toHaveText('Great week, Mona. Keep the sleep up.');
    expect(calls(mock, 'reply_checkin')[0]?.body).toEqual({ p_checkin: uid(201), p_text: 'Great week, Mona. Keep the sleep up.' });
    expect(mock.coach.checkins.find((c) => c.id === uid(201))?.coach_reply).toBe('Great week, Mona. Keep the sleep up.');

    // The older check-in keeps its reply, and has no photos.
    const older = cards.nth(1);
    await expect(older.getByTestId('checkin-reply-text')).toHaveText('Nice work, keep going.');
    await expect(older.getByTestId('checkin-photos')).toHaveCount(0);

    // Edit the reply.
    await first.getByTestId('checkin-reply-edit').click();
    await first.getByTestId('checkin-reply-input').fill('Great week.');
    await first.getByTestId('checkin-reply-save').click();
    await expect(first.getByTestId('checkin-reply-text')).toHaveText('Great week.');
    expect(await noSideScroll(page)).toBe(true);
    if (SHOTS) await page.screenshot({ path: `${SHOTS}/tab-en-${isPhone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
  });

  test('the Check-ins tab sets the client\'s day, and Settings sets the space\'s day', async ({ page }) => {
    const mock = await open(page, { ...options(), path: `/g/${GYM}/members/${uid(3)}/checkins` });
    await expect(page.getByTestId('checkin-empty')).toContainText(en('coach.ci.empty', { day: 'Friday' }));
    // The saved setting is read: the client follows the space's day (Friday).
    await expect(page.getByTestId('checkin-day-select')).toHaveValue('default');
    await expect(page.getByTestId('checkin-day-select').locator('option').first()).toHaveText(en('coach.ci.day.defaultWith', { day: 'Friday' }));
    await page.getByTestId('checkin-day-select').selectOption('6');
    await expect(page.getByTestId('checkin-day-ok')).toHaveText(en('coach.ci.day.saved'));
    expect(calls(mock, 'set_checkin_day')[0]?.body).toEqual({ p_membership: uid(3), p_weekday: 6 });
    await expect(page.getByTestId('checkin-day-now')).toContainText('Saturday');
    await expect(page.getByTestId('checkin-day-select')).toHaveValue('6');
    await page.getByTestId('checkin-day-select').selectOption('default');
    await expect(page.getByTestId('checkin-day-ok')).toHaveText(en('coach.ci.day.savedDefault'));
    expect(calls(mock, 'set_checkin_day')[1]?.body).toEqual({ p_membership: uid(3), p_weekday: null });

    await page.goto(`/g/${GYM}/settings`);
    await expect(page.getByTestId('space-checkin-day')).toBeVisible();
    await expect(page.getByTestId('space-checkin-day-now')).toHaveText(en('coach.ci.space.current', { day: 'Friday' }));
    await expect(page.getByTestId('space-checkin-day-select')).toHaveValue('5');
    await page.getByTestId('space-checkin-day-select').selectOption('0');
    await expect(page.getByTestId('space-checkin-day-ok')).toHaveText(en('coach.ci.space.saved', { day: 'Sunday' }));
    expect(calls(mock, 'set_space_checkin_day')[0]?.body).toEqual({ p_gym: GYM, p_weekday: 0 });
    expect(mock.coach.spaceDay).toBe(0);
    await expect(page.getByTestId('space-checkin-day-now')).toHaveText(en('coach.ci.space.current', { day: 'Sunday' }));
  });

  test('a photo that can\'t be signed shows a placeholder, and a reply the server refuses shows inline', async ({ page }) => {
    await open(page, { ...options({ coaching: { checkins: [checkin(1, thisWeek())], photos: 'error', replyError: 'not_found' } }), path: `/g/${GYM}/members/${uid(2)}/checkins` });
    await expect(page.getByTestId('checkin-photo-broken')).toHaveCount(2);
    await expect(page.getByTestId('checkin-photo-broken').first()).toContainText(en('coach.ci.photoBroken'));
    await page.getByTestId('checkin-reply-input').fill('Hello');
    await page.getByTestId('checkin-reply-save').click();
    await expect(page.getByTestId('checkin-reply-error')).toContainText(en('fail.notFound'));
    await expect(page.getByTestId('checkin-reply-input')).toHaveValue('Hello');
  });

  test('hostile notes and replies stay text', async ({ page }) => {
    const hostile = '<img src=x onerror="window.__pwned=1"><script>window.__pwned=2</script>';
    await open(page, { ...options({ coaching: { checkins: [checkin(1, thisWeek(), { notes: hostile, photo_ids: [], coach_reply: hostile, replied_at: iso(Date.now()) })] } }), path: `/g/${GYM}/members/${uid(2)}/checkins` });
    await expect(page.getByTestId('checkin-notes')).toHaveText(hostile);
    await expect(page.getByTestId('checkin-reply-text')).toHaveText(hostile);
    expect(await page.evaluate(() => (window as unknown as { __pwned?: number }).__pwned)).toBeUndefined();
    await expect(page.getByTestId('checkin').locator('img')).toHaveCount(0);
  });

  test('shows the error state with a retry when the check-ins do not load, and keeps the week\'s clients', async ({ page }) => {
    const mock = await open(page, { ...options({ coaching: { checkinsFail: true } }), path: WEEK });
    await expect(page.getByTestId('coach-checkins-failed')).toBeVisible();
    await expect(page.getByTestId('coach-week-header')).toBeVisible();
    mock.set({});
    await expect(page.getByRole('button', { name: en('state.retry') }).first()).toBeVisible();
  });

  test('a normal gym has no Check-ins tab and no check-in day in Settings', async ({ page }) => {
    await open(page, { path: `/g/${GYM}/members/${uid(2)}`, members: members() });
    await expect(page.getByRole('heading', { level: 1, name: 'Mona Ali' })).toBeVisible();
    await expect(page.getByTestId('member-tabs')).toHaveCount(0);
    await page.goto(`/g/${GYM}/settings`);
    await expect(page.getByTestId('space-checkin-day')).toHaveCount(0);
  });

  test('a captain of a coaching space does not get the tab', async ({ page }) => {
    await open(page, { ...options({ gyms: [{ ...GYM_A, name: 'Coach Space', role: 'captain' as const, kind: 'coach' as const }] }), path: `/g/${GYM}/members/${uid(2)}/checkins` });
    await expect(page.getByTestId('checkins-tab')).toHaveCount(0);
  });
});

test.describe('coach check-ins: Arabic', () => {
  test('This week and the Check-ins tab read in Arabic and right to left', async ({ page }) => {
    await open(page, { ...options(), path: WEEK, lang: 'ar' });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByTestId('coach-checkins').getByRole('heading', { level: 2 })).toHaveText(msg('ar', 'coach.ci.title'));
    await expect(page.getByTestId('coach-ci-new').first()).toHaveText(msg('ar', 'coach.ci.new'));
    expect(await noSideScroll(page)).toBe(true);
    if (SHOTS) await page.screenshot({ path: `${SHOTS}/week-ar-${isPhone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
    await page.getByTestId('coach-checkin-row').first().getByRole('link').click();
    await expect(page.getByTestId('member-tab-checkins')).toHaveText(msg('ar', 'coach.tab.checkins'));
    const first = page.getByTestId('checkin').first();
    await expect(first.getByRole('heading', { level: 3 })).toHaveText(msg('ar', 'coach.ci.weekOf', { date: longDate('ar', thisWeek()) }));
    await expect(first.getByTestId('checkin-mood')).toContainText(msg('ar', 'coach.ci.mood.4'));
    await expect(first.getByTestId('checkin-reply-input')).toHaveAttribute('dir', 'auto');
    expect(await noSideScroll(page)).toBe(true);
    if (SHOTS) await page.screenshot({ path: `${SHOTS}/tab-ar-${isPhone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
  });
});

test.describe('coach check-ins: accessibility', () => {
  for (const lang of ['en', 'ar'] as const) {
    test(`This week, the tab and Settings have no axe violations (${lang})`, async ({ page }) => {
      await open(page, { ...options(), path: WEEK, lang });
      await expect(page.getByTestId('coach-checkins')).toBeVisible();
      const scan = async () => {
        const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
        expect(result.violations.map((v) => `${v.id}: ${v.nodes.length}`)).toEqual([]);
      };
      await scan();
      await page.goto(`/g/${GYM}/members/${uid(2)}/checkins`);
      await expect(page.getByTestId('checkin').first()).toBeVisible();
      await expect.poll(() => page.getByTestId('checkin-photo').first().locator('img').evaluate((img: HTMLImageElement) => img.complete)).toBe(true);
      await scan();
      await page.getByTestId('checkin-photo').first().click();
      await scan();
      await page.keyboard.press('Escape');
      await page.goto(`/g/${GYM}/settings`);
      await expect(page.getByTestId('space-checkin-day')).toBeVisible();
      await scan();
    });
  }
});

test.describe('coach check-ins: navigation', () => {
  test('This week is in the coach menu', async ({ page }) => {
    await open(page, { ...options(), path: `/g/${GYM}/members` });
    await expect((await nav(page)).getByRole('link', { name: en('nav.week') })).toBeVisible();
  });
});
