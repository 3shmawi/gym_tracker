import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { BODY_MAX, PREVIEW_MAX, TITLE_MAX, cleanAnnounce, codePoints, previewBody } from '../src/desk-owner/announceText';
import { DeskOwnerRepository, toAnnounceReach, toAnnounceResult, toAnnouncementItem, toAnnouncementsPage, toTestResult } from '../src/desk-owner/api';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';
const AT = '2026-12-15T10:00:00.123456+00:00';
const chr = (n: number) => String.fromCharCode(n);

interface Cases {
  readonly cases: readonly { readonly name: string; readonly input: string; readonly is_title: boolean; readonly expect: string | null }[];
}
const root = resolve(__dirname, '../..');
const fixture = JSON.parse(readFileSync(resolve(root, 'supabase/tests/fixtures/announce_text_cases.json'), 'utf8')) as Cases;

describe('the shared text vectors (supabase/tests/fixtures/announce_text_cases.json)', () => {
  it('has the cases', () => {
    expect(fixture.cases.length).toBeGreaterThan(40);
    expect(new Set(fixture.cases.map((c) => c.name)).size).toBe(fixture.cases.length);
  });
  for (const c of fixture.cases) {
    it(c.name, () => {
      expect(cleanAnnounce(c.input, c.is_title)).toBe(c.expect);
    });
  }
  it('is the same file the pgTAP test embeds', () => {
    const sql = readFileSync(resolve(root, 'supabase/tests/gym_announcements.test.sql'), 'utf8');
    const match = /\$fixture\$\s*([\s\S]*?)\s*\$fixture\$/.exec(sql);
    expect(match).not.toBeNull();
    expect(JSON.parse(match?.[1] ?? '{}')).toEqual(fixture);
  });
  it('keeps raw invisible characters out of the file (they are written as \\u escapes)', () => {
    const text = readFileSync(resolve(root, 'supabase/tests/fixtures/announce_text_cases.json'), 'utf8');
    expect(/[^\x20-\x7e\n]/.test(text)).toBe(false);
  });
});

describe('cleanAnnounce', () => {
  it('removes NUL and every other control character the rules name', () => {
    expect(cleanAnnounce(`a${chr(0)}b`, true)).toBe('ab');
    expect(cleanAnnounce(`a${chr(0x202e)}b${chr(0xfeff)}c`, false)).toBe('abc');
  });
  it('is not fooled by a value that is not text', () => {
    expect(cleanAnnounce(undefined as unknown as string, true)).toBeNull();
    expect(cleanAnnounce(5 as unknown as string, false)).toBeNull();
  });
  it('counts code points, not UTF-16 units', () => {
    const emoji = String.fromCodePoint(0x1f600);
    expect(codePoints(emoji.repeat(3))).toBe(3);
    expect(cleanAnnounce(emoji.repeat(TITLE_MAX), true)).not.toBeNull();
    expect(cleanAnnounce(emoji.repeat(TITLE_MAX + 1), true)).toBeNull();
    expect(cleanAnnounce(emoji.repeat(BODY_MAX), false)).not.toBeNull();
    expect(cleanAnnounce(emoji.repeat(BODY_MAX + 1), false)).toBeNull();
  });
});

describe('previewBody', () => {
  it('shows a short one-line message as it is', () => {
    expect(previewBody('Back on Saturday')).toBe('Back on Saturday');
  });
  it('stops at the first line break and says there is more', () => {
    expect(previewBody('Line one\nLine two')).toBe('Line one…');
  });
  it('cuts a long line at 80 code points with an ellipsis', () => {
    expect(previewBody('a'.repeat(PREVIEW_MAX))).toBe('a'.repeat(PREVIEW_MAX));
    expect(previewBody('a'.repeat(PREVIEW_MAX + 1))).toBe(`${'a'.repeat(PREVIEW_MAX)}…`);
    const emoji = String.fromCodePoint(0x1f600);
    expect(previewBody(emoji.repeat(PREVIEW_MAX + 5))).toBe(`${emoji.repeat(PREVIEW_MAX)}…`);
  });
});

const reach = { all: 12, running: 8, ended: 2, linked: 9, with_push: 5, time_zone: 'Africa/Cairo' };
const item = (over: Record<string, unknown> = {}) => ({
  id: ID, title: 'Closed Friday', body: 'Back on Saturday', audience: 'all', recipients: 12, created_at: AT, push: { state: 'none', sent: null, failed: null }, ...over,
});

