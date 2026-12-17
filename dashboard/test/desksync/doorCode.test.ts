import { describe, expect, it } from 'vitest';
import { DeskApi, DeskApiError } from '../../src/desksync/api';
import { createDoorCode, DOOR_CHECKED_META, DOOR_CODE_META, DOOR_RECHECK_MS, DoorCodeError, loadDoorCode, loadDoorPanelOpen, parseDoorCode, recheckDoorCode, saveDoorCode, setDoorPanelOpen } from '../../src/desksync/doorCode';
import { actorOf, makeDesk, NOW, owner, staffWith } from './deskHelpers';

const CODE = 'K7QX2MK7QX2MK7QX';

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });

describe('DeskApi door code routes', () => {
  it('door_code_check posts only the code with the desk key; door_code_rotate posts an empty body', async () => {
    const calls: { url: string; body: unknown; headers: Headers }[] = [];
    const fetchFn = ((url: string, init: RequestInit) => {
      calls.push({ url, body: JSON.parse(typeof init.body === 'string' ? init.body : ''), headers: new Headers(init.headers) });
      return Promise.resolve(url.endsWith('/door_code_check') ? json({ ok: true, match: false, none: true }) : json({ ok: true, code: CODE, rotated_at: '2026-12-09T10:00:00Z' }));
    }) as typeof fetch;
    const api = new DeskApi({ supabaseUrl: 'https://abc.supabase.co', getKey: () => Promise.resolve('K'.repeat(43)), fetch: fetchFn });
    expect(await api.doorCodeCheck(CODE)).toMatchObject({ match: false, none: true });
    expect(await api.doorCodeRotate()).toMatchObject({ code: CODE });
    expect(calls.map((c) => c.url.split('/').at(-1))).toEqual(['door_code_check', 'door_code_rotate']);
    expect(calls[0]?.body).toEqual({ code: CODE });
    expect(calls[1]?.body).toEqual({});
    for (const call of calls) expect([...call.headers.keys()].sort()).toEqual(['content-type', 'x-desk-key']);
  });

  it('a 429 keeps its Retry-After', async () => {
    const api = new DeskApi({ supabaseUrl: 'https://abc.supabase.co', getKey: () => Promise.resolve('K'.repeat(43)), fetch: (() => Promise.resolve(new Response(JSON.stringify({ ok: false, error: 'throttled' }), { status: 429, headers: { 'retry-after': '600' } }))) });
    await expect(api.doorCodeCheck(CODE)).rejects.toMatchObject({ status: 429, code: 'throttled', retryAfter: 600 });
  });
});

describe('parseDoorCode', () => {
  it('accepts the bare code and the QR text, in any case, trimmed', () => {
    expect(parseDoorCode(CODE)).toBe(CODE);
    expect(parseDoorCode(`  ${CODE.toLowerCase()}\n`)).toBe(CODE);
    expect(parseDoorCode(`azm-checkin:${CODE}`)).toBe(CODE);
    expect(parseDoorCode(` AZM-CHECKIN:${CODE.toLowerCase()} `)).toBe(CODE);
  });

  it.each([
    '',
    '   ',
    'ABC',
    CODE.slice(1),
    `${CODE}X`,
    'K7QX2MK7QX2MK7Q0', // 0 is not in the alphabet
    'K7QX2MK7QX2MK7QL',
    'K7QX2MK7QX2MK7QI',
    'K7QX2MK7QX2MK7QO',
    'K7QX2MK7QX2MK7Q1',
    `azm-checkin:azm-checkin:${CODE}`,
    `https://azm.example/?c=${CODE}`,
    `${CODE.slice(0, 8)} ${CODE.slice(8)}`,
    `${CODE}\u202E`,
    "'; drop table desk_meta; --",
    '<script>alert(1)</script>',
    CODE.repeat(10),
  ])('rejects %j', (input) => {
    expect(parseDoorCode(input)).toBeNull();
  });

  it('rejects a value that is not a string', () => {
    expect(parseDoorCode(5 as unknown as string)).toBeNull();
    expect(parseDoorCode(null as unknown as string)).toBeNull();
  });
});

