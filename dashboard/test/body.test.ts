import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { BodyRepository, METRICS, checkDraft, cleanNote, entryPayload, kindOf, latestAndChange, metricDef, metricsWithData, newEntryId, normalizeDigits, parseMetric, series, toBodyData, toEntry, toPhoto, type BodyDraft, type BodyEntry } from '../src/members/body';
import { makeI18n } from '../src/i18n';
import { failureText } from '../src/ui/memberText';

const MEMBERSHIP = 'a0000000-0000-4000-8000-000000000001';
const PERSON = 'b0000000-0000-4000-8000-000000000002';
const ENTRY = 'c0000000-0000-4000-8000-000000000003';
const PHOTO = 'd0000000-0000-4000-8000-000000000004';
const AT = '2026-12-10T12:00:00+00:00';
const NOW = new Date('2026-12-19T10:00:00Z');

const row = (over: Record<string, unknown> = {}) => ({ id: ENTRY, measured_at: AT, kind: 'manual', source: 'gym', weight_kg: 82.5, created_at: AT, updated_at: AT, ...over });
const draft = (over: Partial<BodyDraft> = {}): BodyDraft => ({ id: ENTRY, measuredAt: new Date('2026-12-18T12:00:00Z'), values: { weight_kg: 81.2 }, note: null, ...over });
const metric = (key: (typeof METRICS)[number]['key']) => metricDef(key);

