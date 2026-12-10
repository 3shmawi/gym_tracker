// Taking and preparing a member photo: the browser parts (camera, canvas,
// decoding) behind small injectable interfaces, so tests can fake them.
// The photo is the centred largest square, 480 x 480, JPEG, at most 80 KB.

export const PHOTO_SIZE = 480;
/** The JPEG is lowered in quality until it fits. */
export const MAX_PHOTO_BYTES = 80 * 1024;
/** A picked file bigger than this is refused before it is decoded. */
export const MAX_FILE_BYTES = 10 * 1024 * 1024;
/** Quality steps: 0.85 down by 0.1 to 0.45. */
export const QUALITY_STEPS: readonly number[] = [0.85, 0.75, 0.65, 0.55, 0.45];

export type PhotoErrorCode = 'too_large' | 'file_too_big' | 'not_image' | 'encode_failed';

export class PhotoError extends Error {
  readonly code: PhotoErrorCode;
  constructor(code: PhotoErrorCode) {
    super(code);
    this.name = 'PhotoError';
    this.code = code;
  }
}

export interface CameraInfo {
  deviceId: string;
  label: string;
}

/** The camera, as the dialog uses it. `open` rejects with the browser's own error (`NotFoundError`, `NotAllowedError`, …). */
export interface CameraApi {
  open(deviceId: string | null): Promise<MediaStream>;
  /** Labels are empty until the user allowed the camera once. */
  devices(): Promise<CameraInfo[]>;
}

export function browserCamera(): CameraApi {
  return {
    open: (deviceId) =>
      navigator.mediaDevices.getUserMedia({
        video: { width: { ideal: 1280 }, height: { ideal: 720 }, ...(deviceId === null ? {} : { deviceId: { exact: deviceId } }) },
        audio: false,
      }),
    devices: async () => (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'videoinput').map((d) => ({ deviceId: d.deviceId, label: d.label })),
  };
}

/** What the encoder needs from a canvas (a real one in the app, a fake in tests). */
export interface CanvasLike {
  getContext(kind: '2d'): { drawImage(image: CanvasImageSource, sx: number, sy: number, sw: number, sh: number, dx: number, dy: number, dw: number, dh: number): void } | null;
  toBlob(callback: (blob: Blob | null) => void, type: string, quality: number): void;
}

export interface EncodeDeps {
  makeCanvas: (size: number) => CanvasLike;
}

export const browserEncode: EncodeDeps = {
  makeCanvas: (size) => {
    const canvas = document.createElement('canvas');
    canvas.width = size;
    canvas.height = size;
    return canvas;
  },
};

export interface EncodedPhoto {
  bytes: Uint8Array;
  width: number;
  height: number;
}

/** The centred largest square of a width x height picture. */
export function centredSquare(width: number, height: number): { sx: number; sy: number; side: number } {
  const side = Math.min(width, height);
  return { sx: Math.floor((width - side) / 2), sy: Math.floor((height - side) / 2), side };
}

function blobBytes(blob: Blob): Promise<Uint8Array> {
  if (typeof blob.arrayBuffer === 'function') return blob.arrayBuffer().then((buffer) => new Uint8Array(buffer));
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      resolve(new Uint8Array(reader.result as ArrayBuffer));
    };
    reader.onerror = () => {
      reject(new PhotoError('encode_failed'));
    };
    reader.readAsArrayBuffer(blob);
  });
}

/**
 * Draws the centred square of [source] (a [width] x [height] picture) onto a
 * 480 x 480 canvas and encodes it as JPEG: quality 0.85, lowered by 0.1 down to
 * 0.45 until it is at most 80 KB. Throws `PhotoError('too_large')` when even the
 * lowest quality does not fit.
 */
export async function encodeSquare(source: CanvasImageSource, width: number, height: number, deps: EncodeDeps = browserEncode): Promise<EncodedPhoto> {
  if (!(width > 0 && height > 0)) throw new PhotoError('encode_failed');
  const canvas = deps.makeCanvas(PHOTO_SIZE);
  const context = canvas.getContext('2d');
  if (context === null) throw new PhotoError('encode_failed');
  const { sx, sy, side } = centredSquare(width, height);
  context.drawImage(source, sx, sy, side, side, 0, 0, PHOTO_SIZE, PHOTO_SIZE);
  for (const quality of QUALITY_STEPS) {
    const blob = await new Promise<Blob | null>((resolve) => {
      canvas.toBlob(resolve, 'image/jpeg', quality);
    });
    if (blob === null) throw new PhotoError('encode_failed');
    if (blob.size <= MAX_PHOTO_BYTES) return { bytes: await blobBytes(blob), width: PHOTO_SIZE, height: PHOTO_SIZE };
  }
  throw new PhotoError('too_large');
}

/** What a picked file needs to be decoded (`createImageBitmap` in the app). */
export interface DecodeDeps extends EncodeDeps {
  decode: (file: Blob) => Promise<{ bitmap: CanvasImageSource; width: number; height: number; close: () => void }>;
}

export const browserDecode: DecodeDeps = {
  ...browserEncode,
  decode: async (file) => {
    const bitmap = await createImageBitmap(file);
    return { bitmap, width: bitmap.width, height: bitmap.height, close: () => { bitmap.close(); } };
  },
};

const FILE_TYPES: readonly string[] = ['image/jpeg', 'image/png'];

/**
 * A picked file: more than 10 MB is refused before decoding; only JPEG and PNG
 * are accepted (by type, and then by really decoding them); then the same
 * square crop and encode as the camera.
 */
export async function photoFromFile(file: File, deps: DecodeDeps = browserDecode): Promise<EncodedPhoto> {
  if (file.size > MAX_FILE_BYTES) throw new PhotoError('file_too_big');
  if (!FILE_TYPES.includes(file.type)) throw new PhotoError('not_image');
  let decoded: Awaited<ReturnType<DecodeDeps['decode']>>;
  try {
    decoded = await deps.decode(file);
  } catch {
    throw new PhotoError('not_image');
  }
  try {
    return await encodeSquare(decoded.bitmap, decoded.width, decoded.height, deps);
  } finally {
    decoded.close();
  }
}

/** Which state a failed `open` is: no camera, blocked, or something else. */
export function cameraFailure(error: unknown): 'none' | 'blocked' | 'error' {
  const name = typeof error === 'object' && error !== null && 'name' in error ? String(error.name) : '';
  if (name === 'NotFoundError' || name === 'DevicesNotFoundError') return 'none';
  if (name === 'NotAllowedError' || name === 'SecurityError' || name === 'PermissionDeniedError') return 'blocked';
  return 'error';
}

/** Stops every track (the camera light goes off). */
export function stopStream(stream: MediaStream | null): void {
  if (stream === null) return;
  for (const track of stream.getTracks()) track.stop();
}