describe('saveDoorCode', () => {
  const match = (checks: string[]) => ({
    doorCodeCheck: (code: string) => {
      checks.push(code);
      return Promise.resolve({ match: true });
    },
  });

  it('saves only a code the server says is the current one, from the QR text too', async () => {
    const desk = await makeDesk();
    const checks: string[] = [];
    await saveDoorCode({ store: desk.store, api: match(checks), clock: desk.ctx.clock }, desk.owner, ` azm-checkin:${CODE.toLowerCase()} `);
    expect(checks).toEqual([CODE]);
    expect(await loadDoorCode(desk.store)).toBe(CODE);
    expect(await desk.store.getMeta(DOOR_CHECKED_META)).toBe(String(NOW));
  });

  it('a mismatch or "none" saves nothing and says why', async () => {
    const desk = await makeDesk();
    const deps = (answer: { match: boolean; none?: boolean }) => ({ store: desk.store, api: { doorCodeCheck: () => Promise.resolve(answer) } });
    await expect(saveDoorCode(deps({ match: false }), desk.owner, CODE)).rejects.toMatchObject({ reason: 'mismatch' });
    await expect(saveDoorCode(deps({ match: false, none: true }), desk.owner, CODE)).rejects.toMatchObject({ reason: 'none' });
    expect(await loadDoorCode(desk.store)).toBeNull();
  });

  it('a bad shape never reaches the server', async () => {
    const desk = await makeDesk();
    const checks: string[] = [];
    for (const bad of ['', 'short', `${CODE}!`, "x'; --"]) {
      await expect(saveDoorCode({ store: desk.store, api: match(checks) }, desk.owner, bad)).rejects.toMatchObject({ reason: 'invalid' });
    }
    expect(checks).toEqual([]);
    expect(await desk.store.getMeta(DOOR_CODE_META)).toBeNull();
  });

  it.each([
    [0, 'offline'],
    [503, 'offline'],
    [429, 'throttled'],
    [403, 'not_active'],
    [400, 'failed'],
  ])('server status %i is %s and saves nothing', async (status, reason) => {
    const desk = await makeDesk();
    const api = { doorCodeCheck: () => Promise.reject(new DeskApiError(status, 'x')) };
    const error = await saveDoorCode({ store: desk.store, api }, desk.owner, CODE).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(DoorCodeError);
    expect((error as DoorCodeError).reason).toBe(reason);
    expect((error as Error).message).not.toContain(CODE);
    expect(await loadDoorCode(desk.store)).toBeNull();
  });

  it('needs the owner: a member of staff without the PIN is refused before any call', async () => {
    const desk = await makeDesk();
    const checks: string[] = [];
    await expect(saveDoorCode({ store: desk.store, api: match(checks) }, actorOf(staffWith('sell')), CODE)).rejects.toMatchObject({ code: 'owner_needed' });
    expect(checks).toEqual([]);
    await saveDoorCode({ store: desk.store, api: match(checks) }, actorOf(staffWith('sell'), true), CODE);
    expect(await loadDoorCode(desk.store)).toBe(CODE);
  });
});