describe('parsing the replies', () => {
  it('reads the reach', () => {
    expect(toAnnounceReach(reach)).toEqual({ all: 12, running: 8, ended: 2, linked: 9, withPush: 5, timeZone: 'Africa/Cairo' });
  });
  it('turns a reach of the wrong shape into bad_reply', () => {
    for (const wrong of [null, [], { ...reach, all: -1 }, { ...reach, all: 1.5 }, { ...reach, ended: '2' }, { ...reach, time_zone: '' }, { ...reach, time_zone: 'x y' }, { ...reach, time_zone: 5 }, { all: 1 }]) {
      expect(() => toAnnounceReach(wrong), JSON.stringify(wrong)).toThrow(expect.objectContaining({ message: 'bad_reply' }) as Error);
    }
  });
  it('reads every answer of gym_announce', () => {
    expect(toAnnounceResult({ ok: true, id: ID, recipients: 4, created_at: AT })).toMatchObject({ ok: true, id: ID, recipients: 4 });
    expect(toAnnounceResult({ ok: false, error: 'invalid_text', field: 'body' })).toEqual({ ok: false, error: 'invalid_text', field: 'body' });
    expect(toAnnounceResult({ ok: false, error: 'invalid_audience' })).toEqual({ ok: false, error: 'invalid_audience' });
    expect(toAnnounceResult({ ok: false, error: 'no_recipients' })).toEqual({ ok: false, error: 'no_recipients' });
    expect(toAnnounceResult({ ok: false, error: 'too_many_recipients' })).toEqual({ ok: false, error: 'too_many_recipients' });
    expect(toAnnounceResult({ ok: false, error: 'too_many', retry_at: AT })).toEqual({ ok: false, error: 'too_many', retryAt: new Date(AT) });
  });
  it('turns an answer of the wrong shape into bad_reply', () => {
    const wrong: unknown[] = [
      null, 'ok', { ok: 'yes' }, { ok: true }, { ok: true, id: 'x', recipients: 1, created_at: AT }, { ok: true, id: ID, recipients: -1, created_at: AT },
      { ok: true, id: ID, recipients: 5001, created_at: AT }, { ok: true, id: ID, recipients: 1, created_at: 'tomorrow' },
      { ok: false }, { ok: false, error: 'boom' }, { ok: false, error: 'invalid_text' }, { ok: false, error: 'invalid_text', field: 'x' },
      { ok: false, error: 'too_many' }, { ok: false, error: 'too_many', retry_at: 'soon' },
    ];
    for (const raw of wrong) expect(() => toAnnounceResult(raw), JSON.stringify(raw)).toThrow(expect.objectContaining({ message: 'bad_reply' }) as Error);
  });
  it('reads a page of the list and keeps the server\'s own time for the cursor', () => {
    const page = toAnnouncementsPage({ items: [item(), item({ id: '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d', push: { state: 'sent', sent: 3, failed: 1 } })], more: true });
    expect(page.more).toBe(true);
    expect(page.items[0]).toMatchObject({ id: ID, title: 'Closed Friday', audience: 'all', recipients: 12, cursor: AT, push: { state: 'none', sent: null, failed: null } });
    expect(page.items[1]?.push).toEqual({ state: 'sent', sent: 3, failed: 1 });
    expect(page.items[0]?.createdAt).toEqual(new Date(AT));
  });
  it('keeps markup as text and refuses texts outside the limits', () => {
    expect(toAnnouncementItem(item({ title: '<img src=x onerror=alert(1)>' })).title).toBe('<img src=x onerror=alert(1)>');
    const wrong: Record<string, unknown>[] = [
      { title: '' }, { title: 'x'.repeat(TITLE_MAX + 1) }, { body: '' }, { body: 'x'.repeat(BODY_MAX + 1) }, { title: 5 }, { id: 'nope' }, { audience: 'everyone' },
      { recipients: -1 }, { created_at: 'x' }, { push: null }, { push: { state: 'boom' } }, { push: { state: 'sent', sent: -1 } },
    ];
    for (const over of wrong) expect(() => toAnnouncementItem(item(over)), JSON.stringify(over)).toThrow(expect.objectContaining({ message: 'bad_reply' }) as Error);
  });
  it('refuses a page that is too long or has no flag', () => {
    expect(() => toAnnouncementsPage({ items: Array.from({ length: 21 }, () => item()), more: false })).toThrow();
    expect(() => toAnnouncementsPage({ items: [], more: 'no' })).toThrow();
    expect(() => toAnnouncementsPage({ items: 'x', more: false })).toThrow();
  });
});

