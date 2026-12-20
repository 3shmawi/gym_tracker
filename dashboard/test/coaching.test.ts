import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { routeAllowed } from '../src/app/access';
import { parsePath, pathOf, type Route } from '../src/app/router';
import { CoachingRepository, toCoachClient, toJoinRequest, toLinkStatus, type CoachClient } from '../src/coaching/coaching';
import { clientWaLink, shareWaLink } from '../src/coaching/waLink';
import { weekStart, weekSummary } from '../src/coaching/week';
import { ALL_PERMISSIONS, type Access } from '../src/gyms/permissions';
import { joinUrl } from '../src/invites/qr';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const AT = '2026-12-13T10:15:00.123456+00:00';

const rpcFake = () => {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>?]) => Promise.resolve<{ data: unknown; error: unknown }>({ data: null, error: null }));
  return { rpc, repo: new CoachingRepository({ rpc } as unknown as SupabaseClient) };
};
const answer = (rpc: ReturnType<typeof rpcFake>['rpc'], data: unknown) => rpc.mockResolvedValueOnce({ data, error: null });

const clientRow = (over: Record<string, unknown> = {}) => ({ membership_id: ID, display_name: 'Sara Ali', status: 'active', joined_at: AT, contact_phone: '01012345678', shares_solo: true, last_workout_at: AT, has_plan: true, ...over });

describe('coaching row parsing', () => {
  it('parses a client and a request', () => {
    expect(toCoachClient(clientRow())).toEqual({ membershipId: ID, name: 'Sara Ali', status: 'active', joinedAt: new Date(AT), phone: '01012345678', sharesSolo: true, lastWorkoutAt: new Date(AT), hasPlan: true });
    expect(toCoachClient(clientRow({ status: 'pending', joined_at: null, last_workout_at: null, contact_phone: null, shares_solo: false, has_plan: false }))).toMatchObject({ status: 'pending', joinedAt: null, lastWorkoutAt: null, phone: null, sharesSolo: false, hasPlan: false });
    expect(toJoinRequest({ id: ID, display_name: ' Omar  Hany ', created_at: AT })).toEqual({ id: ID, name: 'Omar Hany', createdAt: new Date(AT) });
  });
  it('drops hostile rows instead of throwing', () => {
    const bidi = String.fromCharCode(0x202e);
    for (const bad of [null, 5, 'x', [], {}, clientRow({ membership_id: 'nope' }), clientRow({ membership_id: ID.toUpperCase() }), clientRow({ display_name: '' }), clientRow({ display_name: bidi }), clientRow({ display_name: 7 }), clientRow({ status: 'ended' }), clientRow({ status: 'ACTIVE' })]) {
      expect(toCoachClient(bad), JSON.stringify(bad)).toBeNull();
    }
    for (const bad of [null, {}, { id: 'x', display_name: 'A', created_at: AT }, { id: ID, display_name: '', created_at: AT }, { id: ID, display_name: 'A', created_at: 'yesterday' }, { id: ID, display_name: 'A', created_at: 5 }]) {
      expect(toJoinRequest(bad), JSON.stringify(bad)).toBeNull();
    }
  });
  it('cuts huge names, ignores a phone that is too long or not text, and reads bad dates as none', () => {
    const client = toCoachClient(clientRow({ display_name: 'x'.repeat(5000), contact_phone: '1'.repeat(65), joined_at: 'not a date', last_workout_at: 'x'.repeat(100), shares_solo: 'yes', has_plan: 1 }));
    expect(Array.from(client?.name ?? '')).toHaveLength(80);
    expect(client).toMatchObject({ phone: null, joinedAt: null, lastWorkoutAt: null, sharesSolo: false, hasPlan: false });
    expect(toCoachClient(clientRow({ contact_phone: 12345 }))?.phone).toBeNull();
    expect(toCoachClient(clientRow({ contact_phone: '   ' }))?.phone).toBeNull();
  });
  it('parses the link status and refuses anything else', () => {
    expect(toLinkStatus({ ok: true, has_link: true, paused: false, created_at: AT })).toEqual({ hasLink: true, paused: false, createdAt: new Date(AT) });
    expect(toLinkStatus({ ok: true, has_link: false, paused: true, created_at: null })).toEqual({ hasLink: false, paused: true, createdAt: null });
    for (const bad of [null, {}, { ok: false, error: 'forbidden' }, { ok: true }, { ok: true, has_link: 'yes' }]) expect(toLinkStatus(bad), JSON.stringify(bad)).toBeNull();
  });
});

