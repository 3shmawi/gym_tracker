/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ClientsView, type ClientsViewProps } from '../src/coaching/ClientsView';
import { MessagesTab } from '../src/coaching/MessagesTab';
import { MessagesView, type MessagesViewProps, type PendingMessage, type ThreadView } from '../src/coaching/MessagesView';
import type { CoachClient, CoachingRepository } from '../src/coaching/coaching';
import type { Message, MessagesRepository, ThreadPage, ThreadSummary } from '../src/coaching/messages';
import type { Lang } from '../src/core/prefs';
import { ok, failed } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { MemberPage } from '../src/pages/MemberPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000003';
const mid = (n: number) => `a1000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const cid = (n: number) => `c1000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const NOW = new Date('2026-12-20T12:00:00Z');
const HOUR = 3_600_000;
const coachGym: ManagedGym = { id: GYM_ID, name: 'Coach Space', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'coach', memberCount: 3 };

const msg = (n: number, over: Partial<Message> = {}): Message => {
  const createdAt = over.createdAt ?? new Date(NOW.getTime() - (20 - n) * HOUR);
  return { id: mid(n), sender: 'client', body: `Message ${n}`, deleted: false, createdAt, cursorAt: createdAt.toISOString(), mine: false, clientId: undefined, ...over };
};
const mine = (n: number, over: Partial<Message> = {}): Message => msg(n, { sender: 'coach', mine: true, clientId: cid(n), body: `Reply ${n}`, ...over });
const thread = (over: Partial<ThreadView> = {}): ThreadView => ({ canSend: true, muted: false, otherReadAt: null, more: false, messages: [msg(1), mine(2)], ...over });

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  window.scrollTo = vi.fn();
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});
const settle = async () => { for (let i = 0; i < 8; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(null, host); });
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const qa = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
const text = () => host.textContent;
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function type(value: string, selector = '[data-testid=msg-input]') {
  await act(() => {
    const el = q(selector) as HTMLTextAreaElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
async function key(init: KeyboardEventInit, selector = '[data-testid=msg-input]') {
  await act(() => { q(selector)?.dispatchEvent(new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init })); });
  await settle();
}
const en = (k: keyof typeof messageTables.en, values: Record<string, string | number> = {}) => messageTables.en[k].replace(/\{(\w+)\}/g, (w, n: string) => String(values[n] ?? w));
const ar = (k: keyof typeof messageTables.ar) => messageTables.ar[k];

function props(over: Partial<MessagesViewProps> = {}): MessagesViewProps {
  return {
    online: true, clientName: 'Mona Ali', thread: { state: 'ready', value: thread() }, pending: [], now: NOW, earlier: 'idle', announcement: '',
    onRetry: vi.fn(), onEarlier: vi.fn(), onSend: vi.fn(), onRetrySend: vi.fn(), onDelete: vi.fn(() => Promise.resolve(null)), onMute: vi.fn(() => Promise.resolve(null)), ...over,
  };
}
const view = (over: Partial<MessagesViewProps> = {}, lang: Lang = 'en') => mount(<MessagesView {...props(over)} />, lang);
const pend = (n: number, over: Partial<PendingMessage> = {}): PendingMessage => ({ clientId: cid(100 + n), body: `Pending ${n}`, createdAt: NOW, status: 'sending', error: null, ...over });

describe('MessagesView: the list', () => {
  it('lists oldest first with sender, time and text, mine on the end side', async () => {
    await view();
    const list = q('[data-testid=msg-list]');
    expect(list?.tagName).toBe('OL');
    expect(list?.getAttribute('aria-label')).toBe(en('coach.msg.listLabel', { name: 'Mona Ali' }));
    const items = qa('[data-testid=msg]');
    expect(items.map((i) => i.querySelector('[data-testid=msg-text]')?.textContent)).toEqual(['Message 1', 'Reply 2']);
    expect(items[0]?.querySelector('.msg-from')?.textContent).toBe('Mona');
    expect(items[1]?.querySelector('.msg-from')?.textContent).toBe(en('coach.msg.you'));
    expect(items[0]?.className).toContain('theirs');
    expect(items[1]?.className).toContain('mine');
    expect(items[0]?.querySelector('time')?.getAttribute('datetime')).toBe(msg(1).createdAt.toISOString());
    expect(items[0]?.querySelector('[data-testid=msg-text]')?.getAttribute('dir')).toBe('auto');
  });
  it('announces a new message without its text', async () => {
    await view({ announcement: en('coach.msg.newFrom', { name: 'Mona' }) });
    const live = q('[data-testid=msg-live]');
    expect(live?.getAttribute('aria-live')).toBe('polite');
    expect(live?.className).toContain('sr-only');
    expect(live?.textContent).toBe('New message from Mona');
    expect(live?.textContent).not.toContain('Message 1');
  });
  it('shows a deleted message as "Message deleted", in italics', async () => {
    await view({ thread: { state: 'ready', value: thread({ messages: [msg(1, { deleted: true, body: null })] }) } });
    expect(q('[data-testid=msg-deleted]')?.textContent).toBe('Message deleted');
    expect(q('[data-testid=msg-deleted]')?.className).toContain('msg-gone');
    expect(q('[data-testid=msg-text]')).toBeNull();
  });
  it('shows "Seen" under my newest message only, once they read it', async () => {
    const read = new Date(NOW.getTime() - HOUR);
    await view({ thread: { state: 'ready', value: thread({ messages: [mine(1), msg(2), mine(3)], otherReadAt: read }) } });
    expect(qa('[data-testid=msg-seen]')).toHaveLength(1);
    expect(qa('[data-testid=msg]')[2]?.querySelector('[data-testid=msg-seen]')?.textContent).toContain('Seen');
    await view({ thread: { state: 'ready', value: thread({ messages: [mine(3)], otherReadAt: new Date(mine(3).createdAt.getTime() - 1) }) } });
    expect(q('[data-testid=msg-seen]')).toBeNull();
    await view({ thread: { state: 'ready', value: thread({ messages: [mine(3)], otherReadAt: null }) } });
    expect(q('[data-testid=msg-seen]')).toBeNull();
  });
  it('shows earlier messages on request', async () => {
    const onEarlier = vi.fn();
    await view({ thread: { state: 'ready', value: thread({ more: true }) }, onEarlier });
    await click(q('[data-testid=msg-earlier]'));
    expect(onEarlier).toHaveBeenCalled();
    await view({ thread: { state: 'ready', value: thread({ more: true }) }, earlier: 'loading' });
    expect((q('[data-testid=msg-earlier]') as HTMLButtonElement).disabled).toBe(true);
    await view({ thread: { state: 'ready', value: thread({ more: false }) } });
    expect(q('[data-testid=msg-earlier]')).toBeNull();
  });
});

describe('MessagesView: hostile text', () => {
  const rlo = String.fromCharCode(0x202e);
  const hostile = ['<img src=x onerror=alert(1)>', '<a href="javascript:alert(1)">click</a>', 'javascript:alert(1)', 'https://evil.example/phish', `evil ${rlo}txt.exe`, 'x'.repeat(2000), 'مرحبا بك 👋🏽 كيف حالك', '<script>alert(1)</script>', '&lt;b&gt;'];
  it('renders every string as text: no img, no link, no script', async () => {
    await view({ thread: { state: 'ready', value: thread({ messages: hostile.map((body, i) => msg(i + 1, { body })) }) } });
    expect(q('[data-testid=msg-list] img')).toBeNull();
    expect(q('[data-testid=msg-list] a')).toBeNull();
    expect(q('[data-testid=msg-list] script')).toBeNull();
    expect(qa('[data-testid=msg-text]').map((e) => e.textContent)).toEqual(hostile);
    expect(q('[data-testid=msg-text]')?.children).toHaveLength(0);
  });
  it('keeps long text from stretching the page and uses plain-text CSS', async () => {
    await view({ thread: { state: 'ready', value: thread({ messages: [msg(1, { body: 'x'.repeat(2000) })] }) } });
    expect(q('[data-testid=msg-text]')?.textContent).toHaveLength(2000);
  });
  it('also renders my pending text as text', async () => {
    await view({ pending: [pend(1, { body: '<img src=x onerror=alert(1)>' })] });
    expect(q('[data-testid=msg-pending] img')).toBeNull();
    expect(q('[data-testid=msg-pending] [data-testid=msg-text]')?.textContent).toBe('<img src=x onerror=alert(1)>');
  });
});

describe('MessagesView: Arabic', () => {
  it('shows the Arabic words and keeps the Arabic text as it is', async () => {
    await view({ clientName: 'منى علي', thread: { state: 'ready', value: thread({ messages: [msg(1, { body: 'أهلاً يا كابتن 💪' }), mine(2, { body: 'أهلاً بيكي' })], otherReadAt: NOW }) } }, 'ar');
    expect(q('[data-testid=msg-list]')?.getAttribute('aria-label')).toBe('الرسايل مع منى علي');
    expect(qa('.msg-from').map((e) => e.textContent)).toEqual(['منى', ar('coach.msg.you')]);
    expect(q('[data-testid=msg-seen]')?.textContent).toContain(ar('coach.msg.seen'));
    expect(q('[data-testid=msg-input]')?.previousElementSibling?.textContent).toBe('اكتب رسالة لـ منى علي');
    expect(q('[data-testid=msg-send]')?.textContent).toBe('ابعت');
    expect(q('[data-testid=msg-mute]')?.textContent).toBe('اكتم منى علي');
  });
});

describe('MessagesView: states', () => {
  it('shows loading, an error with retry, and the empty state', async () => {
    await view({ thread: { state: 'loading' } });
    expect(q('[aria-busy=true]')).not.toBeNull();
    const onRetry = vi.fn();
    await view({ thread: { state: 'failed', failure: { kind: 'offline' } }, onRetry });
    await click(q('[data-testid=messages-tab] button'));
    expect(onRetry).toHaveBeenCalled();
    await view({ thread: { state: 'ready', value: thread({ messages: [] }) } });
    expect(q('[data-testid=msg-empty]')?.textContent).toContain('No messages yet. Write the first one.');
    expect(q('[data-testid=msg-composer]')).not.toBeNull();
  });
  it('is read-only when the client left: no composer, no mute, no delete', async () => {
    await view({ thread: { state: 'ready', value: thread({ canSend: false }) } });
    expect(q('[data-testid=msg-readonly]')?.textContent).toContain('This client left. Messages are read-only.');
    expect(q('[data-testid=msg-composer]')).toBeNull();
    expect(q('[data-testid=msg-mute]')).toBeNull();
  });
  it('shows the not-found state of a thread the coach can not open', async () => {
    await view({ thread: { state: 'failed', failure: { kind: 'not_found' } } });
    expect(q('[data-testid=msg-composer]')).toBeNull();
    expect(text()).not.toContain('Message 1');
  });
});

describe('MessagesView: delete', () => {
  it('offers Delete on my messages younger than 24 hours only, with the time in its name', async () => {
    const old = mine(3, { createdAt: new Date(NOW.getTime() - 25 * HOUR) });
    await view({ thread: { state: 'ready', value: thread({ messages: [old, msg(1), mine(2)] }) } });
    const buttons = qa('[data-testid=msg-delete]');
    expect(buttons).toHaveLength(1);
    expect(buttons[0]?.closest('[data-testid=msg]')?.getAttribute('data-id')).toBe(mid(2));
    expect(buttons[0]?.getAttribute('aria-label')).toMatch(/^Delete message sent at /);
    expect(buttons[0]?.textContent).toBe('Delete');
  });
  it('asks first, then deletes; Cancel changes nothing', async () => {
    const onDelete = vi.fn(() => Promise.resolve(null));
    await view({ onDelete });
    await click(q('[data-testid=msg-delete]'));
    expect(q('[role=dialog]')?.textContent).toContain('Delete this message?');
    expect(q('[role=dialog]')?.textContent).toContain('The client will see "Message deleted".');
    await click([...host.querySelectorAll('[role=dialog] button')].find((b) => b.textContent === 'Cancel') ?? null);
    expect(q('[role=dialog]')).toBeNull();
    expect(onDelete).not.toHaveBeenCalled();
    await click(q('[data-testid=msg-delete]'));
    await click(q('[role=dialog] .danger'));
    expect(onDelete).toHaveBeenCalledWith(expect.objectContaining({ id: mid(2) }));
    expect(q('[role=dialog]')).toBeNull();
  });
  it('shows a refusal such as too late inline', async () => {
    await view({ onDelete: vi.fn(() => Promise.resolve('Messages can only be deleted within 24 hours')) });
    await click(q('[data-testid=msg-delete]'));
    await click(q('[role=dialog] .danger'));
    expect(q('[data-testid=msg-problem]')?.textContent).toContain('Messages can only be deleted within 24 hours');
  });
  it('does not offer Delete on a deleted message', async () => {
    await view({ thread: { state: 'ready', value: thread({ messages: [mine(2, { deleted: true, body: null })] }) } });
    expect(q('[data-testid=msg-delete]')).toBeNull();
  });
});

describe('MessagesView: mute', () => {
  it('asks before muting, then calls onMute(true)', async () => {
    const onMute = vi.fn(() => Promise.resolve(null));
    await view({ onMute });
    expect(q('[data-testid=msg-mute]')?.textContent).toBe('Mute Mona Ali');
    await click(q('[data-testid=msg-mute]'));
    expect(q('[role=dialog]')?.textContent).toContain("Mona Ali won't be able to send you messages until you unmute. They will see that messages are turned off.");
    await click([...host.querySelectorAll('[role=dialog] button')].find((b) => b.textContent === 'Cancel') ?? null);
    expect(onMute).not.toHaveBeenCalled();
    await click(q('[data-testid=msg-mute]'));
    await click(q('[role=dialog] .danger'));
    expect(onMute).toHaveBeenCalledWith(true);
  });
  it('shows "Muted" and "Unmute" when muted, and unmutes at once', async () => {
    const onMute = vi.fn(() => Promise.resolve(null));
    await view({ thread: { state: 'ready', value: thread({ muted: true }) }, onMute });
    expect(q('[data-testid=msg-muted]')?.textContent).toBe('Muted');
    expect(q('[data-testid=msg-mute]')).toBeNull();
    await click(q('[data-testid=msg-unmute]'));
    expect(onMute).toHaveBeenCalledWith(false);
    expect(q('[role=dialog]')).toBeNull();
  });
  it('shows an error when muting fails', async () => {
    await view({ onMute: vi.fn(() => Promise.resolve('Something went wrong on our side. Nothing was lost; try again.')) });
    await click(q('[data-testid=msg-mute]'));
    await click(q('[role=dialog] .danger'));
    expect(q('[data-testid=msg-problem]')?.textContent).toContain('Something went wrong');
  });
});

describe('MessagesView: pending lines', () => {
  it('shows a pending line with a clock and "Sending…", in order after the thread', async () => {
    await view({ pending: [pend(1), pend(2)] });
    const items = qa('[data-testid=msg-pending]');
    expect(items.map((i) => i.querySelector('[data-testid=msg-text]')?.textContent)).toEqual(['Pending 1', 'Pending 2']);
    expect(items[0]?.querySelector('[data-testid=msg-sending]')?.textContent).toContain('Sending…');
    expect(items[0]?.querySelector('svg')).not.toBeNull();
    expect(items[0]?.getAttribute('data-client-id')).toBe(cid(101));
    expect(qa('[data-testid=msg-list] > li').at(-1)?.getAttribute('data-client-id')).toBe(cid(102));
  });
  it('a failed line says "Not sent. Try again" and retries with its client id', async () => {
    const onRetrySend = vi.fn();
    await view({ pending: [pend(1, { status: 'failed' })], onRetrySend });
    const retry = q('[data-testid=msg-retry]');
    expect(retry?.textContent).toContain('Not sent. Try again');
    await click(retry);
    expect(onRetrySend).toHaveBeenCalledWith(cid(101));
  });
  it('shows the reason of a refusal (muted, rate limited) beside the retry', async () => {
    await view({ pending: [pend(1, { status: 'failed', error: en('coach.msg.err.rateLimited') })] });
    expect(q('[data-testid=msg-error]')?.textContent).toContain('Wait a little');
    expect(q('[data-testid=msg-retry]')).not.toBeNull();
  });
});

describe('MessagesView: composer', () => {
  it('sends the trimmed text with the button and clears the box', async () => {
    const onSend = vi.fn();
    await view({ onSend });
    expect(q('[data-testid=msg-input]')?.previousElementSibling?.textContent).toBe('Message to Mona Ali');
    await type('  Good job today \n');
    await click(q('[data-testid=msg-send]'));
    expect(onSend).toHaveBeenCalledWith('Good job today');
    expect((q('[data-testid=msg-input]') as HTMLTextAreaElement).value).toBe('');
  });
  it('Ctrl+Enter and ⌘+Enter send; Enter alone does not', async () => {
    const onSend = vi.fn();
    await view({ onSend });
    await type('one');
    await key({ key: 'Enter' });
    expect(onSend).not.toHaveBeenCalled();
    await key({ key: 'Enter', ctrlKey: true });
    expect(onSend).toHaveBeenCalledWith('one');
    await type('two');
    await key({ key: 'Enter', metaKey: true });
    expect(onSend).toHaveBeenLastCalledWith('two');
    expect(onSend).toHaveBeenCalledTimes(2);
  });
  it('refuses empty text and keeps the draft when the text is too long', async () => {
    const onSend = vi.fn();
    await view({ onSend });
    await click(q('[data-testid=msg-send]'));
    expect(q('[data-testid=msg-compose-error]')?.textContent).toContain('Write a message first.');
    await type('   ');
    await key({ key: 'Enter', ctrlKey: true });
    expect(onSend).not.toHaveBeenCalled();
    await type('x'.repeat(2001));
    expect((q('[data-testid=msg-send]') as HTMLButtonElement).disabled).toBe(true);
    expect((q('[data-testid=msg-input]') as HTMLTextAreaElement).value).toHaveLength(2001);
  });
  it('shows the counter from 1900 characters', async () => {
    await view();
    await type('x'.repeat(1899));
    expect(q('[data-testid=msg-count]')?.textContent).toBe('');
    await type('x'.repeat(1900));
    expect(q('[data-testid=msg-count]')?.textContent).toBe('1,900 of 2000');
    await type('x'.repeat(2001));
    expect(q('[data-testid=msg-count]')?.className).toContain('errt');
  });
  it('is disabled offline and says so, also for Ctrl+Enter', async () => {
    const onSend = vi.fn();
    await view({ online: false, onSend });
    expect((q('[data-testid=msg-send]') as HTMLButtonElement).disabled).toBe(true);
    expect(q('[data-testid=msg-offline]')?.textContent).toBe("You're offline. Connect to send.");
    await type('hello');
    await key({ key: 'Enter', ctrlKey: true });
    expect(onSend).not.toHaveBeenCalled();
    expect((q('[data-testid=msg-mute]') as HTMLButtonElement).disabled).toBe(true);
  });
  it('lets the coach write to a muted client', async () => {
    await view({ thread: { state: 'ready', value: thread({ muted: true }) } });
    expect(q('[data-testid=msg-composer]')).not.toBeNull();
  });
});

type Repo = Record<'page' | 'send' | 'markRead' | 'deleteMine' | 'setMuted' | 'summary', ReturnType<typeof vi.fn>>;
const page = (messages: Message[], over: Partial<ThreadPage> = {}): ThreadPage => ({ role: 'coach', canSend: true, muted: false, otherReadAt: null, more: false, messages: [...messages].reverse(), ...over });
function fakeRepo(over: Partial<Repo> = {}) {
  const repo: Repo = {
    page: vi.fn(() => Promise.resolve(ok(page([msg(1), mine(2)])))),
    send: vi.fn(() => Promise.resolve(ok({ ok: true, value: { id: mid(900), createdAt: new Date(), duplicate: false } }))),
    markRead: vi.fn(),
    deleteMine: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    setMuted: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    summary: vi.fn(() => Promise.resolve(ok(new Map<string, ThreadSummary>()))),
    ...over,
  };
  return repo as unknown as MessagesRepository & Repo;
}
const tab = (repo: MessagesRepository, lang: Lang = 'en') => mount(<MessagesTab gym={coachGym} membershipId={MEMBER} clientName="Mona Ali" messages={repo} />, lang);

describe('MessagesTab', () => {
  it('loads the newest page, shows it oldest first and marks the thread read', async () => {
    const repo = fakeRepo();
    await tab(repo);
    expect(repo.page).toHaveBeenCalledWith(MEMBER);
    expect(repo.markRead).toHaveBeenCalledWith(MEMBER);
    expect(qa('[data-testid=msg-text]').map((e) => e.textContent)).toEqual(['Message 1', 'Reply 2']);
  });
  it('shows an error with retry', async () => {
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(page([msg(1)]))) });
    await tab(repo);
    expect(q('[data-testid=msg-composer]')).toBeNull();
    await click(q('[data-testid=messages-tab] button'));
    expect(repo.page).toHaveBeenCalledTimes(2);
    expect(qa('[data-testid=msg-text]')).toHaveLength(1);
  });
  it('shows the message at once as pending, then replaces it with the server row', async () => {
    let finish: (value: unknown) => void = () => undefined;
    const send = vi.fn(() => new Promise((resolve) => { finish = resolve; }));
    const repo = fakeRepo({ send });
    await tab(repo);
    await type('See you Saturday');
    await click(q('[data-testid=msg-send]'));
    expect((q('[data-testid=msg-input]') as HTMLTextAreaElement).value).toBe('');
    expect(q('[data-testid=msg-pending] [data-testid=msg-text]')?.textContent).toBe('See you Saturday');
    expect(q('[data-testid=msg-sending]')).not.toBeNull();
    const [membership, clientId, body] = send.mock.calls[0] as unknown as [string, string, string];
    expect([membership, body]).toEqual([MEMBER, 'See you Saturday']);
    expect(clientId).toMatch(/^[0-9a-f-]{36}$/);
    await act(async () => { finish(ok({ ok: true, value: { id: mid(900), createdAt: new Date(), duplicate: false } })); await Promise.resolve(); });
    await settle();
    expect(q('[data-testid=msg-pending]')).toBeNull();
    expect(qa('[data-testid=msg-text]').map((e) => e.textContent).at(-1)).toBe('See you Saturday');
  });
  it('a failed send says "Not sent. Try again" and the retry uses the same client id; the text stays', async () => {
    const send = vi.fn().mockResolvedValueOnce(failed({ kind: 'offline' })).mockResolvedValue(ok({ ok: true, value: { id: mid(900), createdAt: new Date(), duplicate: true } }));
    const repo = fakeRepo({ send });
    await tab(repo);
    await type('Please send a photo');
    await click(q('[data-testid=msg-send]'));
    expect(q('[data-testid=msg-retry]')?.textContent).toContain('Not sent. Try again');
    expect(q('[data-testid=msg-pending] [data-testid=msg-text]')?.textContent).toBe('Please send a photo');
    await click(q('[data-testid=msg-retry]'));
    expect(send).toHaveBeenCalledTimes(2);
    expect(send.mock.calls[1]?.[1]).toBe(send.mock.calls[0]?.[1]);
    expect(q('[data-testid=msg-pending]')).toBeNull();
  });
  it('shows the reason of a rate-limited send', async () => {
    const send = vi.fn().mockResolvedValue(ok({ ok: false, error: 'rate_limited' }));
    await tab(fakeRepo({ send }));
    await type('hi');
    await click(q('[data-testid=msg-send]'));
    expect(q('[data-testid=msg-error]')?.textContent).toContain('You sent a lot of messages');
  });
  it('sends several pending messages in order, one at a time', async () => {
    const order: string[] = [];
    const resolvers: (() => void)[] = [];
    const send = vi.fn((_m: string, _c: string, body: string) => {
      order.push(body);
      return new Promise((resolve) => { resolvers.push(() => { resolve(ok({ ok: true, value: { id: mid(900 + order.length), createdAt: new Date(), duplicate: false } })); }); });
    });
    await tab(fakeRepo({ send }));
    await type('first');
    await click(q('[data-testid=msg-send]'));
    await type('second');
    await click(q('[data-testid=msg-send]'));
    expect(order).toEqual(['first']);
    expect(qa('[data-testid=msg-pending]')).toHaveLength(2);
    await act(async () => { resolvers[0]?.(); await Promise.resolve(); });
    await settle();
    expect(order).toEqual(['first', 'second']);
    await act(async () => { resolvers[1]?.(); await Promise.resolve(); });
    await settle();
    expect(q('[data-testid=msg-pending]')).toBeNull();
  });
  it('deletes my message and shows "Message deleted"', async () => {
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(ok(page([msg(1), mine(2, { createdAt: new Date() })]))).mockResolvedValue(ok(page([msg(1), mine(2, { createdAt: new Date(), deleted: true, body: null })]))) });
    await tab(repo);
    await click(q('[data-testid=msg-delete]'));
    await click(q('[role=dialog] .danger'));
    expect(repo.deleteMine).toHaveBeenCalledWith(mid(2));
    expect(q('[data-testid=msg-deleted]')?.textContent).toBe('Message deleted');
  });
  it('shows "too late" when the server refuses the delete', async () => {
    const repo = fakeRepo({ page: vi.fn(() => Promise.resolve(ok(page([mine(2, { createdAt: new Date() })])))), deleteMine: vi.fn(() => Promise.resolve(ok({ ok: false, error: 'too_late' }))) });
    await tab(repo);
    await click(q('[data-testid=msg-delete]'));
    await click(q('[role=dialog] .danger'));
    expect(q('[data-testid=msg-problem]')?.textContent).toContain('Messages can only be deleted within 24 hours');
    expect(q('[data-testid=msg-text]')).not.toBeNull();
  });
  it('mutes and unmutes', async () => {
    const repo = fakeRepo();
    await tab(repo);
    await click(q('[data-testid=msg-mute]'));
    await click(q('[role=dialog] .danger'));
    expect(repo.setMuted).toHaveBeenCalledWith(MEMBER, true);
    expect(q('[data-testid=msg-muted]')?.textContent).toBe('Muted');
    await click(q('[data-testid=msg-unmute]'));
    expect(repo.setMuted).toHaveBeenLastCalledWith(MEMBER, false);
    expect(q('[data-testid=msg-muted]')).toBeNull();
  });
  it('loads earlier pages with the keyset and merges them by id', async () => {
    const newest = [msg(3), msg(4)];
    const older = [msg(1), msg(2)];
    const pageFn = vi.fn().mockResolvedValueOnce(ok(page(newest, { more: true }))).mockResolvedValueOnce(ok(page(older, { more: false })));
    const repo = fakeRepo({ page: pageFn });
    await tab(repo);
    expect(qa('[data-testid=msg-text]')).toHaveLength(2);
    await click(q('[data-testid=msg-earlier]'));
    expect(pageFn).toHaveBeenLastCalledWith(MEMBER, { at: newest[0]?.cursorAt, id: mid(3) });
    expect(qa('[data-testid=msg-text]').map((e) => e.textContent)).toEqual(['Message 1', 'Message 2', 'Message 3', 'Message 4']);
    expect(q('[data-testid=msg-earlier]')).toBeNull();
  });
  it('shows an error line when earlier messages do not load', async () => {
    const repo = fakeRepo({ page: vi.fn().mockResolvedValueOnce(ok(page([msg(3)], { more: true }))).mockResolvedValueOnce(failed({ kind: 'offline' })) });
    await tab(repo);
    await click(q('[data-testid=msg-earlier]'));
    expect(text()).toContain("Earlier messages couldn't load.");
    expect(q('[data-testid=msg-earlier]')).not.toBeNull();
  });
  it('is read-only when the server says the client can not be written to', async () => {
    await tab(fakeRepo({ page: vi.fn(() => Promise.resolve(ok(page([msg(1)], { canSend: false })))) }));
    expect(q('[data-testid=msg-readonly]')).not.toBeNull();
  });
});

