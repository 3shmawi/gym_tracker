// The member card as a PNG (85.6 x 54 mm at 20 px/mm), drawn on a 2D canvas to match `MemberCard`
// (CardView.tsx, `.dk-mcard*` in desk.css): used to copy it to the clipboard for WhatsApp and to
// save it to Downloads. No SVG rasterising and no foreignObject. The geometry is pure functions so
// tests do not need a canvas.
import { code128 } from './code128';
import { initialOf } from './memberText';
import { qrPath } from './qrSvg';
import type { CardData } from './CardView';

export const PX_PER_MM = 20;
export const CARD_W = Math.round(85.6 * PX_PER_MM);
export const CARD_H = 54 * PX_PER_MM;
const mm = (n: number): number => n * PX_PER_MM;
/** CSS points to pixels at this scale. */
const pt = (n: number): number => (n * 25.4 * PX_PER_MM) / 72;
/** Quiet zone of a Code 128 barcode, in modules, on each side (same as CardView). */
const QUIET = 10;

const INK = '#000';
const PAPER = '#fff';
const BAND = '#111';

export interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface CardLayout {
  band: Box;
  photo: Box;
  name: Box;
  bars: Box;
  code: Box;
  qr: Box;
  door: Box;
  bandPad: number;
}

/** Mirrors a box inside the card width for right-to-left. */
const flip = (box: Box, rtl: boolean): Box => (rtl ? { ...box, x: CARD_W - box.x - box.w } : box);

/** Where everything goes, in pixels. The body row is photo, main column, QR (mirrored in RTL). */
export function cardLayout(dir: 'ltr' | 'rtl'): CardLayout {
  const rtl = dir === 'rtl';
  const pad = mm(3);
  const gap = mm(2.5);
  const bandH = mm(9);
  const doorH = pt(6.5) * 1.25 + mm(1.5);
  const bodyTop = bandH;
  const bodyH = CARD_H - bandH - doorH;
  const side = mm(17);
  const mainW = CARD_W - 2 * pad - 2 * side - 2 * gap;
  const nameH = pt(10) * 1.3;
  const barsH = mm(9);
  const codeH = pt(7) * 1.3;
  const colGap = mm(1);
  const colH = nameH + barsH + codeH + 2 * colGap;
  const colTop = bodyTop + (bodyH - colH) / 2;
  const mainX = pad + side + gap;
  return {
    band: { x: 0, y: 0, w: CARD_W, h: bandH },
    bandPad: pad,
    photo: flip({ x: pad, y: bodyTop + (bodyH - side) / 2, w: side, h: side }, rtl),
    name: flip({ x: mainX, y: colTop, w: mainW, h: nameH }, rtl),
    bars: flip({ x: mainX, y: colTop + nameH + colGap, w: mainW, h: barsH }, rtl),
    code: flip({ x: mainX, y: colTop + nameH + barsH + 2 * colGap, w: mainW, h: codeH }, rtl),
    qr: flip({ x: CARD_W - pad - side, y: bodyTop + (bodyH - side) / 2, w: side, h: side }, rtl),
    door: { x: 0, y: CARD_H - doorH, w: CARD_W, h: doorH },
  };
}

export interface Bar {
  x: number;
  w: number;
}

/** The barcode's dark bars in module units (quiet zone included in `total`); a value Code 128 can't carry gives none. */
export function barcodeBars(value: string): { bars: Bar[]; total: number } {
  let widths: number[];
  try {
    widths = code128(value);
  } catch {
    widths = [];
  }
  const total = widths.reduce((sum, w) => sum + w, 0) + 2 * QUIET;
  const bars: Bar[] = [];
  let x = QUIET;
  widths.forEach((w, index) => {
    if (index % 2 === 0) bars.push({ x, w });
    x += w;
  });
  return { bars, total };
}

/** Longest start of `text` (by code points) that fits `maxWidth` with a trailing ellipsis; `text` itself if it fits. */
export function ellipsize(text: string, maxWidth: number, measure: (s: string) => number): string {
  if (measure(text) <= maxWidth) return text;
  const chars = Array.from(text);
  let lo = 0;
  let hi = chars.length;
  while (lo < hi) {
    const mid = Math.ceil((lo + hi) / 2);
    if (measure(`${chars.slice(0, mid).join('').trimEnd()}…`) <= maxWidth) lo = mid;
    else hi = mid - 1;
  }
  return lo === 0 ? '…' : `${chars.slice(0, lo).join('').trimEnd()}…`;
}

export interface CardImageOptions {
  gymName: string;
  t: (key: 'dk.card.band' | 'dk.card.door') => string;
  dir: 'ltr' | 'rtl';
  /** A decoded photo, or null for the initial. */
  photo?: CanvasImageSource | null;
}

const SANS = '"Inter","Cairo",sans-serif';
const font = (weight: number, px: number): string => `${String(weight)} ${px.toFixed(1)}px ${SANS}`;

type Ctx = CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D;

function text(ctx: Ctx, value: string, box: Box, opts: { size: number; weight: number; color: string; align: 'left' | 'right' | 'center'; dir: 'ltr' | 'rtl'; spacing?: string }): void {
  ctx.font = font(opts.weight, opts.size);
  ctx.fillStyle = opts.color;
  ctx.direction = opts.dir;
  ctx.textBaseline = 'middle';
  ctx.letterSpacing = opts.spacing ?? '0px';
  const fitted = ellipsize(value, box.w, (s) => ctx.measureText(s).width);
  ctx.textAlign = opts.align;
  const x = opts.align === 'center' ? box.x + box.w / 2 : opts.align === 'left' ? box.x : box.x + box.w;
  ctx.fillText(fitted, x, box.y + box.h / 2);
  ctx.letterSpacing = '0px';
}