describe('CoachingRepository', () => {
  it('lists requests and clients through the right functions, dropping bad rows', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, [{ id: ID, display_name: 'A', created_at: AT }, { id: 'bad' }, 7]);
    const requests = await repo.requests(GYM);
    expect(rpc).toHaveBeenLastCalledWith('coach_join_requests_list', { p_gym: GYM });
    expect(requests).toMatchObject({ ok: true, value: [{ id: ID }] });
    answer(rpc, [clientRow(), clientRow({ membership_id: 'bad' })]);
    const clients = await repo.clients(GYM);
    expect(rpc).toHaveBeenLastCalledWith('coach_clients', { p_gym: GYM });
    expect(clients.ok && clients.value).toHaveLength(1);
    answer(rpc, 'not a list');
    expect(await repo.clients(GYM)).toEqual({ ok: true, value: [] });
  });
  it('turns a raised 42501 into a forbidden failure, and a network error into offline', async () => {
    const { rpc, repo } = rpcFake();
    rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'forbidden' } });
    expect(await repo.clients(GYM)).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
    rpc.mockResolvedValueOnce({ data: null, error: new TypeError('Failed to fetch') });
    expect(await repo.requests(GYM)).toMatchObject({ ok: false, failure: { kind: 'offline' } });
  });
  it('decides, and maps every reason the server may answer', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, membership_id: ID });
    expect(await repo.decide(ID, true)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(rpc).toHaveBeenLastCalledWith('coach_join_request_decide', { p_request: ID, p_accept: true });
    for (const error of ['forbidden', 'not_found', 'already_decided', 'client_limit', 'already_member', 'rate_limited', 'bad_phone', 'invalid']) {
      answer(rpc, { ok: false, error });
      expect(await repo.decide(ID, false), error).toEqual({ ok: true, value: { ok: false, error } });
    }
    for (const error of ['weird', 5, null, { x: 1 }]) {
      answer(rpc, { ok: false, error });
      expect(await repo.decide(ID, false), JSON.stringify(error)).toEqual({ ok: true, value: { ok: false, error: 'unknown' } });
    }
  });
  it('asks for the "accepted you" push after an accept only, and never waits for it', async () => {
    const rpc = vi.fn(() => Promise.resolve<{ data: unknown; error: unknown }>({ data: { ok: true }, error: null }));
    const invoke = vi.fn(() => Promise.resolve({ data: null, error: null }));
    const repo = new CoachingRepository({ rpc, functions: { invoke } } as unknown as SupabaseClient);
    expect(await repo.decide(ID, true)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(invoke).toHaveBeenCalledTimes(1);
    expect(invoke).toHaveBeenCalledWith('notify_members', { body: { coach_request_id: ID } });
    await repo.decide(ID, false);
    expect(invoke).toHaveBeenCalledTimes(1);
    rpc.mockResolvedValueOnce({ data: { ok: false, error: 'client_limit' }, error: null });
    await repo.decide(ID, true);
    expect(invoke).toHaveBeenCalledTimes(1);
  });
  it('an accept stays an accept when the push call rejects or throws', async () => {
    const rpc = vi.fn(() => Promise.resolve<{ data: unknown; error: unknown }>({ data: { ok: true }, error: null }));
    const rejecting = vi.fn(() => Promise.reject(new Error('offline')));
    const a = new CoachingRepository({ rpc, functions: { invoke: rejecting } } as unknown as SupabaseClient);
    expect(await a.decide(ID, true)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    const throwing = vi.fn(() => { throw new Error('boom'); });
    const b = new CoachingRepository({ rpc, functions: { invoke: throwing } } as unknown as SupabaseClient);
    expect(await b.decide(ID, true)).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(rejecting).toHaveBeenCalledTimes(1);
    expect(throwing).toHaveBeenCalledTimes(1);
  });
  it('treats an answer that is not {ok} at all as a server failure', async () => {
    const { rpc, repo } = rpcFake();
    for (const data of [null, 'ok', 5, [], {}, { ok: 'true' }]) {
      answer(rpc, data);
      expect(await repo.decide(ID, true), JSON.stringify(data)).toMatchObject({ ok: false, failure: { kind: 'server' } });
    }
  });
  it('makes a link: the code is checked, never echoed in an error', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true, code: 'K7QM3D2X', invite_id: ID });
    expect(await repo.createLink(GYM)).toEqual({ ok: true, value: { ok: true, value: 'K7QM3D2X' } });
    expect(rpc).toHaveBeenLastCalledWith('create_coach_link', { p_gym: GYM });
    answer(rpc, { ok: false, error: 'rate_limited' });
    expect(await repo.createLink(GYM)).toEqual({ ok: true, value: { ok: false, error: 'rate_limited' } });
    for (const code of ['k7qm3d2x', 'K7QM3D', 'K7QM3D2XX', 'K7QM0D2X', '<script>', 5, null, undefined]) {
      answer(rpc, { ok: true, code });
      const result = await repo.createLink(GYM);
      expect(result.ok, String(code)).toBe(false);
      expect(JSON.stringify(result)).not.toContain('script');
    }
  });
  it('pauses, reads the status, saves a phone and closes', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: true });
    await repo.pauseLink(GYM, true);
    expect(rpc).toHaveBeenLastCalledWith('pause_coach_link', { p_gym: GYM, p_paused: true });
    answer(rpc, { ok: true, has_link: true, paused: true, created_at: AT });
    expect(await repo.linkStatus(GYM)).toMatchObject({ ok: true, value: { hasLink: true, paused: true } });
    answer(rpc, { ok: false, error: 'forbidden' });
    expect(await repo.linkStatus(GYM)).toMatchObject({ ok: false });
    answer(rpc, { ok: true });
    await repo.setPhone(ID, '  010 1234 5678 ');
    expect(rpc).toHaveBeenLastCalledWith('set_client_phone', { p_membership: ID, p_phone: '010 1234 5678' });
    answer(rpc, { ok: true });
    await repo.setPhone(ID, '   ');
    expect(rpc).toHaveBeenLastCalledWith('set_client_phone', { p_membership: ID, p_phone: '' });
    answer(rpc, { ok: false, error: 'bad_phone' });
    expect(await repo.setPhone(ID, 'abc')).toEqual({ ok: true, value: { ok: false, error: 'bad_phone' } });
    answer(rpc, { ok: true, ended: 3 });
    expect(await repo.close(GYM)).toEqual({ ok: true, value: { ok: true, value: 3 } });
    expect(rpc).toHaveBeenLastCalledWith('close_coaching', { p_gym: GYM });
    answer(rpc, { ok: true, ended: -4 });
    expect(await repo.close(GYM)).toEqual({ ok: true, value: { ok: true, value: 0 } });
    answer(rpc, { ok: false, error: 'forbidden' });
    expect(await repo.close(GYM)).toEqual({ ok: true, value: { ok: false, error: 'forbidden' } });
  });
  it('reads the check-in days, dropping bad client rows', async () => {
    const { rpc, repo } = rpcFake();
    const other = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c22';
    answer(rpc, { ok: true, space_day: 5, clients: [{ membership_id: ID, weekday: 2 }, { membership_id: other, weekday: null }, { membership_id: 'bad', weekday: 1 }, { membership_id: ID.replace('11', '33'), weekday: 7 }, { membership_id: ID.replace('11', '44'), weekday: '3' }, 7] });
    const days = await repo.checkinDays(GYM);
    expect(rpc).toHaveBeenLastCalledWith('coach_checkin_days', { p_gym: GYM });
    expect(days).toEqual({ ok: true, value: { spaceDay: 5, clients: new Map([[ID, 2], [other, null]]) } });
    answer(rpc, { ok: true, space_day: 0, clients: 'nope' });
    expect(await repo.checkinDays(GYM)).toEqual({ ok: true, value: { spaceDay: 0, clients: new Map() } });
  });
  it('turns {ok:false} into not_found and a bad space day or answer into a failure', async () => {
    const { rpc, repo } = rpcFake();
    answer(rpc, { ok: false, error: 'not_found' });
    expect(await repo.checkinDays(GYM)).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    for (const bad of [7, -1, 2.5, '5', null]) {
      answer(rpc, { ok: true, space_day: bad, clients: [] });
      expect((await repo.checkinDays(GYM)).ok).toBe(false);
    }
    answer(rpc, 'garbage');
    expect((await repo.checkinDays(GYM)).ok).toBe(false);
  });
  it('makes no call for a bad gym id', async () => {
    const { rpc, repo } = rpcFake();
    expect(await repo.checkinDays("'; drop table x; --")).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
    expect(rpc).not.toHaveBeenCalled();
  });
  it('sends nothing for hostile input', async () => {
    const { rpc, repo } = rpcFake();
    expect((await repo.requests('nope')).ok).toBe(false);
    expect((await repo.clients("'; drop table x; --")).ok).toBe(false);
    expect((await repo.decide('x', true)).ok).toBe(false);
    expect((await repo.createLink('x')).ok).toBe(false);
    expect((await repo.pauseLink('x', true)).ok).toBe(false);
    expect((await repo.linkStatus('x')).ok).toBe(false);
    expect((await repo.close('x')).ok).toBe(false);
    expect((await repo.setPhone('x', '0101')).ok).toBe(false);
    expect(await repo.setPhone(ID, '1'.repeat(65))).toEqual({ ok: true, value: { ok: false, error: 'bad_phone' } });
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe('weekStart (Saturday 00:00, Cairo)', () => {
  const iso = (d: Date) => d.toISOString();
  it('a Friday belongs to the week that began the Saturday before', () => {
    // Fri 11 Dec 2026, 10:00 Cairo (UTC+2): the week began Sat 5 Dec 00:00 = 4 Dec 22:00 UTC.
    expect(iso(weekStart(new Date('2026-12-11T08:00:00Z')))).toBe('2026-12-04T22:00:00.000Z');
    // The last minute of Friday.
    expect(iso(weekStart(new Date('2026-12-11T21:59:59Z')))).toBe('2026-12-04T22:00:00.000Z');
  });
  it('Saturday 00:00 starts a new week, and a Saturday belongs to it', () => {
    expect(iso(weekStart(new Date('2026-12-11T22:00:00Z')))).toBe('2026-12-11T22:00:00.000Z');
    expect(iso(weekStart(new Date('2026-12-12T12:00:00Z')))).toBe('2026-12-11T22:00:00.000Z');
  });
  it('Sunday is the day after the start', () => {
    expect(iso(weekStart(new Date('2026-12-13T09:00:00Z')))).toBe('2026-12-11T22:00:00.000Z');
    expect(iso(weekStart(new Date('2026-12-17T09:00:00Z')))).toBe('2026-12-11T22:00:00.000Z');
  });
  it('uses Cairo time, not UTC: Friday 22:30 UTC is already Saturday in Cairo', () => {
    expect(iso(weekStart(new Date('2026-12-11T22:30:00Z')))).toBe('2026-12-11T22:00:00.000Z');
  });
  it('follows the Cairo DST change (summer time starts the last Friday of April, ends the last Thursday of October)', () => {
    // Winter: UTC+2. Fri 24 Apr 2026 12:00Z is summer time (+3) since 00:00 that day; the week began Sat 18 Apr 00:00 (+2) = 17 Apr 22:00Z.
    expect(iso(weekStart(new Date('2026-04-24T09:00:00Z')))).toBe('2026-04-17T22:00:00.000Z');
    // Sat 25 Apr 00:00 is +3 = 24 Apr 21:00Z.
    expect(iso(weekStart(new Date('2026-04-24T21:00:00Z')))).toBe('2026-04-24T21:00:00.000Z');
    expect(iso(weekStart(new Date('2026-04-26T09:00:00Z')))).toBe('2026-04-24T21:00:00.000Z');
    // Autumn: Sat 24 Oct 00:00 is +3 = 23 Oct 21:00Z; the clocks go back on Thu 29 Oct, so Sat 31 Oct 00:00 is +2 = 30 Oct 22:00Z.
    expect(iso(weekStart(new Date('2026-10-29T09:00:00Z')))).toBe('2026-10-23T21:00:00.000Z');
    expect(iso(weekStart(new Date('2026-10-30T22:00:00Z')))).toBe('2026-10-30T22:00:00.000Z');
    expect(iso(weekStart(new Date('2026-11-01T09:00:00Z')))).toBe('2026-10-30T22:00:00.000Z');
  });
});

describe('weekSummary', () => {
  const NOW = new Date('2026-12-16T09:00:00Z'); // Wed; the week began 2026-12-11T22:00Z
  const client = (n: number, last: string | null, over: Partial<CoachClient> = {}): CoachClient => ({ membershipId: `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`, name: `C${n}`, status: 'active', joinedAt: null, phone: null, sharesSolo: false, lastWorkoutAt: last === null ? null : new Date(last), hasPlan: true, ...over });
  it('counts the active clients who trained since the start, and sorts the rest longest ago first, never trained last', () => {
    const week = weekSummary(
      [
        client(1, '2026-12-14T10:00:00Z'),
        client(2, '2026-12-01T10:00:00Z'),
        client(3, null),
        client(4, '2026-12-10T10:00:00Z'),
        client(5, '2026-12-11T22:00:00Z'), // exactly at the start: trained
        client(6, '2026-12-11T21:59:59Z'), // a second before: did not
        client(7, null, { status: 'pending' }),
        client(8, '2026-12-01T10:00:00Z', { status: 'pending' }),
      ],
      NOW,
    );
    expect(week.total).toBe(5 + 1);
    expect(week.trained).toBe(2);
    expect(week.missed.map((c) => c.name)).toEqual(['C2', 'C4', 'C6', 'C3']);
  });
  it('is empty and calm with no clients, and with everyone trained', () => {
    expect(weekSummary([], NOW)).toEqual({ trained: 0, total: 0, missed: [] });
    const all = weekSummary([client(1, '2026-12-15T10:00:00Z')], NOW);
    expect(all).toMatchObject({ trained: 1, total: 1, missed: [] });
  });
});

describe('WhatsApp links', () => {
  it('uses the same phone rule as the follow-up links', () => {
    expect(clientWaLink('01012345678')).toBe('https://wa.me/201012345678');
    expect(clientWaLink('+20 101 234 5678')).toBe('https://wa.me/201012345678');
    expect(clientWaLink('٠١٠١٢٣٤٥٦٧٨')).toBe('https://wa.me/201012345678');
    expect(clientWaLink('+44 7700 900123')).toBe('https://wa.me/447700900123');
    for (const bad of [null, '', '   ', '0223456789', 'abc', '123', '01012345678; rm', '<script>']) expect(clientWaLink(bad), String(bad)).toBeNull();
  });
  it('shares a message through wa.me with the text encoded', () => {
    const url = shareWaLink(`Train with me on Azm: ${joinUrl('K7QM3D2X')}`);
    expect(url).toBe('https://wa.me/?text=Train%20with%20me%20on%20Azm%3A%20https%3A%2F%2Fazmm.pages.dev%2Fjoin%2FK7QM3D2X');
    expect(new URL(shareWaLink('a&b=c#d')).searchParams.get('text')).toBe('a&b=c#d');
  });
});

describe('routes of a coaching space', () => {
  const owner: Access & { kind?: 'gym' | 'coach' } = { role: 'owner', permissions: ALL_PERMISSIONS };
  const captain: Access & { kind?: 'gym' | 'coach' } = { role: 'captain', permissions: ALL_PERMISSIONS };
  const routes: Route[] = [
    { name: 'desk', gymId: GYM },
    { name: 'today', gymId: GYM },
    { name: 'followup', gymId: GYM },
    { name: 'alerts', gymId: GYM },
    { name: 'money', gymId: GYM },
    { name: 'requests', gymId: GYM },
    { name: 'announcements', gymId: GYM },
  ];
  it('opens /g/<id>/week as coach_week, and only that exact path', () => {
    expect(parsePath(`/g/${GYM}/week`)).toEqual({ name: 'coach_week', gymId: GYM });
    expect(parsePath(`/g/${GYM}/week/`)).toEqual({ name: 'coach_week', gymId: GYM });
    expect(pathOf({ name: 'coach_week', gymId: GYM })).toBe(`/g/${GYM}/week`);
    for (const bad of ['/g/x/week', `/g/${GYM}/week/extra`, `/g/${GYM.toUpperCase()}/week`]) expect(parsePath(bad).name, bad).toBe('not_found');
  });
  it('hides the desk, money and request pages from a coach (owner), and keeps them for a gym', () => {
    for (const route of routes) {
      expect(routeAllowed(route, { ...owner, kind: 'coach' }), route.name).toBe(false);
      expect(routeAllowed(route, { ...owner, kind: 'gym' }), route.name).toBe(true);
      expect(routeAllowed(route, owner), route.name).toBe(true);
    }
  });
  it('hides adding a captain from a coach, but not adding a trainee', () => {
    expect(routeAllowed({ name: 'add_members', gymId: GYM, role: 'captain' }, { ...owner, kind: 'coach' })).toBe(false);
    expect(routeAllowed({ name: 'add_members', gymId: GYM, role: 'trainee' }, { ...owner, kind: 'coach' })).toBe(true);
    expect(routeAllowed({ name: 'add_members', gymId: GYM, role: 'captain' }, owner)).toBe(true);
  });
  it('opens This week only for the owner of a coaching space', () => {
    const week: Route = { name: 'coach_week', gymId: GYM };
    expect(routeAllowed(week, { ...owner, kind: 'coach' })).toBe(true);
    expect(routeAllowed(week, { ...captain, kind: 'coach' })).toBe(false);
    expect(routeAllowed(week, { ...owner, kind: 'gym' })).toBe(false);
    expect(routeAllowed(week, owner)).toBe(false);
    expect(routeAllowed(week, captain)).toBe(false);
  });
  it('still opens the pages a coach uses', () => {
    for (const route of [{ name: 'members', gymId: GYM }, { name: 'member', gymId: GYM, memberId: ID }, { name: 'member_plan', gymId: GYM, memberId: ID }, { name: 'templates', gymId: GYM }, { name: 'exercises', gymId: GYM }, { name: 'activity', gymId: GYM }, { name: 'settings', gymId: GYM }] satisfies Route[]) {
      expect(routeAllowed(route, { ...owner, kind: 'coach' }), route.name).toBe(true);
    }
  });
});
