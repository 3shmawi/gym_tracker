/* eslint-disable @typescript-eslint/no-explicit-any */
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { functionFailure, MediaRepository, toGymMedia, toShelf, toUploaded } from '../src/exercises/media';
import { saveFailureKey } from '../src/exercises/useGymMedia';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const ID = '0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f';
const ID2 = '11111111-2222-4333-8444-555555555555';
const SHELF = `gym-pictures/${ID}`;
const row = (over: Record<string, unknown> = {}) => ({ id: ID, public_id: SHELF, width: 1200, height: 800, bytes: 150_000, created_at: '2026-12-20T10:00:00Z', used_by: 2, ...over });

/** A Response-like answer of a non-2xx function call, as supabase-js's FunctionsHttpError holds it. */
const httpError = (status: number, body: unknown) => ({ name: 'FunctionsHttpError', context: { status, json: () => (body === undefined ? Promise.reject(new Error('no json')) : Promise.resolve(body)) } });

function client(parts: { rpc?: (name: string, args: unknown) => any; invoke?: (name: string, opts: any) => any }) {
  const rpc = vi.fn(parts.rpc ?? (() => ({ data: [], error: null })));
  const invoke = vi.fn(parts.invoke ?? (() => ({ data: null, error: null })));
  const supabase = { rpc, functions: { invoke } } as unknown as SupabaseClient;
  return { repo: new MediaRepository(supabase), rpc, invoke };
}

describe('the gym\'s picture lists keep shelf pictures', () => {
  it('load keeps library and shelf ids, drops anything else', () => {
    const media = toGymMedia(
      [
        { exercise_id: 'ex-abc12', public_id: SHELF, position: 1 },
        { exercise_id: 'ex-abc12', public_id: 'exercises/ek-0055-tension', position: 2 },
        { exercise_id: 'ex-abc12', public_id: 'gym-pictures/../x', position: 3 },
        { exercise_id: 'ex-abc12', public_id: 'https://evil.example/x.png', position: 4 },
        { exercise_id: 'ex-abc12', public_id: `GYM-PICTURES/${ID}`, position: 5 },
      ],
      [],
    );
    expect(media.pictures.get('ex-abc12')).toEqual([SHELF, 'exercises/ek-0055-tension']);
  });
});

describe('saving with shelf pictures', () => {
  it('calls set_gym_exercise_pictures with both kinds in order', async () => {
    const { repo, rpc } = client({ rpc: () => ({ data: null, error: null }) });
    const result = await repo.savePictures(GYM, 'ex-abc12', [SHELF, 'exercises/ek-0055-tension']);
    expect(result.ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('set_gym_exercise_pictures', { p_gym_id: GYM, p_exercise_id: 'ex-abc12', p_public_ids: [SHELF, 'exercises/ek-0055-tension'] });
  });

  it('refuses a hostile id before any request', async () => {
    const { repo, rpc } = client({});
    for (const bad of ['gym-pictures/../x', `GYM-PICTURES/${ID}`, `https://res.cloudinary.com/x/${SHELF}`]) {
      const r = await repo.savePictures(GYM, 'ex-abc12', [bad]);
      expect(!r.ok && r.failure.kind).toBe('invalid');
    }
    expect(rpc).not.toHaveBeenCalled();
  });

  it('maps reload_needed (22023) to the "Reload the page" message', async () => {
    const { repo } = client({ rpc: () => ({ data: null, error: { code: '22023', message: 'reload_needed' } }) });
    const r = await repo.savePictures(GYM, 'ex-abc12', [SHELF]);
    expect(r.ok).toBe(false);
    if (!r.ok) expect(saveFailureKey(r.failure)).toBe('pic.reloadNeeded');
  });
});

describe('listShelf', () => {
  it('asks list_gym_pictures and returns the rows newest first as the server sent them', async () => {
    const { repo, rpc } = client({ rpc: () => ({ data: [row(), row({ id: ID2, public_id: `gym-pictures/${ID2}`, used_by: 0 })], error: null }) });
    const r = await repo.listShelf(GYM);
    expect(rpc).toHaveBeenCalledWith('list_gym_pictures', { p_gym_id: GYM });
    expect(r.ok && r.value.map((p) => [p.id, p.usedBy])).toEqual([[ID, 2], [ID2, 0]]);
    expect(r.ok && r.value[0]?.createdAt?.toISOString()).toBe('2026-12-20T10:00:00.000Z');
  });

  it('maps 42501 to forbidden and a bad gym id to not_found without a request', async () => {
    const { repo, rpc } = client({ rpc: () => ({ data: null, error: { code: '42501', message: 'forbidden' } }) });
    const r = await repo.listShelf(GYM);
    expect(!r.ok && r.failure.kind).toBe('forbidden');
    const bad = await repo.listShelf('nope');
    expect(!bad.ok && bad.failure.kind).toBe('not_found');
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it('drops hostile or invalid rows', () => {
    const rows = [
      row(),
      row({ id: 'not-a-uuid', public_id: 'gym-pictures/not-a-uuid' }),
      row({ id: ID2, public_id: 'gym-pictures/../x' }),
      row({ id: ID2, public_id: `gym-pictures/${ID}` }), // id and public id disagree
      row({ id: ID2, public_id: `exercises/ek-0055-tension` }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, width: 0 }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, width: 99999 }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, height: '800' }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, bytes: -1 }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, bytes: 1.5 }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, used_by: -3 }),
      row({ id: ID2, public_id: `gym-pictures/${ID2}`, used_by: null }),
      row(), // a duplicate id
      null,
      'text',
      42,
    ];
    expect(toShelf(rows).map((p) => p.id)).toEqual([ID]);
  });

  it('keeps a row with a bad date, without a date', () => {
    expect(toShelf([row({ created_at: 'garbage' })])[0]?.createdAt).toBeNull();
  });

  it('shows at most 100', () => {
    const many = Array.from({ length: 130 }, (_, i) => {
      const id = `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`;
      return row({ id, public_id: `gym-pictures/${id}` });
    });
    expect(toShelf(many)).toHaveLength(100);
  });
});

