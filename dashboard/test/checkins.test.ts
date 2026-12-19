import type { SupabaseClient } from '@supabase/supabase-js';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { replyProblem, toBodySnapshot, toCheckin, toWeekCheckin, weekdayOf } from '../src/coaching/checkins';
import { CoachingRepository } from '../src/coaching/coaching';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const M = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const C = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c22';
const P = '2b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c33';
const PH = ['3b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c01', '3b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c02', '3b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c03'];
const AT = '2026-12-13T10:15:00.123456+00:00';

const weekRow = (over: Record<string, unknown> = {}) => ({ membership_id: M, week_start: '2026-12-12', due: '2026-12-18', state: 'submitted', checkin_id: C, ...over });
const row = (over: Record<string, unknown> = {}) => ({ id: C, person_id: P, membership_id: M, week_start: '2026-12-12', submitted_at: AT, mood: 4, energy: 3, sleep: 5, hunger: 2, adherence: 80, notes: 'Felt good\nSlept well', body: { v: 1, weight_kg: 81.456, waist_cm: 90 }, photo_ids: [PH[0]], coach_reply: null, replied_at: null, seen_by_coach_at: null, ...over });

describe('check-in parsing', () => {
  it('parses a week row and drops the ones that do not add up', () => {
    expect(toWeekCheckin(weekRow())).toEqual({ membershipId: M, weekStart: '2026-12-12', due: '2026-12-18', state: 'submitted', checkinId: C });
    expect(toWeekCheckin(weekRow({ state: 'open', checkin_id: null }))).toMatchObject({ state: 'open', checkinId: null });
    for (const bad of [null, 5, [], {}, weekRow({ membership_id: 'x' }), weekRow({ week_start: '2026-02-31' }), weekRow({ due: 'Friday' }), weekRow({ state: 'SUBMITTED' }), weekRow({ state: 'done' }), weekRow({ checkin_id: null }), weekRow({ state: 'open' }), weekRow({ checkin_id: 'nope' })]) {
      expect(toWeekCheckin(bad), JSON.stringify(bad)).toBeNull();
    }
  });
  it('parses a check-in', () => {
    expect(toCheckin(row())).toMatchObject({ id: C, personId: P, membershipId: M, weekStart: '2026-12-12', mood: 4, energy: 3, sleep: 5, hunger: 2, adherence: 80, notes: 'Felt good\nSlept well', photoIds: [PH[0]], reply: null, seenAt: null });
    expect(toCheckin(row({ energy: null, sleep: null, hunger: null, adherence: null, notes: null, body: null, photo_ids: [] }))).toMatchObject({ energy: null, adherence: null, notes: null, body: null, photoIds: [] });
  });
  it('drops a row with a bad id, date or mood, and bad fields become none', () => {
    for (const bad of [null, {}, row({ id: 'x' }), row({ person_id: null }), row({ membership_id: 7 }), row({ week_start: '12/12/2026' }), row({ submitted_at: 'later' }), row({ mood: 0 }), row({ mood: 6 }), row({ mood: 3.5 }), row({ mood: '3' })]) {
      expect(toCheckin(bad), JSON.stringify(bad)).toBeNull();
    }
    const c = toCheckin(row({ energy: 9, sleep: '5', hunger: -1, adherence: 85, notes: 42, coach_reply: {}, replied_at: 'x', seen_by_coach_at: 'x' }));
    expect(c).toMatchObject({ energy: null, sleep: null, hunger: null, adherence: null, notes: null, reply: null, repliedAt: null, seenAt: null });
  });
  it('keeps only known numeric body keys inside their range', () => {
    const snap = toBodySnapshot({ v: 1, measured_at: AT, weight_kg: 81.5, waist_cm: '90', hips_cm: 9999, evil: 5, note: 'secret', body_fat_pct: 20, arm_cm: Number.NaN, kind: 'manual' });
    expect(snap?.values).toEqual({ weight_kg: 81.5, body_fat_pct: 20 });
    expect(snap?.measuredAt).toEqual(new Date(AT));
    for (const bad of [null, 5, 'x', [], {}, { evil: 1 }, { weight_kg: 'heavy' }]) expect(toBodySnapshot(bad), JSON.stringify(bad)).toBeNull();
  });
  it('keeps at most three distinct photo uuids', () => {
    expect(toCheckin(row({ photo_ids: [PH[0], PH[0], 'nope', 7, PH[1], PH[2], 'cccccccc-0000-4000-8000-000000000009'] }))?.photoIds).toEqual(PH);
    expect(toCheckin(row({ photo_ids: 'x' }))?.photoIds).toEqual([]);
  });
  it('strips bidi controls from text and cuts it at 1000 characters; hostile markup stays text', () => {
    const rlo = String.fromCharCode(0x202e);
    const c = toCheckin(row({ notes: `a${rlo}b<img src=x onerror=alert(1)>`, coach_reply: 'x'.repeat(1500) }));
    expect(c?.notes).toBe('ab<img src=x onerror=alert(1)>');
    expect(Array.from(c?.reply ?? '')).toHaveLength(1000);
    expect(toCheckin(row({ notes: `${rlo}   ` }))?.notes).toBeNull();
  });
  it('reads the weekday of a due date', () => {
    expect(weekdayOf('2026-12-18')).toBe(5);
    expect(weekdayOf('2026-12-12')).toBe(6);
    expect(weekdayOf('2026-12-13')).toBe(0);
    expect(weekdayOf('nope')).toBeNull();
  });
});