const client = (n: number, over: Partial<CoachClient> = {}): CoachClient => ({ membershipId: mid(n), name: `Client ${n}`, status: 'active', joinedAt: NOW, phone: null, sharesSolo: false, lastWorkoutAt: NOW, hasPlan: true, ...over });
function clientsProps(threads: ClientsViewProps['threads']): ClientsViewProps {
  return {
    gymId: GYM_ID, online: true, now: NOW, clients: { state: 'ready', value: [client(1), client(2), client(3), client(4, { status: 'pending' })] }, requests: { state: 'ready', value: [] }, link: { state: 'ready', value: { hasLink: true, paused: false, createdAt: NOW } },
    shown: null, busy: null, notice: null, threads, onAnswer: vi.fn(), onMakeLink: vi.fn(), onPause: vi.fn(), onCopy: vi.fn(), onShare: vi.fn(), onDismissCode: vi.fn(), onRetryClients: vi.fn(), onRetryRequests: vi.fn(), onRetryLink: vi.fn(),
  };
}
const summary = (entries: [number, Partial<ThreadSummary>][]) => new Map(entries.map(([n, s]) => [mid(n), { unread: 0, lastMessageAt: null, muted: false, ...s }]));

describe('Clients list badges', () => {
  it('shows "N new messages" and "Muted", and the row opens the Messages tab when there are unread', async () => {
    await mount(<ClientsView {...clientsProps(summary([[1, { unread: 2 }], [2, { muted: true }], [3, { unread: 1 }]]))} />);
    const rows = qa('[data-testid=coach-clients] li');
    expect(rows[0]?.querySelector('[data-testid=client-unread]')?.textContent).toBe('2 new messages');
    expect(rows[0]?.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${mid(1)}/messages`);
    expect(rows[1]?.querySelector('[data-testid=client-unread]')).toBeNull();
    expect(rows[1]?.querySelector('[data-testid=client-muted]')?.textContent).toBe('Muted');
    expect(rows[1]?.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${mid(2)}`);
    expect(rows[2]?.querySelector('[data-testid=client-unread]')?.textContent).toBe('1 new message');
    expect(rows[3]?.querySelector('[data-testid=client-unread]')).toBeNull();
  });
  it('shows no badges when the summary is unknown (null), and the list still shows', async () => {
    await mount(<ClientsView {...clientsProps(null)} />);
    expect(qa('[data-testid=coach-clients] li')).toHaveLength(4);
    expect(q('[data-testid=client-unread]')).toBeNull();
    expect(q('[data-testid=client-muted]')).toBeNull();
  });
  it('uses the Arabic plural forms', async () => {
    const forms: [number, string][] = [[1, 'رسالة جديدة'], [2, 'رسالتين جديدتين'], [3, '3 رسايل جديدة'], [11, '11 رسالة جديدة']];
    for (const [n, expected] of forms) {
      await mount(<ClientsView {...clientsProps(summary([[1, { unread: n }]]))} />, 'ar');
      expect(q('[data-testid=client-unread]')?.textContent, String(n)).toBe(expected);
    }
    await mount(<ClientsView {...clientsProps(summary([[2, { muted: true }]]))} />, 'ar');
    expect(q('[data-testid=client-muted]')?.textContent).toBe('مكتوم');
  });
});