describe('typed numbers', () => {
  it('turns Arabic-Indic and Persian digits and decimal separators into a plain number', () => {
    expect(normalizeDigits('٨٢٫٥')).toBe('82.5');
    expect(normalizeDigits('۸۲,۵')).toBe('82.5');
    expect(normalizeDigits(' 8 2 ')).toBe('82');
    expect(parseMetric('٨٢٫٥', metric('weight_kg'))).toEqual({ ok: true, value: 82.5 });
    expect(parseMetric('82,5', metric('weight_kg'))).toEqual({ ok: true, value: 82.5 });
    expect(parseMetric('٣٠٠٠', metric('bmr_kcal'))).toEqual({ ok: true, value: 3000 });
  });
  it('empty means not given', () => {
    expect(parseMetric('', metric('weight_kg'))).toEqual({ ok: true, value: null });
    expect(parseMetric('   ', metric('weight_kg'))).toEqual({ ok: true, value: null });
  });
  it('refuses letters, signs, exponents, huge numbers, markup and several dots', () => {
    for (const bad of ['abc', '-5', '+5', '1e9', '1e2', '1000000000000000', '<script>alert(1)</script>', '8.2.5', '82kg', '٨٢abc', 'Infinity', 'NaN', '0x10', '.5', '5.']) {
      expect(parseMetric(bad, metric('weight_kg')), bad).toEqual({ ok: false, problem: 'format' });
    }
  });
  it('checks the range of each metric, bounds included', () => {
    expect(parseMetric('20', metric('weight_kg'))).toEqual({ ok: true, value: 20 });
    expect(parseMetric('400', metric('weight_kg'))).toEqual({ ok: true, value: 400 });
    expect(parseMetric('19.9', metric('weight_kg'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('401', metric('weight_kg'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('0', metric('weight_kg'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('1.9', metric('body_fat_pct'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('76', metric('body_fat_pct'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('0', metric('inbody_score'))).toEqual({ ok: true, value: 0 });
    expect(parseMetric('101', metric('inbody_score'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('31', metric('visceral_fat'))).toEqual({ ok: false, problem: 'range' });
    expect(parseMetric('499', metric('bmr_kcal'))).toEqual({ ok: false, problem: 'range' });
  });
  it('refuses more decimals than the column keeps, but not trailing zeros', () => {
    expect(parseMetric('82.1234', metric('weight_kg'))).toEqual({ ok: false, problem: 'decimals' });
    expect(parseMetric('82.123', metric('weight_kg'))).toEqual({ ok: true, value: 82.123 });
    expect(parseMetric('20.55', metric('body_fat_pct'))).toEqual({ ok: false, problem: 'decimals' });
    expect(parseMetric('20.50', metric('body_fat_pct'))).toEqual({ ok: true, value: 20.5 });
    expect(parseMetric('12.5', metric('visceral_fat'))).toEqual({ ok: false, problem: 'whole' });
    expect(parseMetric('12.0', metric('visceral_fat'))).toEqual({ ok: true, value: 12 });
  });
});

describe('the note', () => {
  it('is trimmed, optional, at most 200 characters, without control characters', () => {
    expect(cleanNote('  after Ramadan  ')).toEqual({ ok: true, note: 'after Ramadan' });
    expect(cleanNote('   ')).toEqual({ ok: true, note: null });
    expect(cleanNote('x'.repeat(200)).ok).toBe(true);
    expect(cleanNote('x'.repeat(201)).ok).toBe(false);
    expect(cleanNote('x'.repeat(10_000)).ok).toBe(false);
    expect(cleanNote('a\nb').ok).toBe(false);
    expect(cleanNote('a\u0000b').ok).toBe(false);
    expect(cleanNote('<script>alert(1)</script>').ok).toBe(true);
  });
  it('counts characters, not UTF-16 units', () => {
    expect(cleanNote('😀'.repeat(200)).ok).toBe(true);
    expect(cleanNote('😀'.repeat(201)).ok).toBe(false);
  });
});

describe('a draft', () => {
  it('passes with one valid metric', () => {
    expect(checkDraft(draft(), NOW)).toBeNull();
  });
  it('needs an id, a date between 2015 and tomorrow, one metric, valid values and note', () => {
    expect(checkDraft(draft({ id: 'nope' }), NOW)).toBe('id');
    expect(checkDraft(draft({ measuredAt: new Date('2014-12-31T00:00:00Z') }), NOW)).toBe('date');
    expect(checkDraft(draft({ measuredAt: new Date('2026-12-22T00:00:00Z') }), NOW)).toBe('date');
    expect(checkDraft(draft({ measuredAt: new Date(Number.NaN) }), NOW)).toBe('date');
    expect(checkDraft(draft({ values: {} }), NOW)).toBe('empty');
    expect(checkDraft(draft({ values: { weight_kg: 1e9 } }), NOW)).toBe('value');
    expect(checkDraft(draft({ values: { weight_kg: Number.NaN } }), NOW)).toBe('value');
    expect(checkDraft(draft({ values: { visceral_fat: 12.5 } }), NOW)).toBe('value');
    expect(checkDraft(draft({ note: 'x'.repeat(201) }), NOW)).toBe('note');
    expect(checkDraft(draft({ note: '  ' }), NOW)).toBe('note');
  });
  it('is an InBody measurement when any InBody number is there', () => {
    expect(kindOf({ weight_kg: 80 })).toBe('manual');
    expect(kindOf({ weight_kg: 80, bmr_kcal: 1800 })).toBe('inbody');
    expect(kindOf({ inbody_score: 70 })).toBe('inbody');
  });
  it('is sent with only the keys the server allows for staff', () => {
    const payload = entryPayload(draft({ values: { weight_kg: 81.2, body_fat_pct: 18.5, bmr_kcal: 1800 }, note: 'after Ramadan' }));
    expect(payload).toEqual({ id: ENTRY, measured_at: '2026-12-18T12:00:00.000Z', kind: 'inbody', weight_kg: 81.2, body_fat_pct: 18.5, bmr_kcal: 1800, note: 'after Ramadan' });
    expect(payload).not.toHaveProperty('created_at');
    expect(payload).not.toHaveProperty('updated_at');
    expect(entryPayload(draft())).toEqual({ id: ENTRY, measured_at: '2026-12-18T12:00:00.000Z', kind: 'manual', weight_kg: 81.2 });
  });
  it('makes ids the server accepts', () => {
    expect(newEntryId()).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/);
    const c = globalThis.crypto;
    vi.stubGlobal('crypto', { getRandomValues: c.getRandomValues.bind(c) });
    expect(newEntryId()).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    vi.unstubAllGlobals();
  });
});

describe('parsing what the server sent', () => {
  it('parses an entry', () => {
    expect(toEntry(row({ body_fat_pct: 19.5, note: 'morning' }))).toEqual({ id: ENTRY, measuredAt: new Date(AT), kind: 'manual', source: 'gym', values: { weight_kg: 82.5, body_fat_pct: 19.5 }, note: 'morning' });
    expect(toEntry(row({ kind: 'inbody', source: 'self', bmr_kcal: 1800 }))).toMatchObject({ kind: 'inbody', source: 'self', values: { weight_kg: 82.5, bmr_kcal: 1800 } });
  });
  it('skips what does not parse and drops numbers outside their range', () => {
    expect(toEntry(null)).toBeNull();
    expect(toEntry('x')).toBeNull();
    expect(toEntry([])).toBeNull();
    expect(toEntry(row({ id: 'bad' }))).toBeNull();
    expect(toEntry(row({ measured_at: 'yesterday' }))).toBeNull();
    expect(toEntry(row({ source: 'admin' }))).toBeNull();
    expect(toEntry(row({ source: undefined }))).toBeNull();
    expect(toEntry(row({ weight_kg: undefined }))).toBeNull();
    expect(toEntry(row({ weight_kg: '82.5' }))).toBeNull();
    expect(toEntry(row({ weight_kg: 1e9 }))).toBeNull();
    expect(toEntry(row({ weight_kg: Number.POSITIVE_INFINITY }))).toBeNull();
    expect(toEntry(row({ weight_kg: 82.5, waist_cm: -3, chest_cm: 'x' }))?.values).toEqual({ weight_kg: 82.5 });
    expect(toEntry(row({ note: 'a\u0000b' }))?.note).toBeNull();
    expect(toEntry(row({ note: 5 }))?.note).toBeNull();
    expect(toEntry(row({ kind: 'weird' }))?.kind).toBe('manual');
  });
  it('shows nothing when the member has not shared, whatever else came', () => {
    expect(toBodyData({ shared: false, photos: true, entries: [row()] })).toEqual({ shared: false, photos: false, entries: [] });
    expect(toBodyData(null)).toEqual({ shared: false, photos: false, entries: [] });
    expect(toBodyData('x')).toEqual({ shared: false, photos: false, entries: [] });
    expect(toBodyData({ shared: 'true' }).shared).toBe(false);
  });
  it('sorts oldest first, drops duplicates and bad rows', () => {
    const other = 'c0000000-0000-4000-8000-000000000009';
    const data = toBodyData({ shared: true, photos: true, entries: [row({ id: other, measured_at: '2026-12-12T12:00:00Z' }), row(), row(), { nope: 1 }, 7] });
    expect(data.shared).toBe(true);
    expect(data.photos).toBe(true);
    expect(data.entries.map((e) => e.id)).toEqual([ENTRY, other]);
    expect(toBodyData({ shared: true, entries: 'x' })).toEqual({ shared: true, photos: false, entries: [] });
  });
  it('parses a photo row and skips the rest', () => {
    expect(toPhoto({ id: PHOTO, person_id: PERSON, entry_id: ENTRY, pose: 'front', created_at: AT })).toEqual({ id: PHOTO, personId: PERSON, entryId: ENTRY, pose: 'front', createdAt: new Date(AT) });
    for (const bad of [null, {}, { id: PHOTO, person_id: PERSON, entry_id: ENTRY, pose: 'selfie', created_at: AT }, { id: '../x', person_id: PERSON, entry_id: ENTRY, pose: 'front', created_at: AT }, { id: PHOTO, person_id: PERSON, entry_id: ENTRY, pose: 'front', created_at: 'x' }]) expect(toPhoto(bad)).toBeNull();
  });
});

describe('series for the chart', () => {
  const e = (id: string, at: string, values: BodyEntry['values']): BodyEntry => ({ id, measuredAt: new Date(at), kind: 'manual', source: 'self', values, note: null });
  const entries = [
    e('1', '2025-06-01T10:00:00Z', { weight_kg: 90 }),
    e('2', '2026-10-01T10:00:00Z', { weight_kg: 86, waist_cm: 95 }),
    e('3', '2026-11-25T10:00:00Z', { weight_kg: 84.2 }),
    e('4', '2026-12-15T10:00:00Z', { weight_kg: 81 }),
  ];
  it('lists metrics that have data, weight first', () => {
    expect(metricsWithData(entries).map((m) => m.key)).toEqual(['weight_kg', 'waist_cm']);
    expect(metricsWithData([])).toEqual([]);
  });
  it('cuts to the range', () => {
    expect(series(entries, 'weight_kg', '1m', NOW).map((p) => p.value)).toEqual([84.2, 81]);
    expect(series(entries, 'weight_kg', '3m', NOW).map((p) => p.value)).toEqual([86, 84.2, 81]);
    expect(series(entries, 'weight_kg', '1y', NOW).map((p) => p.value)).toEqual([86, 84.2, 81]);
    expect(series(entries, 'weight_kg', 'all', NOW).map((p) => p.value)).toEqual([90, 86, 84.2, 81]);
    expect(series(entries, 'waist_cm', '1m', NOW)).toEqual([]);
  });
  it('gives the latest value and the change, rounded to the metric', () => {
    const points = series(entries, 'weight_kg', '3m', NOW);
    expect(latestAndChange(points, metric('weight_kg'))).toMatchObject({ latest: { value: 81 }, change: -5 });
    expect(latestAndChange(points.slice(1), metric('weight_kg'))?.change).toBe(-3.2);
    expect(latestAndChange(points.slice(2), metric('weight_kg'))?.change).toBeNull();
    expect(latestAndChange([], metric('weight_kg'))).toBeNull();
  });
});

type Reply = { data: unknown; error: unknown };
function rpcFake(reply: Reply = { data: null, error: null }) {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>?]) => Promise.resolve(reply));
  return { rpc, repo: new BodyRepository({ rpc } as unknown as SupabaseClient) };
}

describe('BodyRepository', () => {
  it('reads the entries with the membership id only', async () => {
    const f = rpcFake({ data: { shared: true, photos: false, entries: [row()] }, error: null });
    const result = await f.repo.entriesFor(MEMBERSHIP);
    expect(f.rpc).toHaveBeenCalledWith('get_body_entries_for', { p_membership_id: MEMBERSHIP });
    expect(result.ok && result.value.entries).toHaveLength(1);
  });
  it('refuses a bad id before any request', async () => {
    const f = rpcFake();
    expect(await f.repo.entriesFor("x' or 1=1")).toEqual({ ok: false, failure: { kind: 'not_found' } });
    expect(await f.repo.save('nope', draft())).toEqual({ ok: false, failure: { kind: 'not_found' } });
    expect(await f.repo.remove(MEMBERSHIP, 'nope')).toEqual({ ok: false, failure: { kind: 'not_found' } });
    expect(f.rpc).not.toHaveBeenCalled();
  });
  it('saves with the exact payload and keeps nothing else', async () => {
    const f = rpcFake({ data: { id: ENTRY, status: 'stored' }, error: null });
    expect((await f.repo.save(MEMBERSHIP, draft({ note: 'hello' }))).ok).toBe(true);
    expect(f.rpc).toHaveBeenCalledWith('save_body_entry_for', { p_membership_id: MEMBERSHIP, p_entry: { id: ENTRY, measured_at: '2026-12-18T12:00:00.000Z', kind: 'manual', weight_kg: 81.2, note: 'hello' } });
  });
  it('does not send an invalid draft', async () => {
    const f = rpcFake();
    for (const bad of [draft({ values: {} }), draft({ values: { weight_kg: 1e9 } }), draft({ note: 'x'.repeat(10_000) }), draft({ measuredAt: new Date('2999-01-01T00:00:00Z') })]) {
      expect(await f.repo.save(MEMBERSHIP, bad)).toEqual({ ok: false, failure: { kind: 'invalid', reason: 'invalid_body_entry' } });
    }
    expect(f.rpc).not.toHaveBeenCalled();
  });
  it('deletes with { id, deleted: true }', async () => {
    const f = rpcFake({ data: { id: ENTRY, status: 'deleted' }, error: null });
    expect((await f.repo.remove(MEMBERSHIP, ENTRY)).ok).toBe(true);
    expect(f.rpc).toHaveBeenCalledWith('save_body_entry_for', { p_membership_id: MEMBERSHIP, p_entry: { id: ENTRY, deleted: true } });
  });
  it('maps the server errors to kinds with a stable reason, never its text', async () => {
    const t = makeI18n('en').t;
    const cases: [string, string, string, string][] = [
      ['42501', 'forbidden', 'forbidden', 'forbidden'],
      ['42501', 'not_shared', 'forbidden', 'not_shared'],
      ['22023', 'invalid_body_entry', 'invalid', 'invalid_body_entry'],
      ['22023', 'too_many_body_entries', 'invalid', 'too_many_body_entries'],
    ];
    for (const [code, message, kind, reason] of cases) {
      const f = rpcFake({ data: null, error: { code, message } });
      const result = await f.repo.save(MEMBERSHIP, draft());
      expect(result).toEqual({ ok: false, failure: { kind, reason } });
      if (!result.ok) expect(failureText(t, result.failure)).not.toContain(message === 'forbidden' ? 'zzz' : message);
    }
    const down = await rpcFake({ data: null, error: { name: 'TypeError', message: 'Failed to fetch' } }).repo.entriesFor(MEMBERSHIP);
    expect(down).toEqual({ ok: false, failure: { kind: 'offline' } });
  });
  it('says each new refusal in both languages', () => {
    for (const lang of ['en', 'ar'] as const) {
      const t = makeI18n(lang).t;
      const texts = ['not_shared', 'invalid_body_entry', 'too_many_body_entries'].map((reason) => failureText(t, { kind: 'invalid', reason }));
      expect(new Set(texts).size).toBe(3);
      expect(texts.every((x) => x !== t('fail.invalid') && x !== t('fail.server'))).toBe(true);
    }
  });

  it('reads photo rows of the given entries only, never deleted ones', async () => {
    const calls: [string, unknown[]][] = [];
    const builder: Record<string, unknown> = {};
    for (const name of ['select', 'in', 'is', 'order', 'limit', 'overrideTypes']) builder[name] = (...args: unknown[]) => { calls.push([name, args]); return builder; };
    builder.then = (resolve: (v: unknown) => void) => { resolve({ data: [{ id: PHOTO, person_id: PERSON, entry_id: ENTRY, pose: 'side', created_at: AT }, { id: 'bad' }], error: null }); };
    const from = vi.fn(() => builder);
    const repo = new BodyRepository({ from } as unknown as SupabaseClient);
    const result = await repo.photosFor([ENTRY, ENTRY, 'x', "1' or '1'='1"]);
    expect(from).toHaveBeenCalledWith('body_photos');
    expect(calls.find(([n]) => n === 'in')?.[1]).toEqual(['entry_id', [ENTRY]]);
    expect(calls.find(([n]) => n === 'is')?.[1]).toEqual(['deleted_at', null]);
    expect(result.ok && result.value).toEqual([{ id: PHOTO, personId: PERSON, entryId: ENTRY, pose: 'side', createdAt: new Date(AT) }]);
    expect(await repo.photosFor([])).toEqual({ ok: true, value: [] });
    expect(from).toHaveBeenCalledTimes(1);
  });

  it('signs a photo for 120 seconds, only from ids', async () => {
    const createSignedUrl = vi.fn(() => Promise.resolve({ data: { signedUrl: 'https://abcdefghijklmnopqrst.supabase.co/storage/v1/object/sign/body-photos/p/x.jpg?token=t' }, error: null }));
    const bucket = vi.fn(() => ({ createSignedUrl }));
    const repo = new BodyRepository({ storage: { from: bucket } } as unknown as SupabaseClient);
    const result = await repo.signedPhotoUrl(PERSON, PHOTO);
    expect(bucket).toHaveBeenCalledWith('body-photos');
    expect(createSignedUrl).toHaveBeenCalledWith(`${PERSON}/${PHOTO}.jpg`, 120);
    expect(result.ok && result.value.startsWith('https://')).toBe(true);
    for (const [p, ph] of [['../other', PHOTO], [PERSON, '../../x'], [PERSON, `${PHOTO}.jpg?x=1`]] as const) expect((await repo.signedPhotoUrl(p, ph)).ok).toBe(false);
    expect(createSignedUrl).toHaveBeenCalledTimes(1);
  });
  it('refuses an answer that is not an https URL, and maps a storage error', async () => {
    const mk = (answer: unknown) => new BodyRepository({ storage: { from: () => ({ createSignedUrl: () => Promise.resolve(answer) }) } } as unknown as SupabaseClient);
    expect((await mk({ data: { signedUrl: 'javascript:alert(1)' }, error: null }).signedPhotoUrl(PERSON, PHOTO)).ok).toBe(false);
    expect((await mk({ data: null, error: null }).signedPhotoUrl(PERSON, PHOTO)).ok).toBe(false);
    expect(await mk({ data: null, error: { status: 403, message: 'denied' } }).signedPhotoUrl(PERSON, PHOTO)).toEqual({ ok: false, failure: { kind: 'forbidden' } });
  });
});
