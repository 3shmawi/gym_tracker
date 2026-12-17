import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { barcodeBars, CARD_H, CARD_W, cardLayout, ellipsize, textDir } from '../src/desk/cardImage';
import { code128 } from '../src/desk/code128';
import { CardPrintDialog, resetCardSlot } from '../src/desk/CardPrintDialog';
import { DeskApp } from '../src/desk/DeskApp';
import { addMember, button, click, makeRig, mount, OWNER_PIN, q, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

vi.mock('../src/desk/cardImage', async (importOriginal) => {
  const real = await importOriginal<typeof import('../src/desk/cardImage')>();
  return { ...real, renderCardPng: vi.fn(() => Promise.resolve(new Blob([new Uint8Array([0x89, 0x50, 0x4e, 0x47])], { type: 'image/png' }))) };
});

describe('card picture geometry', () => {
  it('is 85.6 x 54 mm at 20 px/mm', () => {
    expect(CARD_W).toBe(1712);
    expect(CARD_H).toBe(1080);
  });

  it('keeps every box inside the card and in order, and mirrors for RTL', () => {
    for (const dir of ['ltr', 'rtl'] as const) {
      const lay = cardLayout(dir);
      for (const box of [lay.photo, lay.name, lay.bars, lay.code, lay.qr, lay.door]) {
        expect(box.x).toBeGreaterThanOrEqual(0);
        expect(box.y).toBeGreaterThanOrEqual(lay.band.h);
        expect(box.x + box.w).toBeLessThanOrEqual(CARD_W + 0.001);
        expect(box.y + box.h).toBeLessThanOrEqual(CARD_H + 0.001);
      }
      expect(lay.name.y).toBeLessThan(lay.bars.y);
      expect(lay.bars.y).toBeLessThan(lay.code.y);
    }
    const ltr = cardLayout('ltr');
    const rtl = cardLayout('rtl');
    expect(ltr.photo.x).toBeLessThan(ltr.qr.x);
    expect(rtl.photo.x).toBeGreaterThan(rtl.qr.x);
    expect(rtl.photo.x).toBeCloseTo(CARD_W - ltr.photo.x - ltr.photo.w);
  });

  it('draws the dark bars of the Code 128 widths with the quiet zone', () => {
    const widths = code128('A12345678');
    const { bars, total } = barcodeBars('A12345678');
    expect(total).toBe(widths.reduce((a, b) => a + b, 0) + 20);
    expect(bars).toHaveLength(Math.ceil(widths.length / 2));
    expect(bars[0]?.x).toBe(10);
    const last = bars[bars.length - 1];
    expect((last?.x ?? 0) + (last?.w ?? 0)).toBeLessThanOrEqual(total - 10);
    // Bars never overlap.
    bars.slice(1).forEach((bar, i) => {
      const before = bars[i];
      expect(bar.x).toBeGreaterThanOrEqual((before?.x ?? 0) + (before?.w ?? 0));
    });
  });

  it('draws no bars for a value Code 128 cannot carry', () => {
    expect(barcodeBars('x'.repeat(200)).bars).toEqual([]);
    expect(barcodeBars('أحمد').bars).toEqual([]);
  });

  it('picks the text direction from the first strong letter', () => {
    expect(textDir('منى سعيد', 'ltr')).toBe('rtl');
    expect(textDir('Mona', 'rtl')).toBe('ltr');
    expect(textDir('123 منى', 'ltr')).toBe('rtl');
    expect(textDir('123', 'rtl')).toBe('rtl');
  });

  it('cuts long text with an ellipsis, by code points', () => {
    const measure = (s: string): number => Array.from(s).length * 10;
    expect(ellipsize('short', 100, measure)).toBe('short');
    expect(ellipsize('abcdefghijklmnop', 100, measure)).toBe('abcdefghi…');
    expect(ellipsize('abc', 5, measure)).toBe('…');
    expect(ellipsize('👋'.repeat(20), 50, measure)).toBe(`${'👋'.repeat(4)}…`);
  });
});

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
  resetCardSlot();
});
afterEach(() => {
  unmount();
  vi.useRealTimers();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

class FakeClipboardItem {
  constructor(readonly items: Record<string, Blob>) {}
}

function clipboard(fail: boolean): { writes: unknown[][] } {
  const writes: unknown[][] = [];
  vi.stubGlobal('ClipboardItem', FakeClipboardItem);
  Object.defineProperty(navigator, 'clipboard', {
    configurable: true,
    value: {
      write: (items: unknown[]) => {
        if (fail) return Promise.reject(new Error('denied'));
        writes.push(items);
        return Promise.resolve();
      },
    },
  });
  return { writes };
}

async function openDialog(rig: Rig): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, 'en');
  await signIn('Owner', OWNER_PIN);
  await click(button('Members'));
  await click(button('Print card'));
}