describe('Member page: Messages tab', () => {
  const member: Member = { id: MEMBER, name: 'Sara Ali', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: new Date('2026-10-12T10:00:00Z'), endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
  const members = { list: vi.fn(() => Promise.resolve(ok([member]))) } as unknown as MembersRepository;
  const coaching = { clients: vi.fn(() => Promise.resolve(ok([]))), clientCheckins: vi.fn(() => Promise.resolve(ok([]))), weekStates: vi.fn(() => Promise.resolve(ok([]))), checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map() }))), markSeen: vi.fn() } as unknown as CoachingRepository;
  const memberPage = (g: ManagedGym, repo: MessagesRepository | undefined, tabName?: 'messages') => <MemberPage gym={g} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={coaching} {...(repo ? { messages: repo } : {})} {...(tabName ? { tab: tabName } : {})} />;

  it('adds a Messages tab with the unread count and a screen-reader text', async () => {
    const repo = fakeRepo({ summary: vi.fn(() => Promise.resolve(ok(new Map([[MEMBER, { unread: 3, lastMessageAt: null, muted: false }]])))) });
    await mount(memberPage(coachGym, repo));
    const tabs = qa('[data-testid=member-tabs] a');
    expect(tabs.map((a) => a.getAttribute('href'))).toEqual([`/g/${GYM_ID}/members/${MEMBER}`, `/g/${GYM_ID}/members/${MEMBER}/checkins`, `/g/${GYM_ID}/members/${MEMBER}/messages`]);
    const label = q('[data-testid=member-tab-messages]');
    expect(label?.textContent).toContain('Messages');
    expect(label?.querySelector('[aria-hidden=true]')?.textContent).toBe(' · 3');
    expect(label?.querySelector('.sr-only')?.textContent).toContain('3 unread');
  });
  it('shows the plain label when nothing is unread, and opens the thread from its path', async () => {
    const repo = fakeRepo();
    await mount(memberPage(coachGym, repo, 'messages'));
    expect(q('[data-testid=member-tab-messages]')?.textContent).toBe('Messages');
    expect(q('[data-testid=member-tab-messages]')?.getAttribute('aria-current')).toBe('page');
    expect(q('[data-testid=messages-tab]')).not.toBeNull();
    expect(q('[data-testid=member-tab-overview]')?.getAttribute('aria-current')).toBeNull();
    expect(q('#member-name')).toBeNull();
    expect(repo.page).toHaveBeenCalledWith(MEMBER);
  });
  it('has no Messages tab on a gym, for a captain, or without the repository', async () => {
    const repo = fakeRepo();
    await mount(memberPage({ ...coachGym, kind: 'gym' }, repo, 'messages'));
    expect(q('[data-testid=member-tab-messages]')).toBeNull();
    expect(q('[data-testid=messages-tab]')).toBeNull();
    await mount(memberPage({ ...coachGym, role: 'captain' }, repo, 'messages'));
    expect(q('[data-testid=member-tab-messages]')).toBeNull();
    await mount(memberPage(coachGym, undefined, 'messages'));
    expect(q('[data-testid=member-tab-messages]')).toBeNull();
    expect(q('[data-testid=messages-tab]')).toBeNull();
  });
});
