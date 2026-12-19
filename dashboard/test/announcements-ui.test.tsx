/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import { AnnouncementsPage } from '../src/desk-owner/AnnouncementsPage';
import type { AnnounceReach, AnnouncementItem, AnnouncementsPage as Page, DeskOwnerRepository } from '../src/desk-owner/api';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-15T12:00:00Z');
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const REACH: AnnounceReach = { all: 12, running: 8, ended: 2, linked: 9, withPush: 5, timeZone: 'Africa/Cairo' };

let counter = 0;
const item = (over: Partial<AnnouncementItem> = {}): AnnouncementItem => {
  counter++;
  const createdAt = over.createdAt ?? new Date(NOW.getTime() - 3 * 24 * 3_600_000 - counter * 1000);
  return {
    id: `0b1c2d3e-4f50-4a6b-8c7d-${String(counter).padStart(12, '0')}`,
    title: `News ${counter}`,
    body: 'Back on Saturday',
    audience: 'all',
    recipients: 12,
    createdAt,
    cursor: createdAt.toISOString(),
    push: { state: 'none', sent: null, failed: null },
    ...over,
  };
};
const page = (items: AnnouncementItem[], more = false): Page => ({ items, more });

interface Over {
  test?: (...args: never[]) => unknown;
  reach?: () => unknown;
  announce?: (...args: never[]) => unknown;
  list?: (...args: never[]) => unknown;
}
function fake(over: Over = {}) {
  const announceReach = vi.fn(over.reach ?? (() => Promise.resolve(ok(REACH))));
  const announce = vi.fn(over.announce ?? (() => Promise.resolve(ok({ ok: true, id: 'x', recipients: 12, createdAt: NOW }))));
  const announcementsList = vi.fn(over.list ?? (() => Promise.resolve(ok(page([item(), item()])))));
  const testAnnouncement = vi.fn(over.test ?? (() => Promise.resolve(ok({ ok: true, devices: 2, sent: 2 }))));
  return { announceReach, announce, announcementsList, testAnnouncement } as unknown as DeskOwnerRepository & { announceReach: ReturnType<typeof vi.fn>; announce: ReturnType<typeof vi.fn>; announcementsList: ReturnType<typeof vi.fn>; testAnnouncement: ReturnType<typeof vi.fn> };
}

let host: HTMLElement;
beforeEach(() => {
  counter = 0;
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
  vi.setSystemTime(NOW);
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.useRealTimers();
  vi.restoreAllMocks();
});
const flush = () => act(async () => { await Promise.resolve(); });
async function settle() {
  for (let i = 0; i < 6; i++) await flush();
}
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const all = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
async function click(el: Element | null) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
async function type(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLInputElement | HTMLTextAreaElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await settle();
}
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];
const view = (repo: DeskOwnerRepository, online = true) => <AnnouncementsPage gym={owner} desk={repo} online={online} />;
const fill = async () => {
  await type('[data-testid=ann-title]', 'Closed Friday');
  await type('[data-testid=ann-body]', 'AC repair.\nBack Saturday.');
};
const sendBtn = () => q('[data-testid=ann-send]') as HTMLButtonElement;

