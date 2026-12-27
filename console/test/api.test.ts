import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { call, ROUTES, type Route } from '../src/core/api';
import { endSession, sessionToken, startSession } from '../src/core/session';

const URL = 'https://abcdefghijklmnopqrst.supabase.co';
const API = `${URL}/functions/v1/owner_api/`;
const TOKEN = 't'.repeat(43);
const fetchMock = vi.fn<typeof fetch>();

const answer = (body: unknown, status = 200) => fetchMock.mockResolvedValue(new Response(typeof body === 'string' ? body : JSON.stringify(body), { status }));
const sent = () => fetchMock.mock.calls[0]![1]!;

const PUBLIC: Route[] = ['sign_in_options', 'sign_in', 'redeem'];
const SECURITY = {
  ok: true,
  passkeys: [{ id: 'a', label: 'iPhone', synced: true, created_at: '2026-12-27T10:00:00.123456+00:00', last_used_at: null, current: true }],
  sessions: [{ passkey: 'iPhone', created_at: '2026-12-27T10:00:00Z', last_seen_at: '2026-12-27T10:00:00Z', current: true }],
  log: [{ id: 1, at: '2026-12-27T10:00:00Z', action: 'sign_in', result: 'ok' }],
  blocked: false,
  blocked_until: null,
  alerts_failing: 0,
};

beforeEach(() => {
  vi.stubEnv('VITE_SUPABASE_URL', URL);
  vi.stubGlobal('fetch', fetchMock);
  fetchMock.mockReset();
  endSession();
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe('the request', () => {
  it.each(Object.keys(ROUTES) as Route[])('%s: POST, locked down, the token only on session routes', async (route) => {
    startSession(TOKEN);
    answer({ ok: false, error: 'error' }, 500);
    await call(route, {});
    expect(fetchMock.mock.calls[0]![0]).toBe(API + route);
    const init = sent();
    expect(init.method).toBe('POST');
    expect(init.credentials).toBe('omit');
    expect(init.cache).toBe('no-store');
    expect(init.referrerPolicy).toBe('no-referrer');
    expect(init.redirect).toBe('error');
    expect(init.signal).toBeInstanceOf(AbortSignal);
    expect(init.headers).toEqual({ 'content-type': 'application/json', ...(PUBLIC.includes(route) ? {} : { 'x-owner-session': TOKEN }) });
    // One try only: challenges work once.
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });

  it('a session route without a token asks nothing', async () => {
    expect(await call('security', {})).toEqual({ ok: false, error: 'no_session' });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('a session past its limit is dropped without a request', async () => {
    startSession(TOKEN, Date.now() - 16 * 60_000);
    expect(await call('security', {})).toEqual({ ok: false, error: 'no_session' });
    expect(sessionToken()).toBeNull();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('gives up after 20 seconds', async () => {
    const timeout = vi.spyOn(AbortSignal, 'timeout');
    fetchMock.mockRejectedValue(new DOMException('timed out', 'TimeoutError'));
    expect(await call('sign_in_options', {})).toEqual({ ok: false, error: 'network' });
    expect(timeout).toHaveBeenCalledWith(20_000);
    timeout.mockRestore();
  });

  it('offline asks nothing', async () => {
    const online = vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    expect(await call('sign_in_options', {})).toEqual({ ok: false, error: 'offline' });
    expect(fetchMock).not.toHaveBeenCalled();
    online.mockRestore();
  });
});

describe('the answer', () => {
  it.each([
    [429, 'throttled'],
    [401, 'refused'],
    [403, 'not_confirmed'],
    [403, 'blocked'],
    [403, 'second_passkey'],
    [409, 'same_passkey'],
    [409, 'too_many'],
    [409, 'last_two'],
    [404, 'passkey_not_found'],
    [403, 'forbidden_origin'],
    [404, 'not_found'],
  ])('%i %s', async (status, error) => {
    answer({ ok: false, error }, status);
    expect(await call('sign_in_options', {})).toEqual({ ok: false, error });
  });

  it('no_session clears the token', async () => {
    startSession(TOKEN);
    answer({ ok: false, error: 'no_session' }, 401);
    expect(await call('security', {})).toEqual({ ok: false, error: 'no_session' });
    expect(sessionToken()).toBeNull();
  });

  it.each(['<html>502</html>', '[]', '{"ok":false,"error":"who knows"}', '{"ok":"yes"}', ''])('anything else is an error: %s', async (body) => {
    answer(body, 502);
    expect(await call('sign_in_options', {})).toEqual({ ok: false, error: 'error' });
  });

  it('an answer that arrives after signing out is dropped', async () => {
    startSession(TOKEN);
    fetchMock.mockImplementation(() => {
      endSession();
      return Promise.resolve(new Response(JSON.stringify(SECURITY)));
    });
    expect(await call('security', {})).toEqual({ ok: false, error: 'stale' });
  });

  it('reads the security screen', async () => {
    startSession(TOKEN);
    answer(SECURITY);
    const result = await call('security', {});
    expect(result.ok && result.data.passkeys[0]).toMatchObject({ label: 'iPhone', synced: true, lastUsedAt: null, current: true });
  });

  it.each([
    ['sign_in', { ok: true, token: 'short' }],
    ['sign_in', { ok: true }],
    ['redeem', { ok: true, token: TOKEN }],
    ['register', { ok: true, done: 'yes' }],
    ['sign_in_options', { ok: true, options: { challenge: 'a', rpId: 'x' } }],
    ['register_options', { ok: true, options: { challenge: 'a' } }],
    ['security', { ...SECURITY, passkeys: [{ id: 'a' }] }],
    ['security', { ...SECURITY, sessions: null }],
    ['security', { ...SECURITY, log: [{ id: 1, at: 'never', action: 'a', result: 'ok' }] }],
    ['security', { ...SECURITY, blocked: 'no' }],
    ['security', { ...SECURITY, blocked_until: 4 }],
    ['security', { ...SECURITY, alerts_failing: -1 }],
  ] as const)('a bad shape from %s is an error', async (route, body) => {
    startSession(TOKEN);
    answer(body);
    expect(await call(route, {})).toEqual({ ok: false, error: 'error' });
  });
});
