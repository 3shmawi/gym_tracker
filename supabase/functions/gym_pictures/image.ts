// Looks at the first bytes of a file: is it a JPEG or a WebP, and how big is
// the picture? The browser's claim (file name, `content-type`) is never used.
// Pure functions, no I/O.

export type ImageType = "jpeg" | "webp";
export type ImageInfo = { type: ImageType; width: number; height: number };

/** The largest side the dashboard sends (and Cloudinary keeps). */
export const MAX_SIDE = 1600;

const u16be = (b: Uint8Array, o: number) => (b[o] << 8) | b[o + 1];
const u16le = (b: Uint8Array, o: number) => b[o] | (b[o + 1] << 8);
const u24le = (b: Uint8Array, o: number) =>
  b[o] | (b[o + 1] << 8) | (b[o + 2] << 16);
const u32le = (b: Uint8Array, o: number) =>
  (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;
const ascii = (b: Uint8Array, o: number, s: string) =>
  b.length >= o + s.length &&
  [...s].every((ch, i) => b[o + i] === ch.charCodeAt(0));

/** "jpeg" / "webp" from the magic bytes, else null (PNG, SVG, HTML, …). */
export function sniffImage(bytes: Uint8Array): ImageType | null {
  if (
    bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 &&
    bytes[2] === 0xff
  ) return "jpeg";
  if (ascii(bytes, 0, "RIFF") && ascii(bytes, 8, "WEBP")) return "webp";
  return null;
}

/** Start-of-frame markers (they carry the size); not DHT, JPG or DAC. */
const isSof = (m: number) =>
  m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc;

function jpegSize(b: Uint8Array): { width: number; height: number } | null {
  let i = 2;
  while (i + 4 <= b.length) {
    if (b[i] !== 0xff) return null;
    while (i < b.length && b[i] === 0xff) i++; // fill bytes
    const marker = b[i++];
    if (
      marker === 0xd8 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)
    ) {
      continue; // no length
    }
    if (marker === 0xd9 || marker === 0xda) return null; // no size before data
    if (i + 2 > b.length) return null;
    const len = u16be(b, i);
    if (len < 2 || i + len > b.length) return null;
    if (isSof(marker)) {
      if (len < 8) return null;
      const height = u16be(b, i + 3);
      const width = u16be(b, i + 5);
      return { width, height };
    }
    i += len;
  }
  return null;
}

function webpSize(b: Uint8Array): { width: number; height: number } | null {
  if (b.length < 20) return null;
  const riff = u32le(b, 4);
  if (riff + 8 > b.length || riff < 12) return null; // truncated
  const type = String.fromCharCode(b[12], b[13], b[14], b[15]);
  const len = u32le(b, 16);
  const d = 20;
  if (d + len > b.length) return null;
  if (type === "VP8 ") {
    if (
      len < 10 || b[d + 3] !== 0x9d || b[d + 4] !== 0x01 || b[d + 5] !== 0x2a
    ) {
      return null;
    }
    return {
      width: u16le(b, d + 6) & 0x3fff,
      height: u16le(b, d + 8) & 0x3fff,
    };
  }
  if (type === "VP8L") {
    if (len < 5 || b[d] !== 0x2f) return null;
    const bits = u32le(b, d + 1);
    return { width: (bits & 0x3fff) + 1, height: ((bits >>> 14) & 0x3fff) + 1 };
  }
  if (type === "VP8X") {
    if (len < 10) return null;
    if ((b[d] & 0x02) !== 0) return null; // animated: not a still picture
    return { width: u24le(b, d + 4) + 1, height: u24le(b, d + 7) + 1 };
  }
  return null;
}

/**
 * Type and size of a still JPEG or WebP, or null when the bytes are neither,
 * are cut short, are animated, or give a size of 0.
 */
export function readImageInfo(bytes: Uint8Array): ImageInfo | null {
  const type = sniffImage(bytes);
  if (type === null) return null;
  const size = type === "jpeg" ? jpegSize(bytes) : webpSize(bytes);
  if (size === null || size.width < 1 || size.height < 1) return null;
  return { type, ...size };
}