const dialog = (): HTMLElement => q('[role=dialog]');
const inDialog = (label: string): HTMLButtonElement | null => Array.from(dialog().querySelectorAll<HTMLButtonElement>('button')).find((b) => b.textContent.trim() === label) ?? null;
const pause = async (): Promise<void> => {
  await act(() => new Promise((resolve) => setTimeout(resolve, 0)));
  await settle();
};

describe('the card dialog picture buttons', () => {
  it('shows both buttons, the WhatsApp one enabled for a member with a number', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said', { phone: '01012345678' });
    await openDialog(rig);
    expect(inDialog('Send on WhatsApp')?.disabled).toBe(false);
    expect(inDialog('Save as picture')?.disabled).toBe(false);
    expect(dialog().textContent).not.toContain('no mobile number');
  });

  it('disables WhatsApp with a visible reason when there is no usable number', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said');
    await openDialog(rig);
    const wa = inDialog('Send on WhatsApp');
    expect(wa?.disabled).toBe(true);
    expect(dialog().textContent).toContain('This member has no mobile number we can message.');
    expect(wa?.getAttribute('aria-describedby')).toBe('dk-mcard-wa-reason');
    expect(inDialog('Save as picture')?.disabled).toBe(false);
  });

  it('copies the picture, opens the chat with the digits and the text, then tells to paste', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said', { phone: '01012345678' });
    const clip = clipboard(false);
    await openDialog(rig);
    await click(inDialog('Send on WhatsApp') ?? q('.none'));
    await pause();
    expect(clip.writes).toHaveLength(1);
    expect(rig.whatsapp.calls).toHaveLength(1);
    expect(rig.whatsapp.calls[0]?.digits).toBe('201012345678');
    expect(rig.whatsapp.calls[0]?.text).toContain('Here is your membership card at');
    expect(text()).toContain('The picture is copied. In the chat press Ctrl+V, then Send.');
  });

  it('a clipboard failure shows an error and does not open WhatsApp', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said', { phone: '01012345678' });
    clipboard(true);
    await openDialog(rig);
    await click(inDialog('Send on WhatsApp') ?? q('.none'));
    await pause();
    expect(rig.whatsapp.calls).toHaveLength(0);
    expect(text()).toContain("Couldn't copy the picture.");
    expect(inDialog('Send on WhatsApp')?.disabled).toBe(false);
  });

  it('an open failure shows an error and no paste notice', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said', { phone: '01012345678' });
    clipboard(false);
    rig.whatsapp.fail = true;
    await openDialog(rig);
    await click(inDialog('Send on WhatsApp') ?? q('.none'));
    await pause();
    expect(text()).toContain('Could not open WhatsApp.');
    expect(text()).not.toContain('The picture is copied');
  });

  it('saves the picture through saveCardImage and says where', async () => {
    const rig = await makeRig();
    const made = await addMember(rig, 'Mona Said');
    await openDialog(rig);
    await click(inDialog('Save as picture') ?? q('.none'));
    await pause();
    expect(rig.saved.calls).toHaveLength(1);
    expect(rig.saved.calls[0]?.barcode).toBe(made.barcode);
    expect(atob(rig.saved.calls[0]?.pngBase64 ?? '')).toBe('\u0089PNG');
    expect(text()).toContain(`Saved to Downloads: azm-card-${made.barcode}.png`);
  });

  it('a save failure shows an error', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said');
    rig.saved.fail = true;
    await openDialog(rig);
    await click(inDialog('Save as picture') ?? q('.none'));
    await pause();
    expect(text()).toContain('The picture was not saved.');
  });
});

describe('CardPrintDialog props', () => {
  const card = { name: 'Mona Said', barcode: 'A12345678' };
  const noop = (): void => undefined;

  it('has neither picture button without the handlers', async () => {
    await show(<CardPrintDialog gymName="Gym" card={card} initialSlot={1} onPrint={noop} onCancel={noop} />, 'en');
    expect(inDialog('Send on WhatsApp')).toBeNull();
    expect(inDialog('Save as picture')).toBeNull();
  });

  it('disables both buttons while busy', async () => {
    await show(<CardPrintDialog gymName="Gym" card={card} initialSlot={1} onPrint={noop} onCancel={noop} onWhatsapp={noop} onSaveImage={noop} busy />, 'en');
    expect(inDialog('Send on WhatsApp')?.disabled).toBe(true);
    expect(inDialog('Save as picture')?.disabled).toBe(true);
  });
});