describe('uploadPicture', () => {
  const blob = () => new Blob([new Uint8Array(1000)], { type: 'image/webp' });

  it('sends gym_id and the file as multipart to gym_pictures/upload and returns the picture', async () => {
    const { repo, invoke } = client({ invoke: () => ({ data: { id: ID, public_id: SHELF, width: 1600, height: 900 }, error: null }) });
    const r = await repo.uploadPicture(GYM, blob());
    expect(r).toEqual({ ok: true, value: { id: ID, publicId: SHELF, width: 1600, height: 900 } });
    const [name, opts] = invoke.mock.calls[0] as [string, { body: FormData }];
    expect(name).toBe('gym_pictures/upload');
    expect(opts.body).toBeInstanceOf(FormData);
    expect(opts.body.get('gym_id')).toBe(GYM);
    const file = opts.body.get('file') as File;
    expect(file.type).toBe('image/webp');
    expect(file.name).toBe('picture.webp');
    expect(file.size).toBe(1000);
  });

  it.each([
    [400, 'bad_request', { kind: 'invalid', reason: 'bad_request' }],
    [403, 'forbidden', { kind: 'forbidden' }],
    [409, 'shelf_full', { kind: 'conflict', reason: 'shelf_full' }],
    [429, 'too_many_uploads', { kind: 'rate_limited', reason: 'too_many_uploads' }],
    [413, 'too_large', { kind: 'invalid', reason: 'too_large' }],
    [415, 'unsupported_type', { kind: 'invalid', reason: 'unsupported_type' }],
    [502, 'upload_failed', { kind: 'server', reason: 'upload_failed' }],
    [503, 'uploads_off', { kind: 'server', reason: 'uploads_off' }],
  ])('maps %i %s', async (status, code, failure) => {
    const { repo } = client({ invoke: () => ({ data: null, error: httpError(status, { error: code }) }) });
    const r = await repo.uploadPicture(GYM, blob());
    expect(r).toEqual({ ok: false, failure });
  });

  it('falls back to the status for an unknown or missing code', async () => {
    expect(await functionFailure(httpError(409, { error: 'something_new' }))).toEqual({ kind: 'conflict', reason: 'shelf_full' });
    expect(await functionFailure(httpError(401, undefined))).toEqual({ kind: 'session_ended' });
    expect(await functionFailure(httpError(500, { error: '<script>' }))).toEqual({ kind: 'server' });
    expect(await functionFailure(httpError(429, { error: 42 }))).toEqual({ kind: 'rate_limited', reason: 'too_many_uploads' });
    // Prototype names are not codes.
    expect(await functionFailure(httpError(500, { error: 'constructor' }))).toEqual({ kind: 'server' });
  });

  it('says offline when the request never arrived', async () => {
    const { repo } = client({ invoke: () => ({ data: null, error: { name: 'FunctionsFetchError', message: 'Failed to send a request to the Edge Function' } }) });
    const r = await repo.uploadPicture(GYM, blob());
    expect(!r.ok && r.failure.kind).toBe('offline');
    const thrown = client({ invoke: () => Promise.reject(new TypeError('Failed to fetch')) });
    const t = await thrown.repo.uploadPicture(GYM, blob());
    expect(!t.ok && t.failure.kind).toBe('offline');
  });

  it('refuses an empty blob or a bad gym id before any request, and a malformed answer', async () => {
    const { repo, invoke } = client({});
    expect((await repo.uploadPicture(GYM, new Blob([]))).ok).toBe(false);
    expect((await repo.uploadPicture('nope', blob())).ok).toBe(false);
    expect(invoke).not.toHaveBeenCalled();
    for (const data of [null, {}, { id: ID, public_id: 'gym-pictures/other', width: 10, height: 10 }, { id: ID, public_id: SHELF, width: 5000, height: 10 }]) {
      const c = client({ invoke: () => ({ data, error: null }) });
      const r = await c.repo.uploadPicture(GYM, blob());
      expect(!r.ok && r.failure.kind).toBe('server');
    }
    expect(toUploaded({ id: ID, public_id: SHELF, width: 1, height: 1 })).not.toBeNull();
  });
});

describe('deletePicture', () => {
  it('calls gym_pictures/delete with the id only', async () => {
    const { repo, invoke } = client({ invoke: () => ({ data: { ok: true }, error: null }) });
    expect((await repo.deletePicture(ID)).ok).toBe(true);
    expect(invoke).toHaveBeenCalledWith('gym_pictures/delete', { body: { id: ID } });
  });

  it('maps 403 and 404, and refuses a bad id before any request', async () => {
    const forbidden = client({ invoke: () => ({ data: null, error: httpError(403, { error: 'forbidden' }) }) });
    const r1 = await forbidden.repo.deletePicture(ID);
    expect(!r1.ok && r1.failure.kind).toBe('forbidden');
    const missing = client({ invoke: () => ({ data: null, error: httpError(404, { error: 'not_found' }) }) });
    const r2 = await missing.repo.deletePicture(ID);
    expect(!r2.ok && r2.failure.kind).toBe('not_found');
    const none = client({});
    const r3 = await none.repo.deletePicture('../x');
    expect(!r3.ok && r3.failure.kind).toBe('not_found');
    expect(none.invoke).not.toHaveBeenCalled();
    const odd = client({ invoke: () => ({ data: { ok: false }, error: null }) });
    expect((await odd.repo.deletePicture(ID)).ok).toBe(false);
  });
});
