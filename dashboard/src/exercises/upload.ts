import type { Failure } from '../core/failure';
import { reencodeImage, sniffImage, type Encoded, type ImageOutType, type ReencodeOptions } from '../core/image';
import type { MessageKey } from '../i18n';

// Getting a picture ready to upload (docs/designs/gym_uploaded_pictures.md §3,
// §7): check what the bytes really are, draw it again in the browser (camera
// turn applied, ≤ 1600 px, WebP 0.82 or JPEG 0.85, no metadata), and refuse
// what the server would refuse. The server checks it all again.

/** A picture the person picks, at most. A phone camera photo is 3–12 MB, a RAW-sized scan more. */
export const UPLOAD_INPUT_MAX_BYTES = 25 * 1024 * 1024;
/** The function takes at most 2 MB. */
export const UPLOAD_MAX_BYTES = 2 * 1024 * 1024;
export const UPLOAD_MAX_SIDE = 1600;
export const UPLOAD_QUALITY = 0.82;
/** The shelf's and the day's limits (the server counts; these are for the messages). */
export const SHELF_MAX = 100;
export const UPLOADS_PER_DAY = 50;
/** What the file picker offers. */
export const UPLOAD_ACCEPT = 'image/jpeg,image/png,image/webp,image/gif,image/heic,image/heif';

export type PrepareProblem = 'unsupported_type' | 'too_large' | 'cannot_decode';

export interface Prepared extends Encoded {
  readonly type: ImageOutType;
}

export type PrepareResult = { readonly ok: true; readonly picture: Prepared } | { readonly ok: false; readonly problem: PrepareProblem };

/** The parts that touch the browser, replaceable in tests. */
export interface PrepareDeps {
  readonly readHead: (file: Blob) => Promise<Uint8Array>;
  readonly reencode: (file: Blob, options: ReencodeOptions) => Promise<Encoded | null>;
}

const defaults: PrepareDeps = {
  readHead: async (file) => new Uint8Array(await file.slice(0, 16).arrayBuffer()),
  reencode: reencodeImage,
};

/**
 * Checks and re-encodes one picture. `turns` is the number of clockwise
 * quarter turns the person asked for. A GIF becomes its first frame (the
 * canvas draws only that); a HEIC that this browser can't decode is
 * `cannot_decode` ("Save it as JPEG and try again").
 */
export async function prepareUpload(file: Blob, turns = 0, deps: PrepareDeps = defaults): Promise<PrepareResult> {
  if (file.size === 0) return { ok: false, problem: 'unsupported_type' };
  if (file.size > UPLOAD_INPUT_MAX_BYTES) return { ok: false, problem: 'too_large' };
  let head: Uint8Array;
  try {
    head = await deps.readHead(file);
  } catch {
    return { ok: false, problem: 'cannot_decode' };
  }
  if (sniffImage(head) === null) return { ok: false, problem: 'unsupported_type' };
  const options = { maxSide: UPLOAD_MAX_SIDE, quality: UPLOAD_QUALITY, turns };
  const encoded = await deps.reencode(file, { ...options, type: 'image/webp' });
  if (!encoded) return { ok: false, problem: 'cannot_decode' };
  const type: ImageOutType = encoded.blob.type === 'image/jpeg' ? 'image/jpeg' : 'image/webp';
  if (encoded.blob.size > UPLOAD_MAX_BYTES) return { ok: false, problem: 'too_large' };
  return { ok: true, picture: { ...encoded, type } };
}

/** The first image an event carries (a pasted or dropped file list), or null. */
export function firstImageFile(files: ArrayLike<File> | null | undefined): File | null {
  if (!files) return null;
  for (let i = 0; i < files.length; i++) {
    const f = files[i];
    if (f && (f.type.startsWith('image/') || f.type === '')) return f;
  }
  return null;
}

/** One fixed message per problem found before sending. */
export const prepareProblemKey = (problem: PrepareProblem): MessageKey =>
  problem === 'unsupported_type' ? 'up.errType' : problem === 'too_large' ? 'up.errTooLarge' : 'up.errDecode';

/** One fixed message per failure of an upload or a delete; never the server's own text. */
export function uploadFailureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'offline':
      return 'up.errOffline';
    case 'forbidden':
      return 'media.errForbidden';
    case 'session_ended':
      return 'fail.session';
    case 'conflict':
      return failure.reason === 'shelf_full' ? 'up.errShelfFull' : 'up.errFailed';
    case 'rate_limited':
      return failure.reason === 'too_many_uploads' ? 'up.errToday' : 'fail.rateLimited';
    case 'invalid':
      if (failure.reason === 'too_large') return 'up.errTooLarge';
      if (failure.reason === 'unsupported_type') return 'up.errType';
      if (failure.reason === 'reload_needed') return 'pic.reloadNeeded';
      return 'media.errInvalid';
    case 'not_found':
      return 'up.errGone';
    default:
      return 'up.errFailed';
  }
}

/** The server said uploads are not set up (no keys yet): the tile is hidden. */
export const uploadsOff = (failure: Failure): boolean => failure.kind === 'server' && failure.reason === 'uploads_off';
