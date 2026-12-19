import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, mockSupabase, prefs, test, type FakeCoachRequest, type FakeMember, type Mock, type MockOptions } from './fixtures/supabase';
import { msg, signInWithCode, tools, type Lang } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';
import { signedInBefore } from './fixtures/supabase';

// Online coaching, the coach's dashboard (migration 0054, C1b): sign in, accept the invite link's requests, make
// the link, see the clients and who didn't train this week, save a phone for WhatsApp, close the coaching.
// The RPCs are faked in e2e/fixtures/supabase.ts.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const GYM = GYM_A.id;
const CLIENTS = `/g/${GYM}/members`;
const WEEK = `/g/${GYM}/week`;
const calls = (mock: Mock, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

const uid = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;
const iso = (ms: number) => new Date(ms).toISOString();

function client(n: number, name: string, over: Partial<FakeMember> = {}): FakeMember {
  const now = Date.now();
  return { id: uid(n), gym_id: GYM, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: iso(now - 60 * DAY), ended_at: null, created_at: iso(now - 61 * DAY), contact_phone: null, shares_solo: false, last_workout_at: null, has_plan: true, ...over };
}
const owner = (): FakeMember => ({ ...client(1, 'Coach Owner'), role: 'owner', can_edit_plan: true });

/** Mona trained a moment ago; Ahmed 20 days ago; Youssef never; Layla waits to join. */
function members(): FakeMember[] {
  const now = Date.now();
  return [
    owner(),
    client(2, 'Mona Ali', { last_workout_at: iso(now - 1000), shares_solo: true }),
    client(3, 'Ahmed Hassan', { last_workout_at: iso(now - 20 * DAY) }),
    client(4, 'Youssef Khaled', { has_plan: false }),
    client(5, 'Layla Ibrahim', { status: 'pending', joined_at: null }),
  ];
}
const REQ1: FakeCoachRequest = { id: uid(101), gym_id: GYM, display_name: 'Omar Hany', created_at: iso(Date.now() - 3 * DAY) };
const REQ2: FakeCoachRequest = { id: uid(102), gym_id: GYM, display_name: 'Sara Ali', created_at: iso(Date.now() - 3_600_000) };

const coachGym = (role: 'owner' | 'captain' = 'owner') => [{ ...GYM_A, name: 'Coach Space', role, kind: 'coach' as const }];
const options = (over: MockOptions = {}): MockOptions => ({ gyms: coachGym(), members: members(), invites: [], ...over });

const nav = (page: Page, lang: Lang = 'en') => (isPhone(page) ? tools(page, lang) : Promise.resolve(page.getByRole('navigation', { name: msg(lang, 'app.mainNav') })));

test.describe('coach: Clients, link and the week', () => {
  test('a coach signs in, answers requests, makes the link, sees the week, saves a phone and closes the coaching', async ({ page, context }) => {
    await context.grantPermissions(['clipboard-read', 'clipboard-write']).catch(() => undefined);
    await page.addInitScript(() => {
      (window as unknown as { __opened: string[] }).__opened = [];
      window.open = (url) => {
        (window as unknown as { __opened: string[] }).__opened.push(String(url));
        return null;
      };
    });
    await prefs(page, 'en', 'light');
    const mock = await mockSupabase(page, options({ coaching: { requests: [REQ1, REQ2] } }));
    await page.goto('/');
    await signInWithCode(page);

    // One space: straight to Clients.
    await expect(page.getByRole('heading', { level: 1, name: en('coach.clients.title') })).toBeVisible();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM}/members$`));
    const menu = await nav(page);
    await expect(menu.getByRole('link', { name: en('nav.clients') })).toBeVisible();
    await expect(menu.getByRole('link', { name: en('nav.week') })).toBeVisible();
    await expect(menu.getByRole('link', { name: en('nav.desk') })).toHaveCount(0);
    await expect(menu.getByRole('link', { name: en('nav.money') })).toHaveCount(0);
    // On the phone the menu is a drawer: close it so it doesn't cover the page.
    if (isPhone(page)) await page.keyboard.press('Escape');

    // Two requests: accept one, decline the other (after asking).
    const requests = page.getByTestId('coach-requests');
    await expect(requests.getByRole('listitem')).toHaveCount(2);
    await expect(page.getByTestId(`coach-req-${REQ1.id}`)).toContainText('Omar Hany');
    await page.getByTestId(`coach-req-${REQ1.id}`).getByTestId('coach-req-accept').click();
    await expect(page.getByTestId('coach-ok')).toHaveText(en('coach.req.accepted', { name: 'Omar Hany' }));
    expect(calls(mock, 'coach_join_request_decide')[0]?.body).toEqual({ p_request: REQ1.id, p_accept: true });
    await page.getByTestId(`coach-req-${REQ2.id}`).getByTestId('coach-req-decline').click();
    await expect(page.getByRole('dialog')).toContainText(en('coach.req.declineTitle', { name: 'Sara Ali' }));
    expect(calls(mock, 'coach_join_request_decide')).toHaveLength(1);
    await page.getByTestId('coach-decline-confirm').click();
    await expect(page.getByTestId('coach-ok')).toHaveText(en('coach.req.declined', { name: 'Sara Ali' }));
    expect(calls(mock, 'coach_join_request_decide')[1]?.body).toEqual({ p_request: REQ2.id, p_accept: false });
    await expect(page.getByTestId('coach-requests')).toHaveCount(0);

    // The new client is in the list, with the chips.
    const list = page.getByTestId('coach-clients');
    await expect(list.getByRole('listitem')).toHaveCount(5);
    await expect(list).toContainText('Omar Hany');
    await expect(list.getByRole('listitem').filter({ hasText: 'Layla Ibrahim' })).toContainText(en('coach.chip.pending'));
    await expect(list.getByRole('listitem').filter({ hasText: 'Mona Ali' })).toContainText(en('coach.chip.solo'));
    await expect(list.getByRole('listitem').filter({ hasText: 'Youssef Khaled' })).toContainText(en('coach.chip.noPlan'));
    await expect(list.getByRole('listitem').filter({ hasText: 'Youssef Khaled' })).toContainText(en('coach.list.never'));

    // The link: made once, shown once, with the QR; copy and WhatsApp work.
    await expect(page.getByTestId('coach-link-card')).toContainText(en('coach.link.none'));
    await page.getByTestId('coach-link-make').click();
    const code = mock.coach.codes[0] ?? '';
    expect(code).toMatch(/^[A-HJKMNP-Z2-9]{8}$/);
    await expect(page.getByTestId('coach-link-url')).toHaveValue(`https://azmm.pages.dev/join/${code}`);
    await expect(page.getByRole('img', { name: en('coach.link.qrLabel') })).toBeVisible();
    await expect(page.getByTestId('coach-link-card')).toContainText(en('coach.link.once'));
    await page.getByTestId('coach-link-copy').click();
    await expect(page.getByTestId('coach-ok')).toHaveText(en('coach.link.copied'));
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(`https://azmm.pages.dev/join/${code}`);
    await page.getByTestId('coach-link-share').click();
    const opened = await page.evaluate(() => (window as unknown as { __opened: string[] }).__opened);
    expect(opened).toEqual([`https://wa.me/?text=${encodeURIComponent(`Train with me on Azm: https://azmm.pages.dev/join/${code}`)}`]);
    // Leaving shows nothing of the code afterwards.
    await page.getByTestId('coach-link-done').click();
    await expect(page.getByTestId('coach-link-url')).toHaveCount(0);
    await expect(page.getByTestId('coach-link-card')).toContainText(en('coach.link.on', { date: new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric' }).format(new Date()) }));
    await expect(page.locator('body')).not.toContainText(code);
    await page.getByTestId('coach-link-pause').click();
    await expect(page.getByTestId('coach-link-paused')).toHaveText(en('coach.link.paused'));
    await page.getByTestId('coach-link-new').click();
    await expect(page.getByRole('dialog')).toContainText(en('coach.link.newBody'));
    await page.getByRole('button', { name: en('member.cancel') }).click();
    expect(calls(mock, 'create_coach_link')).toHaveLength(1);

    // This week: Mona trained, the others didn't; the one who never trained is last.
    await (await nav(page)).getByRole('link', { name: en('nav.week') }).click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM}/week$`));
    await expect(page.getByTestId('coach-week-header')).toHaveText(en('coach.week.header', { done: 1, total: 4 }));
    const missed = page.getByTestId('coach-missed-row');
    await expect(missed).toHaveCount(3);
    await expect(missed.nth(0)).toContainText('Ahmed Hassan');
    await expect(missed.nth(0)).toContainText('Last workout');
    await expect(missed.nth(1)).toContainText('Omar Hany');
    await expect(missed.nth(1)).toContainText(en('coach.list.never'));
    await expect(missed.nth(2)).toContainText('Youssef Khaled');
    await expect(missed.nth(2)).toContainText(en('coach.list.never'));
    await expect(page.getByTestId('coach-wa')).toHaveCount(0);

    // A phone on the member page; the WhatsApp link carries the international digits.
    await missed.nth(0).getByRole('link', { name: en('coach.list.open', { name: 'Ahmed Hassan' }) }).click();
    await expect(page.getByRole('heading', { level: 1, name: 'Ahmed Hassan' })).toBeVisible();
    await expect(page.getByRole('heading', { name: en('coach.phone.title') })).toBeVisible();
    await expect(page.getByTestId('coach-phone-wa')).toHaveCount(0);
    await expect(page.getByRole('heading', { name: 'Gym card' })).toHaveCount(0);
    await page.getByTestId('coach-phone-input').fill('abc');
    await page.getByTestId('coach-phone-save').click();
    await expect(page.getByTestId('coach-phone-error')).toHaveText(en('coach.err.badPhone'));
    await page.getByTestId('coach-phone-input').fill('010 1234 5678');
    await page.getByTestId('coach-phone-save').click();
    await expect(page.getByTestId('coach-phone-ok')).toHaveText(en('coach.phone.saved'));
    expect(calls(mock, 'set_client_phone').at(-1)?.body).toEqual({ p_membership: uid(3), p_phone: '010 1234 5678' });
    await expect(page.getByTestId('coach-phone-wa')).toHaveAttribute('href', 'https://wa.me/201012345678');
    expect(mock.members.find((m) => m.id === uid(3))?.contact_phone).toBe('01012345678');

    // The week page now offers WhatsApp for him, with the same digits.
    await page.goto(WEEK);
    await expect(page.getByTestId('coach-wa')).toHaveAttribute('href', 'https://wa.me/201012345678');

    // Settings: no history choice; close the coaching after asking.
    await page.goto(`/g/${GYM}/settings`);
    await expect(page.getByRole('heading', { level: 1, name: en('set.title') })).toBeVisible();
    await expect(page.getByRole('heading', { name: en('set.historyTitle') })).toHaveCount(0);
    await expect(page.getByTestId('coach-close')).toContainText(en('coach.close.body'));
    await page.getByTestId('coach-close-open').click();
    await expect(page.getByRole('dialog')).toContainText(en('coach.close.body'));
    expect(calls(mock, 'close_coaching')).toHaveLength(0);
    await page.getByTestId('coach-close-confirm').click();
    await expect(page.getByTestId('coach-close-ok')).toHaveText(en('coach.close.done', { count: 5 }));
    expect(calls(mock, 'close_coaching')[0]?.body).toEqual({ p_gym: GYM });
    await page.goto(CLIENTS);
    await expect(page.getByTestId('coach-clients-empty')).toContainText(en('coach.list.empty'));
  });

  test('says in words that the client limit is reached, and that a new link is refused after too many', async ({ page }) => {
    await open(page, { ...options({ coaching: { requests: [REQ1], decide: 'client_limit', linkError: 'rate_limited' } }), path: CLIENTS });
    await page.getByTestId('coach-req-accept').click();
    await expect(page.getByTestId('coach-error')).toHaveText(en('coach.err.clientLimit'));
    await expect(page.getByTestId(`coach-req-${REQ1.id}`)).toBeVisible();
    await page.getByTestId('coach-link-make').click();
    await expect(page.getByTestId('coach-error')).toHaveText(en('coach.err.rateLimited'));
    await expect(page.getByTestId('coach-link-url')).toHaveCount(0);
  });

  test('"Add a client by name" opens the add page of a coaching space', async ({ page }) => {
    await open(page, { ...options(), path: CLIENTS });
    await page.getByRole('link', { name: en('coach.list.add') }).click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM}/members/add$`));
  });

  test('shows the error state with a retry when the lists do not load', async ({ page }) => {
    const mock = await open(page, { ...options({ coaching: { fails: true } }), path: CLIENTS });
    await expect(page.getByRole('heading', { name: en('state.errorTitle') })).toBeVisible();
    mock.set({});
    await expect(page.getByRole('button', { name: en('state.retry') }).first()).toBeVisible();
  });

  test('reads a pause that is already on, and resumes it', async ({ page }) => {
    const mock = await open(page, { ...options({ coaching: { link: { created_at: iso(Date.now() - 2 * DAY), paused: true } } }), path: CLIENTS });
    await expect(page.getByTestId('coach-link-paused')).toHaveText(en('coach.link.paused'));
    await page.getByTestId('coach-link-pause').click();
    await expect(page.getByTestId('coach-ok')).toHaveText(en('coach.link.nowResumed'));
    expect(calls(mock, 'pause_coach_link')[0]?.body).toEqual({ p_gym: GYM, p_paused: false });
    expect(mock.coach.link?.paused).toBe(false);
  });
});

test.describe('coach: Arabic', () => {
  test('the Clients and This week pages read in Arabic and right to left', async ({ page }) => {
    await open(page, { ...options({ coaching: { requests: [REQ1] } }), path: CLIENTS, lang: 'ar' });
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'coach.clients.title') })).toBeVisible();
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByTestId('coach-requests')).toContainText(msg('ar', 'coach.req.title'));
    await page.goto(WEEK);
    await expect(page.getByTestId('coach-week-header')).toHaveText(msg('ar', 'coach.week.header', { done: 1, total: 3 }));
    expect(await noSideScroll(page)).toBe(true);
  });
});

