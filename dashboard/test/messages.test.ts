import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { MESSAGE_MAX, MessagesRepository, messageProblem, toMessage, toThreadPage } from '../src/coaching/messages';
import { translate } from '../src/i18n';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const M = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const MSG = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c12';
const CID = '2b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c13';
const AT = '2026-12-13T10:15:00.123456+00:00';

const rpcFake = () => {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>?]) => Promise.resolve<{ data: unknown; error: unknown }>({ data: null, error: null }));
  return { rpc, repo: new MessagesRepository({ rpc } as unknown as SupabaseClient) };
};
const answer = (rpc: ReturnType<typeof rpcFake>['rpc'], data: unknown) => rpc.mockResolvedValueOnce({ data, error: null });
const row = (over: Record<string, unknown> = {}) => ({ id: MSG, sender: 'client', body: 'Hello', deleted: false, created_at: AT, mine: false, ...over });
const page = (over: Record<string, unknown> = {}) => ({ ok: true, role: 'coach', can_send: true, muted: false, other_read_at: null, more: false, messages: [row()], ...over });

describe('message parsing', () => {
  it('parses a message and keeps the raw time for the keyset', () => {
    expect(toMessage(row())).toEqual({ id: MSG, sender: 'client', body: 'Hello', deleted: false, createdAt: new Date(AT), cursorAt: AT, mine: false, clientId: undefined });
    expect(toMessage(row({ mine: true, sender: 'coach', client_id: CID }))).toMatchObject({ mine: true, clientId: CID });
    // Another person's client id is never kept.
    expect(toMessage(row({ mine: false, client_id: CID }))?.clientId).toBeUndefined();
  });
  it('a deleted message has no body, whatever the server sends', () => {
    expect(toMessage(row({ deleted: true, body: null }))).toMatchObject({ deleted: true, body: null });
    expect(toMessage(row({ deleted: true, body: 'leaked' }))).toMatchObject({ deleted: true, body: null });
  });
  it('drops rows with a bad id, sender, date, body or flag', () => {
    const bad = [null, 5, 'x', [], {}, row({ id: 'nope' }), row({ sender: 'admin' }), row({ created_at: 'yesterday' }), row({ created_at: 5 }), row({ body: 7 }), row({ body: null }), row({ body: '   ' }), row({ body: 'x'.repeat(MESSAGE_MAX + 1) }), row({ mine: 'yes' })];
    for (const b of bad) expect(toMessage(b), JSON.stringify(b)).toBeNull();
    expect(toMessage(row({ body: 'x'.repeat(MESSAGE_MAX) }))).not.toBeNull();
  });
  it('removes direction controls and keeps hostile text as plain text', () => {
    const rlo = String.fromCharCode(0x202e);
    expect(toMessage(row({ body: `a${rlo}b` }))?.body).toBe('ab');
    const html = '<img src=x onerror=alert(1)> javascript:alert(1)';
    expect(toMessage(row({ body: html }))?.body).toBe(html);
  });
  it('parses a page and drops bad and repeated rows', () => {
    const parsed = toThreadPage(page({ other_read_at: AT, more: true, messages: [row(), row(), row({ id: 'bad' }), row({ id: CID })] }));
    expect(parsed).toMatchObject({ role: 'coach', canSend: true, muted: false, more: true, otherReadAt: new Date(AT) });
    expect(parsed?.messages.map((m) => m.id)).toEqual([MSG, CID]);
    for (const bad of [null, {}, page({ role: 'admin' }), page({ can_send: 'yes' }), page({ more: null })]) expect(toThreadPage(bad)).toBeNull();
  });
});

