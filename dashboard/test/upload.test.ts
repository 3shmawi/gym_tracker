import { describe, expect, it, vi } from 'vitest';
import type { Failure } from '../src/core/failure';
import { translate } from '../src/i18n';
import { firstImageFile, prepareProblemKey, prepareUpload, UPLOAD_INPUT_MAX_BYTES, UPLOAD_MAX_BYTES, uploadFailureKey, uploadsOff, type PrepareDeps } from '../src/exercises/upload';

const PNG = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0, 0, 0, 0, 0]);
const SVG = new TextEncoder().encode('<svg xmlns="http://www.w3.org/2000/svg"/>');
const file = (size = 1000) => ({ size, type: 'image/png', slice: () => new Blob([]) }) as unknown as Blob;

function deps(head: Uint8Array, encoded: { size: number; type?: string } | null = { size: 300_000 }): PrepareDeps & { reencode: ReturnType<typeof vi.fn> } {
  return {
    readHead: () => Promise.resolve(head),
    reencode: vi.fn(() => Promise.resolve(encoded ? { blob: new Blob([new Uint8Array(encoded.size)], { type: encoded.type ?? 'image/webp' }), width: 1600, height: 900 } : null)),
  };
}

describe('prepareUpload', () => {
  it('re-encodes to 1600 px WebP 0.82 and returns the new picture', async () => {
    const d = deps(PNG);
    const result = await prepareUpload(file(), 1, d);
    expect(result.ok).toBe(true);
    expect(d.reencode).toHaveBeenCalledWith(expect.anything(), { maxSide: 1600, quality: 0.82, turns: 1, type: 'image/webp' });
    expect(result.ok && result.picture.type).toBe('image/webp');
  });

  it('keeps the JPEG type when the browser had no WebP encoder', async () => {
    const result = await prepareUpload(file(), 0, deps(PNG, { size: 1000, type: 'image/jpeg' }));
    expect(result.ok && result.picture.type).toBe('image/jpeg');
  });

  it('refuses an input over 25 MB before reading it', async () => {
    const d = deps(PNG);
    expect(await prepareUpload(file(UPLOAD_INPUT_MAX_BYTES + 1), 0, d)).toEqual({ ok: false, problem: 'too_large' });
    expect(d.reencode).not.toHaveBeenCalled();
  });

  it('refuses an empty file, SVG, HTML and unknown bytes as unsupported', async () => {
    expect(await prepareUpload(file(0), 0, deps(PNG))).toEqual({ ok: false, problem: 'unsupported_type' });
    for (const head of [SVG, new TextEncoder().encode('<html><body>'), new Uint8Array(16)]) {
      const d = deps(head);
      expect(await prepareUpload(file(), 0, d)).toEqual({ ok: false, problem: 'unsupported_type' });
      expect(d.reencode).not.toHaveBeenCalled();
    }
  });

  it('says cannot_decode when the browser cannot read it (e.g. HEIC outside Safari)', async () => {
    expect(await prepareUpload(file(), 0, deps(PNG, null))).toEqual({ ok: false, problem: 'cannot_decode' });
    const failing: PrepareDeps = { readHead: () => Promise.reject(new Error('x')), reencode: () => Promise.resolve(null) };
    expect(await prepareUpload(file(), 0, failing)).toEqual({ ok: false, problem: 'cannot_decode' });
  });

  it('refuses a result over 2 MB', async () => {
    expect(await prepareUpload(file(), 0, deps(PNG, { size: UPLOAD_MAX_BYTES + 1 }))).toEqual({ ok: false, problem: 'too_large' });
    expect((await prepareUpload(file(), 0, deps(PNG, { size: UPLOAD_MAX_BYTES }))).ok).toBe(true);
  });
});

describe('firstImageFile', () => {
  it('takes the first image, or an untyped file; nothing from an empty list', () => {
    const png = new File(['x'], 'a.png', { type: 'image/png' });
    const txt = new File(['x'], 'a.txt', { type: 'text/plain' });
    expect(firstImageFile([txt, png])).toBe(png);
    expect(firstImageFile([txt])).toBeNull();
    expect(firstImageFile(null)).toBeNull();
    expect(firstImageFile([])).toBeNull();
  });
});

describe('messages', () => {
  const failures: Failure[] = [
    { kind: 'offline' },
    { kind: 'forbidden' },
    { kind: 'session_ended' },
    { kind: 'conflict', reason: 'shelf_full' },
    { kind: 'rate_limited', reason: 'too_many_uploads' },
    { kind: 'rate_limited' },
    { kind: 'invalid', reason: 'too_large' },
    { kind: 'invalid', reason: 'unsupported_type' },
    { kind: 'invalid', reason: 'reload_needed' },
    { kind: 'invalid', reason: 'bad_request' },
    { kind: 'not_found' },
    { kind: 'server', reason: 'upload_failed' },
    { kind: 'server' },
  ];

  it('every failure and problem has a fixed text in both languages', () => {
    for (const f of failures) {
      const key = uploadFailureKey(f);
      for (const lang of ['en', 'ar'] as const) expect(translate(lang, key, { max: 100 }).length, `${f.kind}/${f.reason}`).toBeGreaterThan(0);
    }
    for (const p of ['unsupported_type', 'too_large', 'cannot_decode'] as const) expect(translate('ar', prepareProblemKey(p)).length).toBeGreaterThan(0);
  });

  it('tells the limits apart and says uploads are off', () => {
    expect(uploadFailureKey({ kind: 'conflict', reason: 'shelf_full' })).toBe('up.errShelfFull');
    expect(uploadFailureKey({ kind: 'rate_limited', reason: 'too_many_uploads' })).toBe('up.errToday');
    expect(uploadsOff({ kind: 'server', reason: 'uploads_off' })).toBe(true);
    expect(uploadsOff({ kind: 'server', reason: 'upload_failed' })).toBe(false);
  });
});