/** Like CSS `dir="auto"`: the direction of the first strong character (Arabic and Hebrew ranges are right-to-left). */
export function textDir(value: string, fallback: 'ltr' | 'rtl'): 'ltr' | 'rtl' {
  for (const ch of value) {
    if (/[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]/.test(ch)) return 'rtl';
    if (/\p{L}/u.test(ch)) return 'ltr';
  }
  return fallback;
}

/** Draws the card on `ctx` (CARD_W x CARD_H). */
export function drawMemberCard(ctx: Ctx, card: CardData, opts: CardImageOptions): void {
  const { dir } = opts;
  const lay = cardLayout(dir);
  const startSide = dir === 'rtl' ? 'right' : 'left';
  ctx.fillStyle = PAPER;
  ctx.fillRect(0, 0, CARD_W, CARD_H);

  // Band: gym name at the start, the label at the end.
  ctx.fillStyle = BAND;
  ctx.fillRect(lay.band.x, lay.band.y, lay.band.w, lay.band.h);
  const label = opts.t('dk.card.band');
  ctx.font = font(700, pt(8));
  const labelW = Math.ceil(ctx.measureText(label).width);
  const inner: Box = { x: lay.bandPad, y: 0, w: CARD_W - 2 * lay.bandPad, h: lay.band.h };
  const gap = mm(3);
  const nameBox: Box = dir === 'rtl' ? { ...inner, x: inner.x + labelW + gap, w: inner.w - labelW - gap } : { ...inner, w: inner.w - labelW - gap };
  const labelBox: Box = dir === 'rtl' ? { ...inner, w: labelW } : { ...inner, x: inner.x + inner.w - labelW, w: labelW };
  text(ctx, opts.gymName, nameBox, { size: pt(9), weight: 800, color: '#fff', align: startSide, dir: textDir(opts.gymName, dir) });
  text(ctx, label, labelBox, { size: pt(8), weight: 700, color: '#fff', align: startSide, dir: textDir(label, dir) });

  // Photo or initial.
  const { photo } = lay;
  const radius = mm(2);
  ctx.save();
  ctx.beginPath();
  ctx.roundRect(photo.x, photo.y, photo.w, photo.h, radius);
  ctx.clip();
  if (opts.photo === undefined || opts.photo === null) {
    text(ctx, initialOf(card.name), photo, { size: pt(20), weight: 800, color: INK, align: 'center', dir });
  } else {
    // object-fit: cover
    const src = opts.photo as { width?: number; height?: number };
    const sw = src.width ?? photo.w;
    const sh = src.height ?? photo.h;
    const scale = Math.max(photo.w / sw, photo.h / sh);
    const dw = sw * scale;
    const dh = sh * scale;
    ctx.drawImage(opts.photo, photo.x + (photo.w - dw) / 2, photo.y + (photo.h - dh) / 2, dw, dh);
  }
  ctx.restore();
  ctx.strokeStyle = INK;
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.roundRect(photo.x + 1, photo.y + 1, photo.w - 2, photo.h - 2, radius);
  ctx.stroke();

  // Name, barcode, code.
  text(ctx, card.name, lay.name, { size: pt(10), weight: 800, color: INK, align: startSide, dir: textDir(card.name, dir) });
  const { bars, total } = barcodeBars(card.barcode);
  const unit = lay.bars.w / total;
  ctx.fillStyle = INK;
  for (const bar of bars) ctx.fillRect(lay.bars.x + bar.x * unit, lay.bars.y, bar.w * unit, lay.bars.h);
  text(ctx, card.barcode, lay.code, { size: pt(7), weight: 700, color: INK, align: startSide, dir: 'ltr', spacing: '0.25em' });

  // QR: the viewBox is -2 -2 size+4 size+4, like the on-screen card.
  const { size, d } = qrPath(card.barcode);
  const scale = lay.qr.w / (size + 4);
  ctx.save();
  ctx.translate(lay.qr.x + 2 * scale, lay.qr.y + 2 * scale);
  ctx.scale(scale, scale);
  ctx.fillStyle = INK;
  ctx.fill(new Path2D(d));
  ctx.restore();

  // The door note.
  text(ctx, opts.t('dk.card.door'), lay.door, { size: pt(6.5), weight: 700, color: INK, align: 'center', dir });
}

async function loadImage(url: string): Promise<HTMLImageElement | null> {
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    return img;
  } catch {
    return null;
  }
}

/** The card as a PNG blob. A photo that does not load falls back to the initial. */
export async function renderCardPng(card: CardData, opts: { gymName: string; t: CardImageOptions['t']; dir: 'ltr' | 'rtl' }): Promise<Blob> {
  await document.fonts.ready;
  const photo = card.photoUrl === undefined || card.photoUrl === null ? null : await loadImage(card.photoUrl);
  const canvas = document.createElement('canvas');
  canvas.width = CARD_W;
  canvas.height = CARD_H;
  const ctx = canvas.getContext('2d');
  if (ctx === null) throw new Error('no_canvas');
  drawMemberCard(ctx, card, { ...opts, photo });
  return new Promise<Blob>((resolve, reject) => {
    canvas.toBlob((blob) => {
      if (blob === null) reject(new Error('no_png'));
      else resolve(blob);
    }, 'image/png');
  });
}

/** A blob as base64 (what `save_card_image` takes). */
export async function blobToBase64(blob: Blob): Promise<string> {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(binary);
}
