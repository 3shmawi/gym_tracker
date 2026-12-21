// Small JPEG and WebP files built in code for the tests: just enough
// structure for the readers and the stripper (not decodable pictures).

export function bytesOf(...parts: (number[] | Uint8Array)[]): Uint8Array {
  const out: number[] = [];
  for (const p of parts) out.push(...p);
  return Uint8Array.from(out);
}

const ascii = (s: string) => [...s].map((c) => c.charCodeAt(0));
const be16 = (n: number) => [(n >> 8) & 0xff, n & 0xff];
const le16 = (n: number) => [n & 0xff, (n >> 8) & 0xff];
const le24 = (n: number) => [n & 0xff, (n >> 8) & 0xff, (n >> 16) & 0xff];
const le32 = (n: number) => [
  n & 0xff,
  (n >> 8) & 0xff,
  (n >> 16) & 0xff,
  (n >>> 24) & 0xff,
];

export const GPS_TEXT = "GPS 30.0444N 31.2357E Pixel 9";

export function jpegSegment(marker: number, payload: number[]): number[] {
  return [0xff, marker, ...be16(payload.length + 2), ...payload];
}

/** Marker bytes of the segments of a JPEG up to the start of scan. */
export function jpegMarkers(b: Uint8Array): number[] {
  const out: number[] = [];
  let i = 2;
  while (i + 4 <= b.length) {
    const marker = b[i + 1];
    out.push(marker);
    if (marker === 0xda) break;
    i += 2 + ((b[i + 2] << 8) | b[i + 3]);
  }
  return out;
}

export const SCAN_DATA = [0x12, 0x34, 0xff, 0x00, 0x56, 0x78];

/** SOI, APP0, [EXIF with GPS, ICC, XMP, comment], DQT, SOF0, SOS, data, EOI. */
export function makeJpeg(
  width: number,
  height: number,
  opts: { metadata?: boolean; sofMarker?: number } = {},
): Uint8Array {
  const meta = opts.metadata ?? true;
  return bytesOf(
    [0xff, 0xd8],
    jpegSegment(0xe0, [...ascii("JFIF"), 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]),
    meta ? jpegSegment(0xe1, [...ascii("Exif"), 0, 0, ...ascii(GPS_TEXT)]) : [],
    meta ? jpegSegment(0xe2, ascii("ICC_PROFILE\0")) : [],
    meta ? jpegSegment(0xe1, ascii("http://ns.adobe.com/xap/1.0/\0<x/>")) : [],
    meta ? jpegSegment(0xee, ascii("Adobe")) : [],
    meta ? jpegSegment(0xfe, ascii("shot at home")) : [],
    jpegSegment(0xdb, [0, ...new Array(64).fill(8)]),
    jpegSegment(opts.sofMarker ?? 0xc0, [
      8,
      ...be16(height),
      ...be16(width),
      1,
      1,
      0x11,
      0,
    ]),
    jpegSegment(0xda, [1, 1, 0, 0, 63, 0]),
    SCAN_DATA,
    [0xff, 0xd9],
  );
}

function chunk(id: string, data: number[]): number[] {
  return [
    ...ascii(id),
    ...le32(data.length),
    ...data,
    ...(data.length & 1 ? [0] : []),
  ];
}

function riff(chunks: number[][]): Uint8Array {
  const body = chunks.flat();
  return bytesOf(ascii("RIFF"), le32(body.length + 4), ascii("WEBP"), body);
}

export const WEBP_PIXELS = [0x2f, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06];

/** A lossless WebP: [VP8X (flags EXIF + XMP + ICC)], ICCP, EXIF, XMP, VP8L. */
export function makeWebp(
  width: number,
  height: number,
  opts: { metadata?: boolean; animated?: boolean } = {},
): Uint8Array {
  const meta = opts.metadata ?? true;
  const l = (((height - 1) & 0x3fff) << 14) | ((width - 1) & 0x3fff);
  const vp8l = [0x2f, ...le32(l >>> 0), 0x00, 0x00];
  const flags = 0x20 | 0x10 | (meta ? 0x08 | 0x04 : 0) |
    (opts.animated ? 0x02 : 0);
  return riff([
    chunk("VP8X", [flags, 0, 0, 0, ...le24(width - 1), ...le24(height - 1)]),
    chunk("ICCP", ascii("icc")),
    meta ? chunk("EXIF", ascii(GPS_TEXT + "!")) : [], // odd length: padded
    meta ? chunk("XMP ", ascii("<x:xmpmeta/>")) : [],
    chunk("VP8L", vp8l),
  ]);
}

/** A plain lossy WebP (no VP8X). */
export function makeLossyWebp(width: number, height: number): Uint8Array {
  return riff([
    chunk("VP8 ", [
      0x10,
      0x00,
      0x00,
      0x9d,
      0x01,
      0x2a,
      ...le16(width),
      ...le16(height),
      0,
      0,
    ]),
  ]);
}

export const PNG = bytesOf(
  [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
  new Array(40).fill(0),
);
export const SVG = bytesOf(ascii('<svg xmlns="http://www.w3.org/2000/svg"/>'));
export const HTML = bytesOf(ascii("<!doctype html><script>alert(1)</script>"));

export function indexOfText(b: Uint8Array, text: string): number {
  return new TextDecoder("latin1").decode(b).indexOf(text);
}