describe('createDoorCode', () => {
  it('saves the new code the server made', async () => {
    const desk = await makeDesk();
    await createDoorCode({ store: desk.store, api: { doorCodeRotate: () => Promise.resolve({ code: CODE, rotated_at: '2026-12-09T10:00:00Z' }) }, clock: desk.ctx.clock }, desk.owner);
    expect(await loadDoorCode(desk.store)).toBe(CODE);
  });

  it('a failed call or a malformed answer keeps the old code', async () => {
    const desk = await makeDesk();
    await desk.store.setMeta(DOOR_CODE_META, CODE);
    await expect(createDoorCode({ store: desk.store, api: { doorCodeRotate: () => Promise.reject(new DeskApiError(0, 'network')) } }, desk.owner)).rejects.toMatchObject({ reason: 'offline' });
    await expect(createDoorCode({ store: desk.store, api: { doorCodeRotate: () => Promise.resolve({ code: 'nope', rotated_at: 'x' }) } }, desk.owner)).rejects.toMatchObject({ reason: 'failed' });
    expect(await loadDoorCode(desk.store)).toBe(CODE);
  });

  it('is for the owner only', async () => {
    const desk = await makeDesk();
    let called = 0;
    const api = { doorCodeRotate: () => { called += 1; return Promise.resolve({ code: CODE, rotated_at: 'x' }); } };
    await expect(createDoorCode({ store: desk.store, api }, actorOf(staffWith('sell')))).rejects.toMatchObject({ code: 'owner_needed' });
    expect(called).toBe(0);
  });
});

describe('recheckDoorCode', () => {
  const asker = (answer: () => Promise<{ match: boolean }>) => {
    const asked: string[] = [];
    return { asked, api: { doorCodeCheck: (code: string) => { asked.push(code); return answer(); } } };
  };

  it('asks at most once in 10 minutes and keeps a code that still matches', async () => {
    const desk = await makeDesk();
    await desk.store.setMeta(DOOR_CODE_META, CODE);
    const { asked, api } = asker(() => Promise.resolve({ match: true }));
    expect(await recheckDoorCode({ store: desk.store, api, clock: () => NOW }, CODE)).toBe('ok');
    expect(await recheckDoorCode({ store: desk.store, api, clock: () => NOW + DOOR_RECHECK_MS - 1 }, CODE)).toBe('skipped');
    expect(await recheckDoorCode({ store: desk.store, api, clock: () => NOW + DOOR_RECHECK_MS }, CODE)).toBe('ok');
    expect(asked).toEqual([CODE, CODE]);
    expect(await loadDoorCode(desk.store)).toBe(CODE);
  });

  it('a code that no longer matches is removed', async () => {
    const desk = await makeDesk();
    await desk.store.setMeta(DOOR_CODE_META, CODE);
    const { api } = asker(() => Promise.resolve({ match: false }));
    expect(await recheckDoorCode({ store: desk.store, api, clock: () => NOW }, CODE)).toBe('changed');
    expect(await loadDoorCode(desk.store)).toBeNull();
    expect(await desk.store.getMeta(DOOR_CHECKED_META)).toBeNull();
  });

  it('offline or throttled leaves the code and tries again later', async () => {
    const desk = await makeDesk();
    await desk.store.setMeta(DOOR_CODE_META, CODE);
    for (const status of [0, 429, 403, 500]) {
      const { api } = asker(() => Promise.reject(new DeskApiError(status, 'x')));
      expect(await recheckDoorCode({ store: desk.store, api, clock: () => NOW }, CODE)).toBe('skipped');
    }
    expect(await loadDoorCode(desk.store)).toBe(CODE);
    expect(await desk.store.getMeta(DOOR_CHECKED_META)).toBeNull();
  });
});

describe('the saved state', () => {
  it('ignores a damaged saved code and remembers the panel as open or closed', async () => {
    const desk = await makeDesk();
    expect(await loadDoorCode(desk.store)).toBeNull();
    await desk.store.setMeta(DOOR_CODE_META, "x'; drop --");
    expect(await loadDoorCode(desk.store)).toBeNull();
    expect(await loadDoorPanelOpen(desk.store)).toBe(false);
    await setDoorPanelOpen(desk.store, true);
    expect(await loadDoorPanelOpen(desk.store)).toBe(true);
    await setDoorPanelOpen(desk.store, false);
    expect(await loadDoorPanelOpen(desk.store)).toBe(false);
    expect(owner.role).toBe('owner');
  });
});