describe('MessagesRepository', () => {
  it('page asks for the newest 50, and for the page before a message', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, page());
    const result = await repo.page(M);
    expect(rpc).toHaveBeenCalledWith('coach_messages_page', { p_membership: M, p_before_at: null, p_before_id: null, p_limit: 50 });
    expect(result.ok && result.value.messages).toHaveLength(1);
    answer(rpc, page());
    await repo.page(M, { at: AT, id: MSG });
    expect(rpc).toHaveBeenLastCalledWith('coach_messages_page', { p_membership: M, p_before_at: AT, p_before_id: MSG, p_limit: 50 });
  });
  it('page maps not_found, a bad answer and a bad id to failures, and makes no call for a bad id', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.page(M)).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    answer(rpc, { ok: true });
    expect((await repo.page(M)).ok).toBe(false);
    rpc.mockClear();
    expect(await repo.page('nope')).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    expect(await repo.page(M, { at: 'x', id: MSG })).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('page fails on a network error', async () => {
    const { rpc, repo } = rpcFake();
    rpc.mockResolvedValueOnce({ data: null, error: { code: '500', message: 'boom' } });
    expect((await repo.page(M)).ok).toBe(false);
  });
  it('send trims the text and uses the client id it is given', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, id: MSG, created_at: AT });
    const result = await repo.send(M, CID, '  hi there \n');
    expect(rpc).toHaveBeenCalledWith('send_coach_message', { p_membership: M, p_client_id: CID, p_body: 'hi there' });
    expect(result).toEqual({ ok: true, value: { ok: true, value: { id: MSG, createdAt: new Date(AT), duplicate: false } } });
  });
  it('send asks notify_members once with the message id, and never fails because of it', async () => {
    const rpc = vi.fn();
    const invoke = vi.fn(() => Promise.resolve({ data: null, error: null }));
    const repo = new MessagesRepository({ rpc, functions: { invoke } } as unknown as SupabaseClient);
    rpc.mockResolvedValueOnce({ data: { ok: false, error: 'muted' }, error: null });
    await repo.send(M, CID, 'hi');
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'boom' } });
    await repo.send(M, CID, 'hi');
    expect(invoke).not.toHaveBeenCalled();
    rpc.mockResolvedValueOnce({ data: { ok: true, id: MSG, created_at: AT }, error: null });
    expect((await repo.send(M, CID, 'hi')).ok).toBe(true);
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(invoke).toHaveBeenCalledWith('notify_members', { body: { coach_message_id: MSG } });
    rpc.mockResolvedValueOnce({ data: { ok: true, id: MSG, created_at: AT, duplicate: true }, error: null });
    await repo.send(M, CID, 'hi');
    expect(invoke).toHaveBeenCalledTimes(2);
    invoke.mockRejectedValueOnce(new Error('down'));
    rpc.mockResolvedValueOnce({ data: { ok: true, id: MSG, created_at: AT }, error: null });
    expect((await repo.send(M, CID, 'hi')).ok).toBe(true);
    invoke.mockImplementationOnce(() => {
      throw new Error('sync');
    });
    rpc.mockResolvedValueOnce({ data: { ok: true, id: MSG, created_at: AT }, error: null });
    expect((await repo.send(M, CID, 'hi')).ok).toBe(true);
  });
  it('a retry with the same client id is a success when the server says duplicate', async () => {
    const { rpc, repo } = rpcFake();
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'Failed to fetch', name: 'TypeError' } });
    expect((await repo.send(M, CID, 'hello')).ok).toBe(false);
    answer(rpc, { ok: true, id: MSG, created_at: AT, duplicate: true });
    const again = await repo.send(M, CID, 'hello');
    expect(again).toMatchObject({ ok: true, value: { ok: true, value: { duplicate: true } } });
    expect(rpc.mock.calls.map((c) => (c[1] as { p_client_id: string }).p_client_id)).toEqual([CID, CID]);
  });
  it('send makes no call for empty, too long or hostile text', async () => {
    const { rpc, repo } = rpcFake();
    for (const body of ['', '   ', '\n\t', 'x'.repeat(MESSAGE_MAX + 1), `a${String.fromCharCode(0x202e)}b`, 'a\u0000b']) {
      expect(await repo.send(M, CID, body), JSON.stringify(body.slice(0, 5))).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    }
    expect(await repo.send('nope', CID, 'hi')).toMatchObject({ ok: false });
    expect(await repo.send(M, 'nope', 'hi')).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
    answer(rpc, { ok: true, id: MSG, created_at: AT });
    expect((await repo.send(M, CID, 'x'.repeat(MESSAGE_MAX))).ok).toBe(true);
  });
  it('send maps the server refusals and treats an unknown one as unknown', async () => {
    const { rpc, repo } = rpcFake();
    for (const error of ['muted', 'rate_limited', 'invalid', 'not_found']) {
      answer(rpc, { ok: false, error });
      expect(await repo.send(M, CID, 'hi')).toEqual({ ok: true, value: { ok: false, error } });
    }
    answer(rpc, { ok: false, error: 'something <b>else</b>' });
    expect(await repo.send(M, CID, 'hi')).toEqual({ ok: true, value: { ok: false, error: 'unknown' } });
    answer(rpc, { ok: true });
    expect((await repo.send(M, CID, 'hi')).ok).toBe(false);
  });
  it('markRead is fire and forget and never throws', () => {
    const { rpc, repo } = rpcFake();
    rpc.mockRejectedValueOnce(new Error('offline'));
    expect(() => { repo.markRead(M); }).not.toThrow();
    expect(rpc).toHaveBeenCalledWith('mark_thread_read', { p_membership: M });
    rpc.mockImplementationOnce(() => { throw new Error('sync'); });
    expect(() => { repo.markRead(M); }).not.toThrow();
    rpc.mockClear();
    repo.markRead('nope');
    expect(rpc).not.toHaveBeenCalled();
  });
  it('deleteMine and setMuted answer too_late and not_found as answers, not failures', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true });
    expect(await repo.deleteMine(MSG)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(rpc).toHaveBeenLastCalledWith('delete_my_message', { p_message: MSG });
    answer(rpc, { ok: false, error: 'too_late' });
    expect(await repo.deleteMine(MSG)).toEqual({ ok: true, value: { ok: false, error: 'too_late' } });
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.setMuted(M, true)).toEqual({ ok: true, value: { ok: false, error: 'not_found' } });
    answer(rpc, { ok: true });
    await repo.setMuted(M, false);
    expect(rpc).toHaveBeenLastCalledWith('set_thread_muted', { p_membership: M, p_muted: false });
    rpc.mockClear();
    expect(await repo.deleteMine('nope')).toMatchObject({ ok: false });
    expect(await repo.setMuted('nope', true)).toMatchObject({ ok: false });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('summary keeps valid rows only', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, [
      { membership_id: M, unread: 3, last_message_at: AT, muted: false },
      { membership_id: MSG, unread: 0, last_message_at: null, muted: true },
      { membership_id: 'nope', unread: 1, last_message_at: null, muted: false },
      { membership_id: CID, unread: -1, last_message_at: null, muted: false },
      { membership_id: CID, unread: 'many', last_message_at: null, muted: false },
      null,
    ]);
    const result = await repo.summary(GYM);
    expect(rpc).toHaveBeenCalledWith('coach_threads_summary', { p_gym: GYM });
    expect(result.ok && [...result.value.entries()]).toEqual([
      [M, { unread: 3, lastMessageAt: new Date(AT), muted: false }],
      [MSG, { unread: 0, lastMessageAt: null, muted: true }],
    ]);
    expect(await repo.summary('nope')).toMatchObject({ ok: false });
  });
});

