// Removes the metadata a phone camera writes into a picture (location, time,
// device, thumbnails) before it is stored: JPEG APP1–APP15 and COM segments,
// WebP `EXIF` and `XMP ` chunks. Deterministic and independent of Cloudinary
// (the design does not rely on Cloudinary to strip anything). The picture
// data itself is copied byte for byte. Returns null when the structure is
// malformed.

const u16be = (b: Uint8Array, o: number) => (b[o] << 8) | b[o + 1];
const u32le = (b: Uint8Array, o: number) =>
  (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24)) >>> 0;

/** Keeps APP0 (JFIF) and everything that is not APP1–APP15 or a comment. */
export function stripJpeg(b: Uint8Array): Uint8Array | null {
  if (b.length < 4 || b[0] !== 0xff || b[1] !== 0xd8) return null;
  const parts: Uint8Array[] = [b.subarray(0, 2)];
  let i = 2;
  while (i < b.length) {
    if (b[i] !== 0xff) return null;
    while (i < b.length && b[i] === 0xff) i++; // fill bytes
    if (i >= b.length) return null;
    const marker = b[i++];
    // From here on the file is entropy-coded data: copied as it is.
    if (marker === 0xda) {
      if (i + 2 > b.length) return null;
      parts.push(b.subarray(i - 2));
      return concat(parts);
    }
    if (marker === 0xd9) return null; // the end, with no picture data
    if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) {
      parts.push(b.subarray(i - 2, i));
      continue;
    }
    if (i + 2 > b.length) return null;
    const len = u16be(b, i);
    if (len < 2 || i + len > b.length) return null;
    const drop = (marker >= 0xe1 && marker <= 0xef) || marker === 0xfe;
    if (!drop) parts.push(b.subarray(i - 2, i + len));
    i += len;
  }
  return null;
}

const DROP_CHUNKS = new Set(["EXIF", "XMP "]);
const FLAG_EXIF = 0x08;
const FLAG_XMP = 0x04;

/** Drops `EXIF` / `XMP ` chunks, clears their VP8X flags, fixes the RIFF size. */
export function stripWebp(b: Uint8Array): Uint8Array | null {
  if (b.length < 20) return null;
  const riff = u32le(b, 4);
  if (riff < 12 || riff + 8 > b.length) return null;
  const end = riff + 8;
  const chunks: Uint8Array[] = [];
  let i = 12;
  while (i < end) {
    if (i + 8 > end) return null;
    const id = String.fromCharCode(b[i], b[i + 1], b[i + 2], b[i + 3]);
    const len = u32le(b, i + 4);
    const total = 8 + len + (len & 1);
    if (i + 8 + len > end) return null;
    // The last chunk's pad byte may be missing in sloppy files.
    const stop = Math.min(i + total, end);
    if (!DROP_CHUNKS.has(id)) {
      const chunk = b.slice(i, stop);
      if (id === "VP8X" && len >= 10) {
        chunk[8] &= ~(FLAG_EXIF | FLAG_XMP) & 0xff;
      }
      chunks.push(chunk);
    }
    i += total;
  }
  const body = concat(chunks);
  const out = new Uint8Array(12 + body.length);
  out.set(b.subarray(0, 12));
  out.set(body, 12);
  const size = out.length - 8;
  out[4] = size & 0xff;
  out[5] = (size >>> 8) & 0xff;
  out[6] = (size >>> 16) & 0xff;
  out[7] = (size >>> 24) & 0xff;
  return out;
}

export function stripMetadata(
  bytes: Uint8Array,
  type: "jpeg" | "webp",
): Uint8Array | null {
  return type === "jpeg" ? stripJpeg(bytes) : stripWebp(bytes);
}

function concat(parts: Uint8Array[]): Uint8Array {
  let n = 0;
  for (const p of parts) n += p.length;
  const out = new Uint8Array(n);
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out;
}