test.describe('coach: security', () => {
  test('the desk, today, money, requests, follow-up, alerts and announcements pages of a coaching space are "not found"', async ({ page }) => {
    await open(page, { ...options(), path: CLIENTS });
    await expect(page.getByRole('heading', { level: 1, name: en('coach.clients.title') })).toBeVisible();
    for (const where of ['desk', 'today', 'money', 'requests', 'followup', 'alerts', 'announcements']) {
      await page.goto(`/g/${GYM}/${where}`);
      await expect(page.getByRole('heading', { name: en('state.notFoundTitle') }), where).toBeVisible();
    }
    await page.goto(`/g/${GYM}/members/add-captain`);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
  });

  test('a captain, or the owner of a normal gym, cannot open /week', async ({ page }) => {
    await open(page, { gyms: [{ ...GYM_A, role: 'owner' }], path: WEEK });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await expect(page.getByTestId('coach-week-page')).toHaveCount(0);
    const other = await page.context().newPage();
    await signedInBefore(other);
    await prefs(other, 'en', 'light');
    await mockSupabase(other, options({ gyms: coachGym('captain') }));
    await other.goto(WEEK);
    await expect(other.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await expect(other.getByTestId('coach-week-page')).toHaveCount(0);
  });

  test('a normal gym still shows Members, not Clients, and no coaching card in Settings', async ({ page }) => {
    await open(page, { path: CLIENTS });
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await expect(page.getByTestId('coach-clients-page')).toHaveCount(0);
    await page.goto(`/g/${GYM}/settings`);
    await expect(page.getByRole('heading', { name: en('set.historyTitle') })).toBeVisible();
    await expect(page.getByTestId('coach-close')).toHaveCount(0);
  });
});

test.describe('coach: accessibility', () => {
  for (const lang of ['en', 'ar'] as const) {
    test(`Clients and This week have no axe violations (${lang})`, async ({ page }) => {
      await open(page, { ...options({ coaching: { requests: [REQ1, REQ2], link: { created_at: iso(Date.now() - DAY) } } }), path: CLIENTS, lang });
      await expect(page.getByTestId('coach-clients')).toBeVisible();
      const scan = async () => {
        const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
        expect(result.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(', ')}`)).toEqual([]);
      };
      await scan();
      expect(await noSideScroll(page)).toBe(true);
      // The link card with the code on screen, and the decline dialog.
      await page.getByTestId('coach-link-new').click();
      await scan();
      await page.getByTestId('coach-new-confirm').click();
      await expect(page.getByTestId('coach-link-url')).toBeVisible();
      await scan();
      await page.getByTestId('coach-link-done').click();
      await page.getByTestId('coach-req-decline').first().click();
      await scan();
      await page.keyboard.press('Escape');
      await page.goto(WEEK);
      await expect(page.getByTestId('coach-missed')).toBeVisible();
      await scan();
      expect(await noSideScroll(page)).toBe(true);
    });
  }
});