describe('the reply rule', () => {
  it('refuses empty, too long, control and bidi characters, and allows new lines', () => {
    expect(replyProblem('')).toBe('empty');
    expect(replyProblem('  \n ')).toBe('empty');
    expect(replyProblem('x'.repeat(1000))).toBeNull();
    expect(replyProblem('x'.repeat(1001))).toBe('too_long');
    expect(replyProblem('ok\nsecond line')).toBeNull();
    expect(replyProblem('a\u0000b')).toBe('bad_chars');
    expect(replyProblem('a\u0007b')).toBe('bad_chars');
    expect(replyProblem(`a${String.fromCharCode(0x202e)}b`)).toBe('bad_chars');
    expect(replyProblem(`a${String.fromCharCode(0x2066)}b`)).toBe('bad_chars');
    expect(replyProblem('<img src=x onerror=alert(1)> \'; drop table coach_checkins; --')).toBeNull();
    expect(replyProblem('أهلا يا بطل 💪')).toBeNull();
  });
});

describe('check-in routes', () => {
  it('parses and builds the Check-ins tab path, with or without a week', () => {
    expect(parsePath(`/g/${GYM}/members/${M}/checkins`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'checkins' });
    expect(parsePath(`/g/${GYM}/members/${M}/checkins/2026-12-12`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'checkins', week: '2026-12-12' });
    expect(parsePath(`/g/${GYM}/members/${M}/checkins/2026-02-31`)).toEqual({ name: 'member', gymId: GYM, memberId: M, tab: 'checkins' });
    expect(parsePath(`/g/${GYM}/members/${M}/checkins/<script>`)).toEqual({ name: 'not_found' });
    expect(parsePath(`/g/${GYM}/members/nope/checkins`)).toEqual({ name: 'not_found' });
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M, tab: 'checkins', week: '2026-12-12' })).toBe(`/g/${GYM}/members/${M}/checkins/2026-12-12`);
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M, tab: 'checkins', week: 'x/../y' })).toBe(`/g/${GYM}/members/${M}/checkins`);
    expect(pathOf({ name: 'member', gymId: GYM, memberId: M })).toBe(`/g/${GYM}/members/${M}`);
  });
});

type Answer = { data: unknown; error: unknown };

function fake() {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>?]) => Promise.resolve<Answer>({ data: null, error: null }));
  const chain = { select: vi.fn(), eq: vi.fn(), in: vi.fn(), order: vi.fn(), limit: vi.fn() };
  let result: Answer = { data: [], error: null };
  for (const k of ['select', 'eq', 'in', 'order'] as const) chain[k].mockReturnValue(chain);
  chain.limit.mockImplementation(() => Promise.resolve(result));
  // `in` ends the chain for the seen read; `limit` for the list.
  chain.in.mockImplementation(() => Promise.resolve(result));
  const from = vi.fn(() => chain);
  const createSignedUrls = vi.fn((...[,]: [string[], number]) => Promise.resolve<Answer>({ data: [], error: null }));
  const bucket = vi.fn(() => ({ createSignedUrls }));
  const repo = new CoachingRepository({ rpc, from, storage: { from: bucket } } as unknown as SupabaseClient);
  return { rpc, from, chain, createSignedUrls, bucket, repo, setResult: (r: Answer) => { result = r; } };
}

afterEach(() => { vi.restoreAllMocks(); });

