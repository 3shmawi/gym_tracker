// Picture bytes in the browser: what a file really is (from its first bytes,
// never from its name or the type the browser guessed), and drawing it again
// on a canvas at a smaller size. What leaves the computer is pixels only, so
// EXIF data (camera, GPS place, time) never goes with it. Browser only
// (createImageBitmap + canvas); the sniffing is pure.

export type SniffedImage = 'jpeg' | 'png' | 'webp' | 'gif' | 'heic';
export type ImageOutType = 'image/webp' | 'image/jpeg' | 'image/png';

const PNG = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const JPEG = [0xff, 0xd8, 0xff];
const startsWith = (bytes: Uint8Array, sig: readonly number[], at = 0) => sig.every((b, i) => bytes[at + i] === b);
const ascii = (bytes: Uint8Array, at: number, text: string) => text.split('').every((c, i) => bytes[at + i] === c.charCodeAt(0));
const HEIC_BRANDS = ['heic', 'heix', 'mif1', 'msf1'];

/**
 * What the file is, from its first bytes (at least 16 are needed for WebP and
 * HEIC), or null for anything else (SVG, HTML, text, other formats).
 */
export function sniffImage(bytes: Uint8Array): SniffedImage | null {
  if (startsWith(bytes, PNG)) return 'png';
  if (startsWith(bytes, JPEG)) return 'jpeg';
  if (ascii(bytes, 0, 'RIFF') && ascii(bytes, 8, 'WEBP')) return 'webp';
  if (ascii(bytes, 0, 'GIF87a') || ascii(bytes, 0, 'GIF89a')) return 'gif';
  if (ascii(bytes, 4, 'ftyp') && HEIC_BRANDS.some((brand) => ascii(bytes, 8, brand))) return 'heic';
  return null;
}

export interface ReencodeOptions {
  /** The longest side after drawing, in pixels (never enlarged). */
  readonly maxSide: number;
  readonly type: ImageOutType;
  readonly quality: number;
  /** Paint white under the picture (JPEG has no transparency). */
  readonly fillWhite?: boolean;
  /** Clockwise quarter turns: 0–3. */
  readonly turns?: number;
}

export interface Encoded {
  readonly blob: Blob;
  readonly width: number;
  readonly height: number;
}

const toBlob = (canvas: HTMLCanvasElement, type: string, quality: number) =>
  new Promise<Blob | null>((resolve) => {
    canvas.toBlob(resolve, type, quality);
  });

/**
 * Decodes the picture (the camera's orientation applied), turns it by quarter
 * turns, draws it at most `maxSide` px a side and encodes it. A WebP request
 * that the browser answers in another type (no WebP encoder) is encoded again
 * as JPEG 0.85. Returns null when the picture can't be decoded or drawn.
 */
export async function reencodeImage(file: Blob, options: ReencodeOptions): Promise<Encoded | null> {
  try {
    const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
    const turns = (((options.turns ?? 0) % 4) + 4) % 4;
    const sideways = turns % 2 === 1;
    const srcW = sideways ? bitmap.height : bitmap.width;
    const srcH = sideways ? bitmap.width : bitmap.height;
    const scale = Math.min(1, options.maxSide / Math.max(srcW, srcH));
    const w = Math.max(1, Math.round(srcW * scale));
    const h = Math.max(1, Math.round(srcH * scale));
    const canvas = document.createElement('canvas');
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext('2d');
    if (!ctx) {
      bitmap.close();
      return null;
    }
    const paint = (fillWhite: boolean) => {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, w, h);
      if (fillWhite) {
        ctx.fillStyle = '#ffffff';
        ctx.fillRect(0, 0, w, h);
      }
      ctx.translate(w / 2, h / 2);
      ctx.rotate((turns * Math.PI) / 2);
      // The bitmap is drawn in its own (unturned) size; the turn above swaps the sides.
      const dw = sideways ? h : w;
      const dh = sideways ? w : h;
      ctx.drawImage(bitmap, -dw / 2, -dh / 2, dw, dh);
    };
    paint(options.fillWhite === true || options.type === 'image/jpeg');
    let blob = await toBlob(canvas, options.type, options.quality);
    if (options.type === 'image/webp' && blob && blob.type !== 'image/webp') {
      paint(true);
      blob = await toBlob(canvas, 'image/jpeg', 0.85);
    }
    bitmap.close();
    return blob && blob.size > 0 ? { blob, width: w, height: h } : null;
  } catch {
    return null;
  }
}
