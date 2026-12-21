import { assertEquals } from "@std/assert";
import { readImageInfo, sniffImage } from "./image.ts";
import {
  bytesOf,
  HTML,
  makeJpeg,
  makeLossyWebp,
  makeWebp,
  PNG,
  SVG,
} from "./fixtures.ts";

Deno.test("sniffImage: JPEG and WebP by their bytes, nothing else", () => {
  assertEquals(sniffImage(makeJpeg(10, 10)), "jpeg");
  assertEquals(sniffImage(makeWebp(10, 10)), "webp");
  assertEquals(sniffImage(PNG), null);
  assertEquals(sniffImage(SVG), null);
  assertEquals(sniffImage(HTML), null);
  assertEquals(sniffImage(new Uint8Array(0)), null);
  assertEquals(sniffImage(bytesOf([0xff, 0xd8])), null);
  // RIFF but not WebP (a WAV file)
  assertEquals(
    sniffImage(bytesOf([...new TextEncoder().encode("RIFF....WAVE")])),
    null,
  );
});

Deno.test("readImageInfo: JPEG size from the start-of-frame marker", () => {
  assertEquals(readImageInfo(makeJpeg(800, 600)), {
    type: "jpeg",
    width: 800,
    height: 600,
  });
  // progressive
  assertEquals(readImageInfo(makeJpeg(1600, 1200, { sofMarker: 0xc2 })), {
    type: "jpeg",
    width: 1600,
    height: 1200,
  });
  assertEquals(readImageInfo(makeJpeg(1601, 10))?.width, 1601);
});

Deno.test("readImageInfo: WebP size from VP8X, VP8L and VP8", () => {
  assertEquals(readImageInfo(makeWebp(640, 480)), {
    type: "webp",
    width: 640,
    height: 480,
  });
  assertEquals(readImageInfo(makeLossyWebp(321, 123)), {
    type: "webp",
    width: 321,
    height: 123,
  });
});

Deno.test("readImageInfo: an animated WebP is not a still picture", () => {
  assertEquals(readImageInfo(makeWebp(64, 64, { animated: true })), null);
});

Deno.test("readImageInfo: truncated or damaged files are refused", () => {
  const jpeg = makeJpeg(100, 100);
  assertEquals(readImageInfo(jpeg.subarray(0, 12)), null);
  assertEquals(readImageInfo(bytesOf([0xff, 0xd8, 0xff, 0xd9])), null);
  // scan starts before any frame header
  assertEquals(
    readImageInfo(bytesOf([0xff, 0xd8, 0xff, 0xda, 0, 2, 1, 2, 3])),
    null,
  );
  const webp = makeWebp(100, 100);
  assertEquals(readImageInfo(webp.subarray(0, webp.length - 5)), null);
  assertEquals(readImageInfo(webp.subarray(0, 14)), null);
  assertEquals(readImageInfo(makeJpeg(0, 10)), null);
  assertEquals(readImageInfo(makeJpeg(10, 0)), null);
  assertEquals(readImageInfo(PNG), null);
  assertEquals(readImageInfo(SVG), null);
});
