import { afterEach, describe, expect, it, vi } from 'vitest';
import { reencodeImage, sniffImage } from '../src/core/image';

const bytes = (...b: number[]) => Uint8Array.from(b);
const ascii = (text: string) => Array.from(text, (c) => c.charCodeAt(0));
const pad = (b: number[], n = 16) => Uint8Array.from([...b, ...new Array<number>(Math.max(0, n - b.length)).fill(0)]);

describe('sniffImage', () => {
  it('knows each format by its first bytes', () => {
    expect(sniffImage(bytes(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))).toBe('png');
    expect(sniffImage(bytes(0xff, 0xd8, 0xff, 0xe0, 0, 0x10))).toBe('jpeg');
    expect(sniffImage(pad([...ascii('RIFF'), 1, 2, 3, 4, ...ascii('WEBPVP8 ')]))).toBe('webp');
    expect(sniffImage(pad(ascii('GIF89a')))).toBe('gif');
    expect(sniffImage(pad(ascii('GIF87a')))).toBe('gif');
  });

  it.each(['heic', 'heix', 'mif1', 'msf1'])('knows HEIC by the %s brand at offset 8', (brand) => {
    expect(sniffImage(pad([0, 0, 0, 24, ...ascii('ftyp'), ...ascii(brand)]))).toBe('heic');
  });

  it('refuses SVG, HTML, text, other containers and empty input', () => {
    expect(sniffImage(pad(ascii('<svg xmlns="http://www.w3.org/2000/svg"></svg>')))).toBeNull();
    expect(sniffImage(pad(ascii('<?xml version="1.0"?><svg/>')))).toBeNull();
    expect(sniffImage(pad(ascii('<!DOCTYPE html><html>')))).toBeNull();
    expect(sniffImage(pad(ascii('<script>alert(1)</script>')))).toBeNull();
    expect(sniffImage(pad(ascii('%PDF-1.7')))).toBeNull();
    expect(sniffImage(pad([0, 0, 0, 24, ...ascii('ftyp'), ...ascii('mp42')]))).toBeNull(); // a video, not HEIC
    expect(sniffImage(pad([...ascii('RIFF'), 1, 2, 3, 4, ...ascii('WAVEfmt ')]))).toBeNull();
    expect(sniffImage(new Uint8Array())).toBeNull();
    expect(sniffImage(bytes(0xff, 0xd8))).toBeNull(); // too short for a JPEG signature
  });
});

// A canvas stand-in: jsdom has no canvas, so what is drawn and encoded is recorded.
function stubBrowser(options: { bitmap?: { width: number; height: number }; webp?: boolean; decodeFails?: boolean } = {}) {
  const bitmap = { ...(options.bitmap ?? { width: 4000, height: 3000 }), close: vi.fn() };
  const draws: unknown[][] = [];
  const rotations: number[] = [];
  const ctx = {
    setTransform: vi.fn(),
    clearRect: vi.fn(),
    fillRect: vi.fn(),
    translate: vi.fn(),
    rotate: (a: number) => rotations.push(a),
    drawImage: (...args: unknown[]) => draws.push(args),
    fillStyle: '',
  };
  const requests: { type: string; quality: number }[] = [];
  const canvases: { width: number; height: number }[] = [];
  vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockImplementation(function (this: HTMLCanvasElement) {
    canvases.push(this);
    return ctx as unknown as RenderingContext;
  } as never);
  vi.spyOn(HTMLCanvasElement.prototype, 'toBlob').mockImplementation((cb: BlobCallback, type?: string, quality?: unknown) => {
    requests.push({ type: type ?? '', quality: Number(quality) });
    const out = type === 'image/webp' && options.webp === false ? 'image/png' : (type ?? '');
    cb(new Blob(['x'], { type: out }));
  });
  const decode = vi.fn(() => (options.decodeFails ? Promise.reject(new Error('no')) : Promise.resolve(bitmap)));
  vi.stubGlobal('createImageBitmap', decode);
  return { bitmap, draws, rotations, requests, canvases, decode, ctx };
}

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

describe('reencodeImage', () => {
  it('draws at most maxSide px a side, orientation from the image, and encodes WebP', async () => {
    const s = stubBrowser();
    const out = await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82 });
    expect(out).not.toBeNull();
    expect([out?.width, out?.height]).toEqual([1600, 1200]);
    expect(out?.blob.type).toBe('image/webp');
    expect(s.decode).toHaveBeenCalledWith(expect.any(Blob), { imageOrientation: 'from-image' });
    expect(s.requests).toEqual([{ type: 'image/webp', quality: 0.82 }]);
    expect(s.bitmap.close).toHaveBeenCalled();
  });

  it('never enlarges a small picture', async () => {
    stubBrowser({ bitmap: { width: 300, height: 200 } });
    const out = await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82 });
    expect([out?.width, out?.height]).toEqual([300, 200]);
  });

  it('turns by quarter turns and swaps the sides', async () => {
    const s = stubBrowser({ bitmap: { width: 2000, height: 1000 } });
    const out = await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82, turns: 1 });
    expect([out?.width, out?.height]).toEqual([800, 1600]);
    expect(s.rotations).toEqual([Math.PI / 2]);
    // The bitmap is drawn unturned: its long side is the canvas's height.
    expect(s.draws[0]?.slice(3)).toEqual([1600, 800]);
    await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82, turns: 6 });
    expect(s.rotations.at(-1)).toBe(Math.PI);
  });

  it('asks again as JPEG 0.85 when the browser cannot encode WebP', async () => {
    const s = stubBrowser({ webp: false });
    const out = await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82 });
    expect(out?.blob.type).toBe('image/jpeg');
    expect(s.requests).toEqual([
      { type: 'image/webp', quality: 0.82 },
      { type: 'image/jpeg', quality: 0.85 },
    ]);
  });

  it('paints white under a JPEG', async () => {
    const s = stubBrowser();
    await reencodeImage(new Blob(['a']), { maxSide: 512, type: 'image/jpeg', quality: 0.9 });
    expect(s.ctx.fillRect).toHaveBeenCalled();
  });

  it('gives null when the picture cannot be decoded', async () => {
    stubBrowser({ decodeFails: true });
    expect(await reencodeImage(new Blob(['a']), { maxSide: 1600, type: 'image/webp', quality: 0.82 })).toBeNull();
  });
});