describe('messageProblem', () => {
  it('follows the server rule', () => {
    expect(messageProblem('')).toBe('empty');
    expect(messageProblem('x'.repeat(MESSAGE_MAX + 1))).toBe('too_long');
    expect(messageProblem('😀'.repeat(MESSAGE_MAX))).toBeNull();
    expect(messageProblem('a\u0007b')).toBe('bad_chars');
    expect(messageProblem('a\u2028b')).toBe('bad_chars');
    expect(messageProblem('a\u2029b')).toBe('bad_chars');
    expect(messageProblem('line one\nline two')).toBeNull();
    expect(messageProblem('مرحبا 👋')).toBeNull();
  });
});

describe('Messages route', () => {
  it('parses and prints the Messages tab path', () => {
    expect(parsePath(`/g/${GYM}/members/${M}/messages`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'messages' });
    expect(parsePath(`/g/${GYM}/members/${M}/messages/`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'messages' });
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M, tab: 'messages' })).toBe(`/g/${GYM}/members/${M}/messages`);
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M })).toBe(`/g/${GYM}/members/${M}`);
  });
  it('bad ids and extra segments are not found', () => {
    for (const path of [`/g/nope/members/${M}/messages`, `/g/${GYM}/members/nope/messages`, `/g/${GYM}/members/${M}/messages/x`, `/g/${GYM}/members/${M}/messages/<script>`, `/g/${GYM}/members/${M}/Messages`]) {
      expect(parsePath(path), path).toEqual({ name: 'not_found' });
    }
  });
});

describe('new-message count text', () => {
  it('uses the plural forms of each language', () => {
    expect(translate('en', 'coach.msg.newCount', { n: 1 })).toBe('1 new message');
    expect(translate('en', 'coach.msg.newCount', { n: 3 })).toBe('3 new messages');
    expect(translate('ar', 'coach.msg.newCount', { n: 1 })).toBe('رسالة جديدة');
    expect(translate('ar', 'coach.msg.newCount', { n: 2 })).toBe('رسالتين جديدتين');
    expect(translate('ar', 'coach.msg.newCount', { n: 3 })).toBe('3 رسايل جديدة');
    expect(translate('ar', 'coach.msg.newCount', { n: 10 })).toBe('10 رسايل جديدة');
    expect(translate('ar', 'coach.msg.newCount', { n: 11 })).toBe('11 رسالة جديدة');
  });
});