describe('Announcements page', () => {
  it('shows loading, then the form with the counts, the preview and the sent list', async () => {
    await mount(view(fake({ reach: () => new Promise(() => undefined) })));
    expect(q('[aria-busy=true]')).not.toBeNull();
    const repo = fake();
    await mount(view(repo));
    expect(repo.announceReach).toHaveBeenCalledWith(GYM_ID);
    expect(repo.announcementsList).toHaveBeenCalledWith(GYM_ID);
    expect(q('h1')?.textContent).toBe(en('nav.announcements'));
    expect(q('[data-testid=ann-aud-all]')?.parentElement?.textContent).toBe('All members · 12');
    expect(q('[data-testid=ann-aud-running]')?.parentElement?.textContent).toBe('Subscription running · 8');
    expect(q('[data-testid=ann-aud-ended]')?.parentElement?.textContent).toBe('Ended in the last 30 days · 2');
    expect((q('[data-testid=ann-aud-all]') as HTMLInputElement).checked).toBe(true);
    expect(q('[data-testid=ann-reach]')?.textContent).toContain('(12 members)');
    expect(q('[data-testid=ann-reach]')?.textContent).toContain('5 of all members have notifications on.');
    expect(all('[data-testid^=ann-item-]')).toHaveLength(2);
    expect(q('[data-testid=ann-preview]')?.textContent).toContain(en('ann.previewEmpty'));
    expect(sendBtn().disabled).toBe(true);
  });

  it('counts in code points, shows the preview as the server will keep it, and cuts it at the first line', async () => {
    await mount(view(fake()));
    await type('[data-testid=ann-title]', `  Closed ${String.fromCharCode(0x202e)}Friday  `);
    await type('[data-testid=ann-body]', 'AC repair.\n\n\n\nBack Saturday.');
    expect(q('[data-testid=ann-preview-title]')?.textContent).toBe('Closed Friday');
    expect(q('[data-testid=ann-preview-body]')?.textContent).toBe('AC repair.…');
    expect(q('[data-testid=ann-title-count]')?.textContent).toBe(`${'  Closed \u202EFriday  '.length - 0 > 0 ? Array.from(`  Closed ${String.fromCharCode(0x202e)}Friday  `).length : 0} of 60`);
    expect(q('[data-testid=ann-body-count]')?.textContent).toBe('28 of 500');
    expect(sendBtn().disabled).toBe(false);
  });

  it('shows a title or message that is too long as an error and does not allow sending', async () => {
    await mount(view(fake()));
    await type('[data-testid=ann-title]', 'x'.repeat(61));
    await type('[data-testid=ann-body]', 'Body');
    expect(q('[data-testid=ann-title-count]')?.textContent).toContain('1 to 60');
    expect(q('[data-testid=ann-title]')?.getAttribute('aria-invalid')).toBe('true');
    expect(sendBtn().disabled).toBe(true);
    await type('[data-testid=ann-title]', 'Fine');
    await type('[data-testid=ann-body]', 'y'.repeat(501));
    expect(q('[data-testid=ann-body-count]')?.textContent).toContain('1 to 500');
    expect(sendBtn().disabled).toBe(true);
  });

  it('asks first with the count, can be cancelled, and then sends the text as written', async () => {
    const repo = fake();
    await mount(view(repo));
    await fill();
    await click(q('[data-testid=ann-aud-running]'));
    await click(sendBtn());
    expect(q('[role=dialog]')?.textContent).toContain('Send to 8 members?');
    expect(q('[role=dialog]')?.textContent).toContain(en('ann.confirmBody'));
    await click(q('[data-testid=ann-cancel]'));
    expect(q('[role=dialog]')).toBeNull();
    expect(repo.announce).not.toHaveBeenCalled();
    await click(sendBtn());
    await click(q('[data-testid=ann-confirm]'));
    expect(repo.announce).toHaveBeenCalledTimes(1);
    expect(repo.announce).toHaveBeenCalledWith(GYM_ID, 'Closed Friday', 'AC repair.\nBack Saturday.', 'running');
    expect(q('[data-testid=ann-sent]')?.textContent).toBe('Sent to 12 members.');
    expect((q('[data-testid=ann-title]') as HTMLInputElement).value).toBe('');
    expect((q('[data-testid=ann-body]') as HTMLTextAreaElement).value).toBe('');
    // the list and the counts are fetched again
    expect(repo.announcementsList).toHaveBeenCalledTimes(2);
    expect(repo.announceReach).toHaveBeenCalledTimes(2);
  });

  it('Escape closes the confirmation without sending', async () => {
    const repo = fake();
    await mount(view(repo));
    await fill();
    await click(sendBtn());
    await act(() => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); });
    expect(q('[role=dialog]')).toBeNull();
    expect(repo.announce).not.toHaveBeenCalled();
  });

  it('too_many says when the owner can send again, in the gym\'s zone, and blocks the button', async () => {
    const repo = fake({ announce: () => Promise.resolve(ok({ ok: false, error: 'too_many', retryAt: new Date(`${new Date().getUTCFullYear() + 1}-12-16T07:30:00Z`) })) });
    await mount(view(repo));
    await fill();
    await click(sendBtn());
    await click(q('[data-testid=ann-confirm]'));
    // 07:30 UTC is 09:30 in Cairo (UTC+2 in December)
    expect(q('[data-testid=ann-error]')?.textContent).toContain('You can send again at 9:30');
    expect((q('[data-testid=ann-title]') as HTMLInputElement).value).toBe('Closed Friday');
    expect(sendBtn().disabled).toBe(true);
    await type('[data-testid=ann-title]', 'Closed Friday!');
    expect(q('[data-testid=ann-limit]')?.textContent).toContain('9:30');
    expect(sendBtn().disabled).toBe(true);
  });

  it('knows the limit from the list: five sent in the last 24 hours block sending until the fifth is a day old', async () => {
    const at = (iso: string) => item({ createdAt: new Date(iso) });
    const recent = [at('2026-12-15T11:00:00Z'), at('2026-12-15T10:00:00Z'), at('2026-12-15T09:00:00Z'), at('2026-12-15T08:00:00Z'), at('2026-12-15T05:00:00Z')];
    await mount(view(fake({ list: () => Promise.resolve(ok(page(recent))) })));
    await fill();
    expect(sendBtn().disabled).toBe(true);
    // fifth newest sent 05:00 UTC, again at 05:00 UTC the next day = 07:00 in Cairo
    expect(q('[data-testid=ann-limit]')?.textContent).toContain('7:00');
    // four in the window and an older fifth: the owner can send
    const old = [at('2026-12-15T11:00:00Z'), at('2026-12-15T10:00:00Z'), at('2026-12-15T09:00:00Z'), at('2026-12-15T08:00:00Z'), at('2026-12-14T05:00:00Z')];
    await mount(view(fake({ list: () => Promise.resolve(ok(page(old))) })));
    await fill();
    expect(sendBtn().disabled).toBe(false);
    // two sent is nowhere near the limit any more
    await mount(view(fake({ list: () => Promise.resolve(ok(page(recent.slice(0, 2)))) })));
    await fill();
    expect(sendBtn().disabled).toBe(false);
    expect(q('[data-testid=ann-limit]')).toBeNull();
  });

  it('says why nothing can be sent to an empty group', async () => {
    await mount(view(fake({ reach: () => Promise.resolve(ok({ ...REACH, ended: 0 })) })));
    await fill();
    await click(q('[data-testid=ann-aud-ended]'));
    expect(q('[data-testid=ann-noone]')?.textContent).toBe(en('ann.noOne'));
    expect(sendBtn().disabled).toBe(true);
  });

  it('shows what the server refused with, and what went wrong', async () => {
    const cases: [unknown, string][] = [
      [ok({ ok: false, error: 'no_recipients' }), en('ann.errNoRecipients')],
      [ok({ ok: false, error: 'too_many_recipients' }), en('ann.errTooManyRecipients')],
      [ok({ ok: false, error: 'invalid_text', field: 'title' }), 'The title needs 1 to 60 characters.'],
      [failed({ kind: 'offline' }), en('ann.errOffline')],
      [failed({ kind: 'forbidden' }), en('ann.errForbidden')],
      [failed({ kind: 'server' }), en('ann.errServer')],
    ];
    for (const [answer, text] of cases) {
      const repo = fake({ announce: () => Promise.resolve(answer) });
      await mount(view(repo));
      await fill();
      await click(sendBtn());
      await click(q('[data-testid=ann-confirm]'));
      expect(q('[data-testid=ann-error]')?.textContent, text).toBe(text);
      expect(q('[role=dialog]')).toBeNull();
      // nothing is cleared on a failure
      expect((q('[data-testid=ann-title]') as HTMLInputElement).value).toBe('Closed Friday');
    }
  });

  it('offline: the button is off and says why', async () => {
    const repo = fake();
    await mount(view(repo, false));
    await fill();
    expect(sendBtn().disabled).toBe(true);
    expect(host.textContent).toContain(en('ann.offlineHint'));
  });

  it('the sent list shows the date, the audience, the recipients and the push state; text is never markup', async () => {
    const rows = [
      item({ title: '<img src=x onerror=alert(1)>', body: '<script>alert(1)</script>\nline two', audience: 'ended', recipients: 2, push: { state: 'sent', sent: 5, failed: 1 } }),
      item({ push: { state: 'sending', sent: null, failed: null } }),
      item({ push: { state: 'failed', sent: null, failed: null } }),
    ];
    await mount(view(fake({ list: () => Promise.resolve(ok(page(rows))) })));
    expect(q('img')).toBeNull();
    expect(q('script')).toBeNull();
    const first = all('[data-testid^=ann-item-]')[0];
    expect(first?.textContent).toContain('<img src=x onerror=alert(1)>');
    expect(first?.textContent).toContain('Ended in the last 30 days');
    expect(first?.textContent).toContain('2 members');
    expect(first?.textContent).toContain('Sent to 5 phones');
    expect(first?.textContent).toMatch(/Dec \d+, 2026/);
    expect(all('[data-testid^=ann-item-]')[1]?.textContent).toContain(en('ann.push.sending'));
    expect(all('[data-testid^=ann-item-]')[2]?.textContent).toContain(en('ann.push.failed'));
  });

  it('More asks for the next page from the last item and adds it', async () => {
    const first = [item(), item()];
    const second = [item(), item()];
    const list = vi.fn()
      .mockResolvedValueOnce(ok(page(first, true)))
      .mockResolvedValueOnce(ok(page(second, false)));
    const repo = fake({ list });
    await mount(view(repo));
    expect(all('[data-testid^=ann-item-]')).toHaveLength(2);
    await click(q('[data-testid=ann-more]'));
    expect(list).toHaveBeenLastCalledWith(GYM_ID, { cursor: first[1]?.cursor, id: first[1]?.id });
    expect(all('[data-testid^=ann-item-]')).toHaveLength(4);
    expect(q('[data-testid=ann-more]')).toBeNull();
  });

  it('a failed More keeps the list and says so', async () => {
    const list = vi.fn().mockResolvedValueOnce(ok(page([item()], true))).mockResolvedValueOnce(failed({ kind: 'server' }));
    await mount(view(fake({ list })));
    await click(q('[data-testid=ann-more]'));
    expect(all('[data-testid^=ann-item-]')).toHaveLength(1);
    expect(host.textContent).toContain(en('ann.moreFailed'));
    expect(q('[data-testid=ann-more]')).not.toBeNull();
  });

  it('the empty list says so', async () => {
    await mount(view(fake({ list: () => Promise.resolve(ok(page([]))) })));
    expect(q('[data-testid=ann-empty]')?.textContent).toContain(en('ann.empty.title'));
  });

  it('a list error has a retry that asks again, and the form still works', async () => {
    let n = 0;
    const repo = fake({ list: () => Promise.resolve(n++ === 0 ? failed({ kind: 'server' }) : ok(page([item()]))) });
    await mount(view(repo));
    expect(q('[data-testid=ann-form]')).not.toBeNull();
    expect(q('[data-testid=ann-items]')).toBeNull();
    await click(all('button').find((b) => b.textContent === en('state.retry')) ?? null);
    expect(all('[data-testid^=ann-item-]')).toHaveLength(1);
  });

  it('a reach error replaces the page with a retry', async () => {
    let n = 0;
    const repo = fake({ reach: () => Promise.resolve(n++ === 0 ? failed({ kind: 'server' }) : ok(REACH)) });
    await mount(view(repo));
    expect(q('[data-testid=ann-form]')).toBeNull();
    await click(all('button').find((b) => b.textContent === en('state.retry')) ?? null);
    expect(q('[data-testid=ann-form]')).not.toBeNull();
  });

  it('a server without the functions says the page is not set up', async () => {
    await mount(view(fake({ reach: () => Promise.resolve(failed({ kind: 'server', reason: 'not_deployed' })) })));
    expect(q('[data-testid=ann-not-deployed]')?.textContent).toContain(en('ann.notDeployedTitle'));
  });

  it('renders in Arabic with the gym name isolated', async () => {
    await mount(view(fake()), 'ar');
    expect(q('h1')?.textContent).toBe(messageTables.ar['ann.title']);
    expect(q('[data-testid=ann-aud-all]')?.parentElement?.textContent).toBe('كل الأعضاء · 12');
    expect(q('[data-testid=ann-sub] bdi')?.textContent).toBe('Power Gym');
  });

  describe('the test send', () => {
    const testBtn = () => q('[data-testid=ann-test]') as HTMLButtonElement;
    const result = () => q('[data-testid=ann-test-live]')?.textContent ?? '';

    it('needs a valid title and message, and is offline-safe', async () => {
      await mount(view(fake()));
      expect(testBtn().textContent).toBe(en('ann.test'));
      expect(testBtn().disabled).toBe(true);
      await type('[data-testid=ann-title]', 'Closed');
      expect(testBtn().disabled).toBe(true);
      await fill();
      expect(testBtn().disabled).toBe(false);
      await type('[data-testid=ann-body]', 'y'.repeat(501));
      expect(testBtn().disabled).toBe(true);
      await mount(view(fake(), false));
      await fill();
      expect(testBtn().disabled).toBe(true);
    });

    it('sends the written text to the owner\'s phone, says how many devices, and is not an announcement', async () => {
      const repo = fake();
      await mount(view(repo));
      await fill();
      await click(testBtn());
      expect(repo.testAnnouncement).toHaveBeenCalledWith(GYM_ID, 'Closed Friday', 'AC repair.\nBack Saturday.');
      expect(repo.announce).not.toHaveBeenCalled();
      expect(result()).toContain('devices: 2');
      expect(q('[data-testid=ann-test-ok]')).not.toBeNull();
      // the form and the announcement notice are untouched
      expect((q('[data-testid=ann-title]') as HTMLInputElement).value).toBe('Closed Friday');
      expect(q('[data-testid=ann-sent]')).toBeNull();
      // changing the text clears the old result
      await type('[data-testid=ann-title]', 'Closed Saturday');
      expect(q('[data-testid=ann-test-ok]')).toBeNull();
    });

    it('does not use the daily limit: it works while sending is blocked', async () => {
      const at = (iso: string) => item({ createdAt: new Date(iso) });
      const recent = ['11', '10', '09', '08', '06'].map((h) => at(`2026-12-15T${h}:00:00Z`));
      const repo = fake({ list: () => Promise.resolve(ok(page(recent))) });
      await mount(view(repo));
      await fill();
      expect(sendBtn().disabled).toBe(true);
      expect(testBtn().disabled).toBe(false);
      await click(testBtn());
      expect(repo.testAnnouncement).toHaveBeenCalledTimes(1);
    });

    it('is disabled while it is going, then shows each refusal as text', async () => {
      let release: (value: unknown) => void = () => undefined;
      const repo = fake({ test: () => new Promise((r) => { release = r; }) });
      await mount(view(repo));
      await fill();
      await click(testBtn());
      expect(testBtn().disabled).toBe(true);
      expect(testBtn().textContent).toBe(en('ann.testing'));
      await act(() => { release(ok({ ok: true, devices: 1, sent: 1 })); });
      await settle();
      expect(testBtn().disabled).toBe(false);

      const cases: [unknown, string][] = [
        [ok({ ok: false, error: 'no_devices' }), en('ann.testNoDevices')],
        [ok({ ok: false, error: 'push_off' }), en('ann.testError')],
        [ok({ ok: false, error: 'invalid' }), en('ann.testError')],
        [ok({ ok: false, error: 'forbidden' }), en('ann.errForbidden')],
        [failed({ kind: 'offline' }), en('ann.testError')],
      ];
      for (const [answer, text] of cases) {
        const r = fake({ test: () => Promise.resolve(answer) });
        await mount(view(r));
        await fill();
        await click(testBtn());
        expect(result()).toBe(text);
        expect(q('[data-testid=ann-test-error]')).not.toBeNull();
      }
    });

    it('says when to try again, in the gym\'s zone', async () => {
      const repo = fake({ test: () => Promise.resolve(ok({ ok: false, error: 'throttled', retryAt: new Date('2026-12-15T13:30:00Z') })) });
      await mount(view(repo));
      await fill();
      await click(testBtn());
      expect(result()).toContain('3:30');
    });

    it('speaks Arabic', async () => {
      await mount(view(fake()), 'ar');
      await fill();
      await click(testBtn());
      expect(result()).toBe(messageTables.ar['ann.testOk'].replace('{n}', '2'));
      expect(messageTables.ar['ann.testOk']).toContain('اتبعتت لموبايلك');
    });
  });
});
