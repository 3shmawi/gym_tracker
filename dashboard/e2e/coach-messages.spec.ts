import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeMember, type FakeThreadMessage, type Mock, type MockOptions } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { open } from './fixtures/members';

// Messages on the coach's web (migration 0060, C3b): the Clients list shows "2 new messages", the client page has a
// Messages tab with the thread, a composer, Seen, delete and mute. The RPCs are faked in e2e/fixtures/supabase.ts
// with an in-memory thread (a send, a delete, a mute and a read change it).

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const GYM = GYM_A.id;
const CLIENTS = `/g/${GYM}/members`;
const DAY = 86_400_000;
const uid = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const mid = (n: number) => `bbbbbbbb-0000-4000-8000-${String(n).padStart(12, '0')}`;
const iso = (ms: number) => new Date(ms).toISOString();
const calls = (mock: Mock, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const SHOTS = process.env.E2E_SHOTS_DIR;
const phone = (page: Page) => (page.viewportSize()?.width ?? 1280) <= 720;

function client(n: number, name: string, over: Partial<FakeMember> = {}): FakeMember {
  const now = Date.now();
  return { id: uid(n), gym_id: GYM, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: iso(now - 60 * DAY), ended_at: null, created_at: iso(now - 61 * DAY), contact_phone: null, shares_solo: false, last_workout_at: iso(now - DAY), has_plan: true, ...over };
}
const members = (): FakeMember[] => [{ ...client(1, 'Coach Owner'), role: 'owner', can_edit_plan: true }, client(2, 'Mona Ali'), client(3, 'Ahmed Hassan')];

const line = (n: number, sender: 'coach' | 'client', body: string, ago: number, over: Partial<FakeThreadMessage> = {}): FakeThreadMessage => ({ id: mid(n), membership_id: uid(2), sender, body, deleted: false, created_at: iso(Date.now() - ago), client_id: sender === 'coach' ? uid(500 + n) : null, ...over });
// The coach answered once, an hour before the two lines Mona wrote after that.
const thread = (): FakeThreadMessage[] => [
  line(1, 'client', 'Hi coach, can I swap Thursday and Friday?', 5 * 3_600_000),
  line(2, 'coach', 'Sure, Friday is fine.', 4 * 3_600_000),
  line(3, 'client', 'Thanks! Also my knee hurts after squats.', 3_000_000),
  line(4, 'client', '<img src=x onerror=alert(1)> https://example.com/x', 2_000_000),
];

const coachGym = [{ ...GYM_A, name: 'Coach Space', role: 'owner' as const, kind: 'coach' as const }];
const options = (over: MockOptions = {}): MockOptions => ({ gyms: coachGym, members: members(), invites: [], coaching: { messages: thread(), coachReadAt: { [uid(2)]: iso(Date.now() - 3 * 3_600_000) } }, ...over });

for (const lang of ['en', 'ar'] as const) {
  const t = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg(lang, key, values);
  test.describe(`coach messages (${lang})`, () => {
    test('the coach reads the thread, replies, sees Seen, deletes, mutes and unmutes', async ({ page }) => {
      const mock = await open(page, { ...options(), path: CLIENTS, lang });

      // Clients: Mona has two new messages and her row opens the Messages tab.
      const badge = page.getByTestId('client-unread');
      await expect(badge).toHaveCount(1);
      await expect(badge).toHaveText(lang === 'en' ? '2 new messages' : 'رسالتين جديدتين');
      if (SHOTS && lang === 'en') await page.screenshot({ path: `${SHOTS}/clients-en-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
      await page.getByRole('link', { name: /Mona Ali/ }).click();
      await expect(page).toHaveURL(new RegExp(`/g/${GYM}/members/${uid(2)}/messages$`));
      await expect(page.getByTestId('member-tab-messages')).toHaveAttribute('aria-current', 'page');

      // The thread: oldest first, mine labelled "You", hostile text shown as text.
      const list = page.getByRole('list', { name: t('coach.msg.listLabel', { name: 'Mona Ali' }) });
      await expect(list.getByTestId('msg')).toHaveCount(4);
      await expect(list.getByTestId('msg-text').first()).toHaveText('Hi coach, can I swap Thursday and Friday?');
      await expect(list.getByTestId('msg').nth(1).locator('.msg-from')).toHaveText(t('coach.msg.you'));
      await expect(list.getByTestId('msg-text').nth(3)).toHaveText('<img src=x onerror=alert(1)> https://example.com/x');
      await expect(list.locator('img, a')).toHaveCount(0);
      // Opening the thread marked it read.
      await expect.poll(() => calls(mock, 'mark_thread_read').length).toBeGreaterThan(0);
      expect(calls(mock, 'mark_thread_read')[0]?.body).toEqual({ p_membership: uid(2) });

      // Reply: Ctrl+Enter sends; it shows as sent and the box is empty.
      const box = page.getByLabel(t('coach.msg.composeLabel', { name: 'Mona Ali' }));
      await box.fill('Rest the knee, skip squats today.');
      await box.press('Enter');
      // Enter alone is a new line: nothing was sent.
      await expect(box).toHaveValue('Rest the knee, skip squats today.\n');
      expect(calls(mock, 'send_coach_message')).toHaveLength(0);
      await box.fill('Rest the knee, skip squats today.');
      await box.press('Control+Enter');
      await expect(list.getByTestId('msg-text').last()).toHaveText('Rest the knee, skip squats today.');
      await expect(page.getByTestId('msg-pending')).toHaveCount(0);
      await expect(box).toHaveValue('');
      expect(calls(mock, 'send_coach_message')).toHaveLength(1);
      expect(calls(mock, 'send_coach_message')[0]?.body).toMatchObject({ p_membership: uid(2), p_body: 'Rest the knee, skip squats today.' });
      expect(mock.coach.thread.messages.at(-1)?.body).toBe('Rest the knee, skip squats today.');

      // The client reads it (the fixture), and the next load shows Seen under my newest message.
      mock.coach.thread.clientReadAt[uid(2)] = iso(Date.now() + 60_000);
      await page.reload();
      await expect(list.getByTestId('msg')).toHaveCount(5);
      await expect(list.getByTestId('msg').last().getByTestId('msg-seen')).toHaveText(t('coach.msg.seen'));
      await expect(list.getByTestId('msg-seen')).toHaveCount(1);
      if (SHOTS) await page.screenshot({ path: `${SHOTS}/thread-${lang}-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });

      // Delete my newest message: a confirm first, then "Message deleted".
      await list.getByTestId('msg').last().getByTestId('msg-delete').click();
      const dialog = page.getByRole('dialog');
      await expect(dialog).toContainText(t('coach.msg.deleteTitle'));
      await dialog.getByRole('button', { name: t('name.cancel') }).click();
      expect(calls(mock, 'delete_my_message')).toHaveLength(0);
      await list.getByTestId('msg').last().getByTestId('msg-delete').click();
      await page.getByRole('dialog').locator('.danger').click();
      await expect(list.getByTestId('msg-deleted')).toHaveText(t('coach.msg.deleted'));
      expect(calls(mock, 'delete_my_message')[0]?.body).toEqual({ p_message: mock.coach.thread.messages.at(-1)?.id });

      // Mute asks first, shows the badge, and Unmute needs no question.
      await page.getByTestId('msg-mute').click();
      await expect(page.getByRole('dialog')).toContainText(t('coach.msg.muteBody', { name: 'Mona Ali' }));
      await page.getByRole('dialog').locator('.danger').click();
      await expect(page.getByTestId('msg-muted')).toHaveText(t('coach.msg.muted'));
      expect(calls(mock, 'set_thread_muted')[0]?.body).toEqual({ p_membership: uid(2), p_muted: true });
      await page.getByTestId('msg-unmute').click();
      await expect(page.getByTestId('msg-muted')).toHaveCount(0);
      expect(calls(mock, 'set_thread_muted')[1]?.body).toEqual({ p_membership: uid(2), p_muted: false });
      expect(await noSideScroll(page)).toBe(true);
    });

    test('a failed send says Not sent and the retry keeps the same client id', async ({ page }) => {
      const mock = await open(page, { ...options(), path: `/g/${GYM}/members/${uid(2)}/messages`, lang });
      await expect(page.getByTestId('msg')).toHaveCount(4);
      let first = true;
      await page.route('**/rest/v1/rpc/send_coach_message', async (route) => {
        if (first) {
          first = false;
          await route.fulfill({ status: 500, contentType: 'application/json', headers: { 'access-control-allow-origin': '*' }, body: JSON.stringify({ code: 'XX000', message: 'boom' }) });
          return;
        }
        await route.fallback();
      });
      await page.getByLabel(t('coach.msg.composeLabel', { name: 'Mona Ali' })).fill('Hello again');
      await page.getByTestId('msg-send').click();
      await expect(page.getByTestId('msg-retry')).toContainText(t('coach.msg.notSent'));
      await expect(page.getByTestId('msg-pending').getByTestId('msg-text')).toHaveText('Hello again');
      await page.getByTestId('msg-retry').click();
      await expect(page.getByTestId('msg-pending')).toHaveCount(0);
      await expect(page.getByTestId('msg-text').last()).toHaveText('Hello again');
      expect(mock.coach.thread.messages.filter((m) => m.body === 'Hello again')).toHaveLength(1);
    });

    test('is accessible: Clients, the thread, the dialogs', async ({ page }) => {
      await open(page, { ...options(), path: CLIENTS, lang });
      const scan = async () => {
        const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
        expect(result.violations.map((v) => `${v.id}: ${v.nodes.length}`)).toEqual([]);
      };
      await expect(page.getByTestId('client-unread')).toBeVisible();
      await scan();
      await page.goto(`/g/${GYM}/members/${uid(2)}/messages`);
      await expect(page.getByTestId('msg').first()).toBeVisible();
      await scan();
      await page.getByTestId('msg-mute').click();
      await expect(page.getByRole('dialog')).toBeVisible();
      await scan();
      await page.keyboard.press('Escape');
      await page.getByLabel(t('coach.msg.composeLabel', { name: 'Mona Ali' })).fill('x'.repeat(1950));
      await expect(page.getByTestId('msg-count')).toBeVisible();
      await scan();
    });
  });
}

test.describe('coach messages: states', () => {
  test('a thread that cannot load shows an error with retry', async ({ page }) => {
    await open(page, { ...options({ coaching: { messages: thread(), messagesFail: true } }), path: `/g/${GYM}/members/${uid(2)}/messages` });
    await expect(page.getByRole('button', { name: msg('en', 'state.retry') })).toBeVisible();
    await expect(page.getByTestId('msg-composer')).toHaveCount(0);
  });
  test('an empty thread says so, and a muted one starts muted', async ({ page }) => {
    await open(page, { ...options({ coaching: { messages: [], muted: [uid(2)] } }), path: `/g/${GYM}/members/${uid(2)}/messages` });
    await expect(page.getByTestId('msg-empty')).toContainText(msg('en', 'coach.msg.empty'));
    await expect(page.getByTestId('msg-muted')).toBeVisible();
  });
  test('offline: Send is disabled and says why', async ({ page, context }) => {
    await open(page, { ...options(), path: `/g/${GYM}/members/${uid(2)}/messages` });
    await expect(page.getByTestId('msg')).toHaveCount(4);
    await context.setOffline(true);
    await expect(page.getByTestId('msg-offline')).toHaveText(msg('en', 'coach.msg.offline'));
    await expect(page.getByTestId('msg-send')).toBeDisabled();
    await context.setOffline(false);
    await expect(page.getByTestId('msg-send')).toBeEnabled();
  });
  test('a client of another coach or an unknown thread is not shown', async ({ page }) => {
    await open(page, { ...options(), path: `/g/${GYM}/members/${uid(99)}/messages` });
    await expect(page.getByTestId('msg-composer')).toHaveCount(0);
  });
});
