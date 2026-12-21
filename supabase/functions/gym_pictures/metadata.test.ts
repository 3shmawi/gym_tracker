import { assert, assertEquals, assertNotEquals } from "@std/assert";
import { readImageInfo } from "./image.ts";
import { stripJpeg, stripMetadata, stripWebp } from "./metadata.ts";
import {
  bytesOf,
  GPS_TEXT,
  indexOfText,
  jpegMarkers,
  makeJpeg,
  makeWebp,
  SCAN_DATA,
  WEBP_PIXELS,
} from "./fixtures.ts";

Deno.test("JPEG: EXIF (GPS), XMP, other APPn and comments are removed", () => {
  const input = makeJpeg(800, 600);
  assert(indexOfText(input, GPS_TEXT) > 0);
  assertEquals(jpegMarkers(input), [
    0xe0,
    0xe1,
    0xe2,
    0xe1,
    0xee,
    0xfe,
    0xdb,
    0xc0,
    0xda,
  ]);

  const out = stripJpeg(input)!;
  assertEquals(indexOfText(out, GPS_TEXT), -1);
  assertEquals(indexOfText(out, "Exif"), -1);
  assertEquals(indexOfText(out, "xap"), -1);
  assertEquals(indexOfText(out, "shot at home"), -1);
  // JFIF, the tables, the frame header and the scan stay
  assertEquals(jpegMarkers(out), [0xe0, 0xdb, 0xc0, 0xda]);
  assertEquals(readImageInfo(out), { type: "jpeg", width: 800, height: 600 });
  // the picture data and the end marker are copied byte for byte
  assertEquals(
    [...out.subarray(out.length - SCAN_DATA.length - 2)],
    [...SCAN_DATA, 0xff, 0xd9],
  );
});

Deno.test("JPEG: a file with no metadata comes out the same", () => {
  const input = makeJpeg(10, 10, { metadata: false });
  assertEquals(stripJpeg(input), input);
});

Deno.test("JPEG: malformed structure gives null", () => {
  assertEquals(stripJpeg(bytesOf([0x00, 0x01, 0x02, 0x03])), null);
  const input = makeJpeg(10, 10);
  assertEquals(stripJpeg(input.subarray(0, 30)), null); // cut inside a segment
  assertEquals(stripJpeg(bytesOf([0xff, 0xd8, 0xff, 0xd9])), null);
  // a segment that claims more bytes than the file has
  assertEquals(
    stripJpeg(bytesOf([0xff, 0xd8, 0xff, 0xe1, 0xff, 0xff, 1, 2, 3])),
    null,
  );
});

Deno.test("WebP: EXIF and XMP chunks go, flags are cleared, size is fixed", () => {
  const input = makeWebp(640, 480);
  assert(indexOfText(input, GPS_TEXT) > 0);
  const out = stripWebp(input)!;
  assertEquals(indexOfText(out, GPS_TEXT), -1);
  assertEquals(indexOfText(out, "EXIF"), -1);
  assertEquals(indexOfText(out, "XMP "), -1);
  assertEquals(indexOfText(out, "ICCP"), 12 + 18); // the colour profile stays
  // VP8X flags: EXIF (0x08) and XMP (0x04) cleared, ICC (0x20) and alpha (0x10) kept
  assertEquals(out[20], 0x30);
  const size = out[4] | (out[5] << 8) | (out[6] << 16) | (out[7] << 24);
  assertEquals(size, out.length - 8);
  assertEquals(readImageInfo(out), { type: "webp", width: 640, height: 480 });
  // the pixel chunk is intact
  assertEquals(
    [...out.subarray(out.length - WEBP_PIXELS.length - 1, out.length - 1)]
      .slice(0, 1),
    [0x2f],
  );
  assertNotEquals(out.length, input.length);
});

Deno.test("WebP: a file with no metadata comes out the same", () => {
  const input = makeWebp(32, 32, { metadata: false });
  assertEquals(stripWebp(input), input);
});

Deno.test("WebP: malformed structure gives null", () => {
  const input = makeWebp(32, 32);
  assertEquals(stripWebp(input.subarray(0, input.length - 3)), null);
  assertEquals(stripWebp(bytesOf([0, 1, 2, 3])), null);
  const lying = input.slice();
  lying[18] = 0xff; // first chunk claims a huge length
  lying[19] = 0xff;
  assertEquals(stripWebp(lying), null);
});

Deno.test("stripMetadata picks the right stripper", () => {
  assertEquals(
    jpegMarkers(stripMetadata(makeJpeg(5, 5), "jpeg")!),
    [0xe0, 0xdb, 0xc0, 0xda],
  );
  assertEquals(
    indexOfText(stripMetadata(makeWebp(5, 5), "webp")!, "EXIF"),
    -1,
  );
});