function fake(answer: { data?: unknown; error?: unknown; invoke?: () => unknown } = {}) {
  const invoke = vi.fn((...[,]: [string, { body: Record<string, unknown> }]) => answer.invoke?.() ?? Promise.resolve({ data: null, error: null }));
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>]) => Promise.resolve({ data: answer.data ?? null, error: answer.error ?? null }));
  return { rpc, invoke, repo: new DeskOwnerRepository({ rpc, functions: { invoke } } as unknown as SupabaseClient) };
}

describe('the repository calls', () => {
  it('asks announce_reach and parses it', async () => {
    const { rpc, repo } = fake({ data: reach });
    const r = await repo.announceReach(GYM);
    expect(r).toEqual({ ok: true, value: { all: 12, running: 8, ended: 2, linked: 9, withPush: 5, timeZone: 'Africa/Cairo' } });
    expect(rpc).toHaveBeenCalledWith('announce_reach', { p_gym_id: GYM });
  });
  it('sends the text exactly as written, with the audience', async () => {
    const { rpc, repo } = fake({ data: { ok: true, id: ID, recipients: 3, created_at: AT } });
    const r = await repo.announce(GYM, '  Closed \u202E', 'Line  \n\n\n\nTwo', 'running');
    expect(r.ok && r.value.ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('gym_announce', { p_gym_id: GYM, p_title: '  Closed \u202E', p_body: 'Line  \n\n\n\nTwo', p_audience: 'running' });
  });
  it('asks notify_members once after a sent announcement, with its id only', async () => {
    const { invoke, repo } = fake({ data: { ok: true, id: ID, recipients: 3, created_at: AT } });
    await repo.announce(GYM, 'T', 'B', 'all');
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(invoke).toHaveBeenCalledWith('notify_members', { body: { announcement_id: ID } });
  });
  it('does not ask notify_members after a refusal', async () => {
    const { invoke, repo } = fake({ data: { ok: false, error: 'no_recipients' } });
    await repo.announce(GYM, 'T', 'B', 'all');
    expect(invoke).not.toHaveBeenCalled();
  });
  it('never lets a failing push request change the answer', async () => {
    for (const invoke of [() => Promise.reject(new Error('offline')), () => { throw new Error('sync'); }]) {
      const { repo } = fake({ data: { ok: true, id: ID, recipients: 3, created_at: AT }, invoke });
      const r = await repo.announce(GYM, 'T', 'B', 'all');
      expect(r.ok && r.value.ok).toBe(true);
    }
    // a client without functions at all
    const rpc = vi.fn(() => Promise.resolve({ data: { ok: true, id: ID, recipients: 3, created_at: AT }, error: null }));
    const r = await new DeskOwnerRepository({ rpc } as unknown as SupabaseClient).announce(GYM, 'T', 'B', 'all');
    expect(r.ok && r.value.ok).toBe(true);
  });
  it('reads with_push defensively: missing, negative or not a number is 0', () => {
    const base = { all: 1, running: 1, ended: 0, linked: 0, time_zone: 'Africa/Cairo' };
    expect(toAnnounceReach(base).withPush).toBe(0);
    for (const bad of [-1, 1.5, '5', null, Number.NaN, 10 ** 9]) expect(toAnnounceReach({ ...base, with_push: bad }).withPush).toBe(0);
    expect(toAnnounceReach({ ...base, with_push: 7 }).withPush).toBe(7);
  });
  it('does not call the server for a text, an audience or a gym that is not valid', async () => {
    const { rpc, repo } = fake();
    expect(await repo.announce(GYM, '', 'Body', 'all')).toEqual({ ok: true, value: { ok: false, error: 'invalid_text', field: 'title' } });
    expect(await repo.announce(GYM, 'T', ' \n ', 'all')).toEqual({ ok: true, value: { ok: false, error: 'invalid_text', field: 'body' } });
    expect(await repo.announce(GYM, 'x'.repeat(61), 'Body', 'all')).toEqual({ ok: true, value: { ok: false, error: 'invalid_text', field: 'title' } });
    expect(await repo.announce(GYM, 'T', 'B', 'everyone' as 'all')).toEqual({ ok: true, value: { ok: false, error: 'invalid_audience' } });
    expect((await repo.announce('nope', 'T', 'B', 'all')).ok).toBe(false);
    expect((await repo.announceReach('nope')).ok).toBe(false);
    expect((await repo.announcementsList('nope')).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
  it('passes the cursor of the page before, and refuses a cursor that is not one', async () => {
    const { rpc, repo } = fake({ data: { items: [], more: false } });
    await repo.announcementsList(GYM, { cursor: AT, id: ID });
    expect(rpc).toHaveBeenCalledWith('gym_announcements_list', { p_gym_id: GYM, p_before_at: AT, p_before_id: ID });
    await repo.announcementsList(GYM);
    expect(rpc).toHaveBeenLastCalledWith('gym_announcements_list', { p_gym_id: GYM, p_before_at: null, p_before_id: null });
    expect((await repo.announcementsList(GYM, { cursor: 'yesterday', id: ID })).ok).toBe(false);
    expect((await repo.announcementsList(GYM, { cursor: AT, id: 'x' })).ok).toBe(false);
    expect(rpc).toHaveBeenCalledTimes(2);
  });
  it('turns a missing function into not_deployed, a refusal into forbidden, a wrong reply into a server failure (never a crash)', async () => {
    const missing = await fake({ error: { code: 'PGRST202', message: 'x' } }).repo.announceReach(GYM);
    expect(missing).toEqual({ ok: false, failure: expect.objectContaining({ kind: 'server', reason: 'not_deployed' }) as unknown });
    const forbidden = await fake({ error: { code: '42501', message: 'forbidden' } }).repo.announce(GYM, 'T', 'B', 'all');
    expect(forbidden).toEqual({ ok: false, failure: expect.objectContaining({ kind: 'forbidden' }) as unknown });
    const bad = await fake({ data: { items: 'x', more: false } }).repo.announcementsList(GYM);
    expect(bad).toEqual({ ok: false, failure: expect.objectContaining({ kind: 'server' }) as unknown });
  });
});

describe('the test send', () => {
  const answer = (data: unknown, error: unknown = null) => () => Promise.resolve({ data, error });
  const httpError = (status: number, json: unknown) => ({ name: 'FunctionsHttpError', context: new Response(JSON.stringify(json), { status }) });

  it('parses the answers of notify_members', () => {
    expect(toTestResult({ ok: true, devices: 2, sent: 2 })).toEqual({ ok: true, devices: 2, sent: 2 });
    expect(toTestResult({ ok: false, error: 'no_devices' })).toEqual({ ok: false, error: 'no_devices' });
    expect(toTestResult({ ok: false, error: 'push_off' })).toEqual({ ok: false, error: 'push_off' });
    expect(toTestResult({ ok: false, error: 'throttled', retry_at: AT })).toEqual({ ok: false, error: 'throttled', retryAt: new Date(AT) });
    for (const bad of [null, 'x', [], {}, { ok: 'yes' }, { ok: false, error: 'boom' }, { ok: false, error: 'throttled' }, { ok: true, devices: -1, sent: 0 }, { ok: true, devices: '2', sent: 1 }]) {
      expect(() => toTestResult(bad)).toThrow();
    }
  });

  it('asks notify_members with the test body, as written, and never calls the announcement RPC', async () => {
    const { rpc, invoke, repo } = fake({ invoke: answer({ ok: true, devices: 2, sent: 1 }) });
    const r = await repo.testAnnouncement(GYM, '  Closed ', 'Back\n\n\n\nSaturday');
    expect(r).toEqual({ ok: true, value: { ok: true, devices: 2, sent: 1 } });
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(invoke).toHaveBeenCalledWith('notify_members', { body: { test: { gym_id: GYM, title: '  Closed ', body: 'Back\n\n\n\nSaturday' } } });
    expect(rpc).not.toHaveBeenCalled();
  });

  it('does not call the server for a text or a gym that is not valid', async () => {
    const { invoke, repo } = fake();
    expect(await repo.testAnnouncement(GYM, '', 'Body')).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    expect(await repo.testAnnouncement(GYM, 'T', ' \n ')).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    expect(await repo.testAnnouncement(GYM, 'x'.repeat(61), 'B')).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    expect((await repo.testAnnouncement('nope', 'T', 'B')).ok).toBe(false);
    expect(invoke).not.toHaveBeenCalled();
  });

  it('reads the answer a function sends with an error status, and fails on anything it cannot read', async () => {
    const forbidden = fake({ invoke: answer(null, httpError(403, { ok: false, error: 'forbidden' })) });
    expect(await forbidden.repo.testAnnouncement(GYM, 'T', 'B')).toEqual({ ok: true, value: { ok: false, error: 'forbidden' } });
    const offline = fake({ invoke: answer(null, new Error('Failed to send a request to the Edge Function')) });
    expect((await offline.repo.testAnnouncement(GYM, 'T', 'B')).ok).toBe(false);
    const html = fake({ invoke: answer(null, { context: new Response('<html>', { status: 502 }) }) });
    expect((await html.repo.testAnnouncement(GYM, 'T', 'B')).ok).toBe(false);
    const odd = fake({ invoke: answer({ nonsense: true }) });
    expect((await odd.repo.testAnnouncement(GYM, 'T', 'B')).ok).toBe(false);
  });
});
