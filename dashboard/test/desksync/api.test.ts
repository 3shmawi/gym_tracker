import { describe, expect, it } from 'vitest';
import { DeskApi, DeskApiError } from '../../src/desksync/api';

function setup(respond: (url: string, init: RequestInit) => Response | Promise<Response>, key: string | null = 'K'.repeat(43)) {
  const calls: { url: string; init: RequestInit }[] = [];
  const fetchFn = ((url: string, init: RequestInit) => {
    calls.push({ url, init });
    return Promise.resolve(respond(url, init));
  }) as typeof fetch;
  const api = new DeskApi({ supabaseUrl: 'https://abc.supabase.co/', getKey: () => Promise.resolve(key), fetch: fetchFn });
  return { api, calls };
}
const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', ...headers } });
const bodyOf = (init: RequestInit | undefined): unknown => JSON.parse(typeof init?.body === 'string' ? init.body : '');
const headersOf = (init: RequestInit) => new Headers(init.headers);

describe('DeskApi', () => {
  it('pair: POST to the route, no key header, no auth headers', async () => {
    const { api, calls } = setup(() => json({ ok: true, desk_id: 'd', keys: [], gym: { id: 'g', name: 'G' }, has_snapshot: false }));
    const result = await api.pair('ABCD1234', 'Front PC', 'ab'.repeat(32));
    expect(result.desk_id).toBe('d');
    expect(calls[0]?.url).toBe('https://abc.supabase.co/functions/v1/desk_api/pair');
    expect(calls[0]?.init.method).toBe('POST');
    const headers = headersOf(calls[0]?.init ?? {});
    expect(headers.get('x-desk-key')).toBeNull();
    expect(headers.get('authorization')).toBeNull();
    expect(headers.get('apikey')).toBeNull();
    expect(bodyOf(calls[0]?.init)).toEqual({ code: 'ABCD1234', device_name: 'Front PC', key_hash: 'ab'.repeat(32) });
  });

  it('push, pull and status send x-desk-key and only content-type besides', async () => {
    const { api, calls } = setup((url) =>
      url.endsWith('/push') ? json({ ok: true, server_time: 1, chain_seq: 2, results: [] }) : url.endsWith('/pull') ? json({ ok: true, rows: [], through: 3 }) : json({ ok: true, desk_state: 'active', license: null, cloud_until: null, needs_full_upload: false, keys: [], server_time: 1, unseen_alerts: 0 }),
    );
    await api.push({ desk_id: 'd', client_time: 1, app_version: '0.1.0', local_restore: null, txs: [] });
    await api.pull({ desk_id: 'd', after_server_seq: 0, include_own: false, limit: 1000 });
    await api.status('d');
    expect(calls.map((c) => c.url.split('/').at(-1))).toEqual(['push', 'pull', 'status']);
    for (const call of calls) {
      expect([...headersOf(call.init).keys()].sort()).toEqual(['content-type', 'x-desk-key']);
      expect(headersOf(call.init).get('x-desk-key')).toBe('K'.repeat(43));
    }
    expect(bodyOf(calls[1]?.init)).toEqual({ desk_id: 'd', after_server_seq: 0, include_own: false, limit: 1000 });
  });

  it('maps HTTP errors to DeskApiError with the code and Retry-After', async () => {
    const { api } = setup(() => json({ ok: false, error: 'rate_limited' }, 429, { 'retry-after': '60' }));
    const error = await api.pull({ desk_id: 'd', after_server_seq: 0, include_own: false, limit: 1 }).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(DeskApiError);
    expect(error).toMatchObject({ status: 429, code: 'rate_limited', retryAfter: 60 });
    const gone = setup(() => json({ ok: false, error: 'desk_revoked' }, 401));
    await expect(gone.api.status('d')).rejects.toMatchObject({ status: 401, code: 'desk_revoked', retryAfter: undefined });
    const html = setup(() => new Response('<html>bad gateway</html>', { status: 502 }));
    await expect(html.api.status('d')).rejects.toMatchObject({ status: 502, code: 'error' });
  });

  it('turns a network failure into status 0 and never calls without a key', async () => {
    const down = new DeskApi({ supabaseUrl: 'https://abc.supabase.co', getKey: () => Promise.resolve('k'), fetch: (() => Promise.reject(new TypeError('x'))) });
    await expect(down.status('d')).rejects.toMatchObject({ status: 0, code: 'network' });
    const { api, calls } = setup(() => json({ ok: true }), null);
    await expect(api.status('d')).rejects.toMatchObject({ status: 401, code: 'desk_key_invalid' });
    expect(calls).toHaveLength(0);
  });
});