describe('CoachingRepository check-ins', () => {
  it('reads the week states, drops bad rows, and marks the unseen ones', async () => {
    const f = fake();
    const C2 = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c44';
    const M2 = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c55';
    f.rpc.mockResolvedValueOnce({ data: [weekRow(), weekRow({ membership_id: M2, checkin_id: C2 }), weekRow({ state: 'bogus' }), { nope: 1 }, weekRow({ membership_id: '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c66', state: 'missed', checkin_id: null })], error: null });
    f.setResult({ data: [{ id: C, seen_by_coach_at: null }, { id: C2, seen_by_coach_at: AT }], error: null });
    const result = await f.repo.weekStates(GYM);
    expect(f.rpc).toHaveBeenCalledWith('coach_week_checkins', { p_gym: GYM });
    expect(f.from).toHaveBeenCalledWith('coach_checkins');
    expect(f.chain.select).toHaveBeenCalledWith('id, seen_by_coach_at');
    expect(f.chain.in).toHaveBeenCalledWith('id', [C, C2]);
    expect(result.ok && result.value.map((s) => [s.state, s.unseen])).toEqual([['submitted', true], ['submitted', false], ['missed', false]]);
  });
  it('still shows the week when the seen read fails, and fails when the states fail', async () => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: [weekRow()], error: null });
    f.setResult({ data: null, error: { code: 'XX000', message: 'boom' } });
    const result = await f.repo.weekStates(GYM);
    expect(result.ok && result.value[0]?.unseen).toBe(false);
    f.rpc.mockResolvedValueOnce({ data: null, error: new TypeError('Failed to fetch') });
    expect(await f.repo.weekStates(GYM)).toMatchObject({ ok: false, failure: { kind: 'offline' } });
    expect(await f.repo.weekStates('nope')).toMatchObject({ ok: false, failure: { kind: 'not_found' } });
  });
  it('reads a client\'s check-ins with named columns, newest first, and keeps only that client\'s rows', async () => {
    const f = fake();
    f.setResult({ data: [row(), row({ id: 'bad' }), row({ membership_id: '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c99', id: '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c77' })], error: null });
    const result = await f.repo.clientCheckins(M);
    expect(f.from).toHaveBeenCalledWith('coach_checkins');
    expect(String(f.chain.select.mock.calls[0]?.[0])).not.toContain('*');
    expect(String(f.chain.select.mock.calls[0]?.[0])).toContain('seen_by_coach_at');
    expect(f.chain.eq).toHaveBeenCalledWith('membership_id', M);
    expect(f.chain.order).toHaveBeenCalledWith('week_start', { ascending: false });
    expect(f.chain.limit).toHaveBeenCalledWith(12);
    expect(result.ok && result.value.map((c) => c.id)).toEqual([C]);
    expect(await f.repo.clientCheckins('x')).toMatchObject({ ok: false });
  });
  it('replies with the trimmed text, and refuses a bad reply before any call', async () => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: { ok: true }, error: null });
    expect(await f.repo.reply(C, '  Great week  ')).toEqual({ ok: true, value: { ok: true, value: undefined } });
    expect(f.rpc).toHaveBeenCalledWith('reply_checkin', { p_checkin: C, p_text: 'Great week' });
    f.rpc.mockClear();
    for (const bad of ['', '   ', 'x'.repeat(1001), 'a\u0000', `a${String.fromCharCode(0x202e)}`]) {
      expect(await f.repo.reply(C, bad), JSON.stringify(bad.length)).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    }
    expect(await f.repo.reply('nope', 'hi')).toMatchObject({ ok: false, failure: { kind: 'invalid' } });
    expect(f.rpc).not.toHaveBeenCalled();
  });
  it('maps the error words of the server to the coaching errors', async () => {
    const f = fake();
    for (const [word, want] of [['not_found', 'not_found'], ['invalid', 'invalid'], ['forbidden', 'forbidden'], ['weird', 'unknown']] as const) {
      f.rpc.mockResolvedValueOnce({ data: { ok: false, error: word }, error: null });
      expect(await f.repo.reply(C, 'hi'), word).toEqual({ ok: true, value: { ok: false, error: want } });
    }
    f.rpc.mockResolvedValueOnce({ data: 'garbage', error: null });
    expect(await f.repo.reply(C, 'hi')).toMatchObject({ ok: false, failure: { kind: 'server' } });
  });
  it('marks a check-in seen without waiting, and never throws', async () => {
    const f = fake();
    f.repo.markSeen(C);
    expect(f.rpc).toHaveBeenCalledWith('mark_checkin_seen', { p_checkin: C });
    f.rpc.mockClear();
    f.repo.markSeen('nope');
    expect(f.rpc).not.toHaveBeenCalled();
    f.rpc.mockRejectedValueOnce(new Error('offline'));
    f.repo.markSeen(C);
    f.rpc.mockImplementationOnce(() => { throw new Error('sync'); });
    expect(() => { f.repo.markSeen(C); }).not.toThrow();
    await Promise.resolve();
  });
  it('sets a client\'s day and the space\'s day, refusing bad weekdays before any call', async () => {
    const f = fake();
    f.rpc.mockResolvedValue({ data: { ok: true }, error: null });
    expect(await f.repo.setClientDay(M, 6)).toMatchObject({ ok: true, value: { ok: true } });
    expect(f.rpc).toHaveBeenLastCalledWith('set_checkin_day', { p_membership: M, p_weekday: 6 });
    await f.repo.setClientDay(M, null);
    expect(f.rpc).toHaveBeenLastCalledWith('set_checkin_day', { p_membership: M, p_weekday: null });
    await f.repo.setSpaceDay(GYM, 0);
    expect(f.rpc).toHaveBeenLastCalledWith('set_space_checkin_day', { p_gym: GYM, p_weekday: 0 });
    f.rpc.mockClear();
    for (const bad of [7, -1, 2.5, Number.NaN]) {
      expect(await f.repo.setClientDay(M, bad)).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
      expect(await f.repo.setSpaceDay(GYM, bad)).toEqual({ ok: true, value: { ok: false, error: 'invalid' } });
    }
    expect(await f.repo.setClientDay('nope', 1)).toMatchObject({ ok: false });
    expect(await f.repo.setSpaceDay('nope', 1)).toMatchObject({ ok: false });
    expect(f.rpc).not.toHaveBeenCalled();
  });
  it('signs photo URLs for 60 seconds, only for validated ids, and marks the ones that fail', async () => {
    const f = fake();
    f.createSignedUrls.mockResolvedValueOnce({
      data: [
        { error: null, path: `${P}/${PH[0]}.jpg`, signedUrl: 'https://x.supabase.co/storage/v1/object/sign/body-photos/a?token=1' },
        { error: 'Object not found', path: `${P}/${PH[1]}.jpg`, signedUrl: null },
        { error: null, path: `${P}/${PH[2]}.jpg`, signedUrl: 'http://insecure.example/a' },
      ],
      error: null,
    });
    const result = await f.repo.photoUrls(P, PH);
    expect(f.bucket).toHaveBeenCalledWith('body-photos');
    expect(f.createSignedUrls).toHaveBeenCalledWith(PH.map((p) => `${P}/${p}.jpg`), 60);
    expect(result).toEqual({ ok: true, value: ['https://x.supabase.co/storage/v1/object/sign/body-photos/a?token=1', null, null] });
    f.createSignedUrls.mockClear();
    for (const [person, ids] of [['nope', PH], [P, ['../../etc/passwd']], [P, []], [P, [...PH, PH[0] ?? '']], [P, [`${PH[0]}.jpg`]]] as const) {
      expect(await f.repo.photoUrls(person, ids)).toMatchObject({ ok: false });
    }
    expect(f.createSignedUrls).not.toHaveBeenCalled();
    f.createSignedUrls.mockResolvedValueOnce({ data: null, error: new TypeError('Failed to fetch') });
    expect(await f.repo.photoUrls(P, [PH[0] ?? ''])).toMatchObject({ ok: false, failure: { kind: 'offline' } });
  });
  it('never writes a URL, a path or an id to the console', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((m) => vi.spyOn(console, m).mockImplementation(() => undefined));
    const f = fake();
    f.createSignedUrls.mockResolvedValueOnce({ data: [{ error: null, path: `${P}/${PH[0]}.jpg`, signedUrl: 'https://x.supabase.co/sign?token=secret' }], error: null });
    await f.repo.photoUrls(P, [PH[0] ?? '']);
    f.createSignedUrls.mockResolvedValueOnce({ data: null, error: { message: `failed ${P}/${PH[0]}.jpg` } });
    await f.repo.photoUrls(P, [PH[0] ?? '']);
    f.rpc.mockResolvedValueOnce({ data: { ok: true }, error: null });
    await f.repo.reply(C, 'private words');
    for (const spy of spies) expect(spy).not.toHaveBeenCalled();
  });
});
