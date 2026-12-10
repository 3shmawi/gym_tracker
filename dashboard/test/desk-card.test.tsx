import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { CardSheet } from '../src/desk/CardView';
import { resetCardSlot } from '../src/desk/CardPrintDialog';
import { code128 } from '../src/desk/code128';
import { DeskApp } from '../src/desk/DeskApp';
import { anonymizeCustomer } from '../src/desksync/customers';
import { addMember, button, click, ctxFor, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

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
});

interface Slot {
  blank: boolean;
  name: string | null;
  code: string | null;
}

/** What the print sheet holds right now (read inside the print spy: it is cleared afterwards). */
const sheetNow = (): { sheets: number; slots: Slot[] } => ({
  sheets: document.querySelectorAll('.dk-print .dk-sheet').length,
  slots: Array.from(document.querySelectorAll('.dk-print .dk-slot')).map((slot) => ({
    blank: slot.classList.contains('blank'),
    name: slot.querySelector('.dk-mcard-name')?.textContent ?? null,
    code: slot.querySelector('.dk-mcard-code')?.textContent ?? null,
  })),
});

function spyPrint(rig: Rig): { calls: ReturnType<typeof sheetNow>[] } {
  const calls: ReturnType<typeof sheetNow>[] = [];
  rig.deps.print = () => {
    calls.push(sheetNow());
  };
  return { calls };
}

async function toMembers(rig: Rig): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, 'en');
  await signIn('Owner', OWNER_PIN);
  await click(button('Members'));
}

/** Printing waits one frame (or 60 ms) for the sheet to render. */
const frame = async (): Promise<void> => {
  await act(() => new Promise((resolve) => setTimeout(resolve, 120)));
  await settle();
};

const dialog = (): HTMLElement => q('[role=dialog]');
const slotButtons = (): HTMLButtonElement[] => Array.from(dialog().querySelectorAll<HTMLButtonElement>('.dk-slot-btn'));
const pressed = (): number => slotButtons().findIndex((b) => b.getAttribute('aria-pressed') === 'true') + 1;
const openCard = async (): Promise<void> => {
  await click(button('Print card'));
};
const printInDialog = (): Promise<void> => click(dialog().querySelector<HTMLButtonElement>('.btn.pri') ?? q('.nothing'));
const rowChecks = (): HTMLInputElement[] => Array.from(root().querySelectorAll<HTMLInputElement>('tbody .dk-row-check'));
const headCheck = (): HTMLInputElement => q<HTMLInputElement>('thead .dk-row-check');
const names = (): string[] => Array.from(root().querySelectorAll('.dk-table tbody th b')).map((b) => b.textContent);

async function oneMember(): Promise<Rig> {
  const rig = await makeRig();
  await addMember(rig, 'Mona Said', { start: 0, pay: 50_000 });
  return rig;
}

async function nine(): Promise<Rig> {
  const rig = await makeRig();
  for (let i = 1; i <= 9; i += 1) await addMember(rig, `Member ${String(i).padStart(2, '0')}`);
  return rig;
}

describe('the print card dialog', () => {
  it('shows the card, the heading and 8 slots with the first one chosen', async () => {
    const rig = await oneMember();
    await toMembers(rig);
    await openCard();
    expect(dialog().querySelector('h2')?.textContent).toBe('Print card');
    expect(dialog().textContent).toContain('Mona Said');
    expect(dialog().querySelector('.dk-mcard .dk-mcard-name')?.textContent).toBe('Mona Said');
    expect(slotButtons()).toHaveLength(8);
    expect(slotButtons().map((b) => b.textContent)).toEqual(['1', '2', '3', '4', '5', '6', '7', '8']);
    expect(pressed()).toBe(1);
    expect(dialog().textContent).toContain('To finish a sheet you printed from before.');
    expect(dialog().textContent).not.toContain('are used');
  });

  it('picking slot 4 marks 1 to 3 used (still focusable); clicking a used slot selects it instead', async () => {
    const rig = await oneMember();
    await toMembers(rig);
    await openCard();
    await click(slotButtons()[3] as HTMLElement);
    expect(pressed()).toBe(4);
    expect(slotButtons().map((b) => b.getAttribute('aria-disabled'))).toEqual(['true', 'true', 'true', null, null, null, null, null]);
    expect(slotButtons().every((b) => !b.disabled)).toBe(true);
    expect(dialog().textContent).toContain('The first 3 are used.');
    await click(slotButtons()[1] as HTMLElement);
    expect(pressed()).toBe(2);
    expect(dialog().textContent).toContain('The first 1 are used.');
  });

  it('Print calls the injected print once with 3 blanks and the card, then closes', async () => {
    const rig = await oneMember();
    const spy = spyPrint(rig);
    await toMembers(rig);
    await openCard();
    await click(slotButtons()[3] as HTMLElement);
    await printInDialog();
    await frame();
    expect(spy.calls).toHaveLength(1);
    const { sheets, slots } = spy.calls[0] ?? { sheets: 0, slots: [] };
    expect(sheets).toBe(1);
    expect(slots).toHaveLength(8);
    expect(slots.slice(0, 3).every((s) => s.blank)).toBe(true);
    expect(slots[3]).toMatchObject({ blank: false, name: 'Mona Said' });
    expect(slots[3]?.code).toMatch(/^A\d{8}$/);
    expect(slots.slice(4).every((s) => s.blank)).toBe(true);
    expect(document.querySelector('[role=dialog]')).toBeNull();
    // The sheet stays until the print window is done (a WebView's print() may return early).
    expect(document.querySelector('.dk-print')).not.toBeNull();
    window.dispatchEvent(new Event('afterprint'));
    expect(document.querySelector('.dk-print')).toBeNull();
    expect(text()).toContain('Opened the print window for 1 card(s).');
  });

  it('Ctrl+P prints and keeps the browser from printing the page', async () => {
    const rig = await oneMember();
    const spy = spyPrint(rig);
    await toMembers(rig);
    await openCard();
    const event = new KeyboardEvent('keydown', { key: 'p', ctrlKey: true, bubbles: true, cancelable: true });
    await act(() => {
      document.dispatchEvent(event);
    });
    await frame();
    expect(event.defaultPrevented).toBe(true);
    expect(spy.calls).toHaveLength(1);
    expect(spy.calls[0]?.slots[0]).toMatchObject({ blank: false, name: 'Mona Said' });
  });

  it('Esc cancels without printing', async () => {
    const rig = await oneMember();
    const spy = spyPrint(rig);
    await toMembers(rig);
    await openCard();
    await press('Escape');
    expect(document.querySelector('[role=dialog]')).toBeNull();
    expect(spy.calls).toHaveLength(0);
  });

  it('the next dialog starts on the slot after the last printed one, 8 wraps to 1', async () => {
    const rig = await oneMember();
    spyPrint(rig);
    await toMembers(rig);
    await openCard();
    await click(slotButtons()[3] as HTMLElement);
    await printInDialog();
    await frame();
    await openCard();
    expect(pressed()).toBe(5);
    await click(slotButtons()[7] as HTMLElement);
    await printInDialog();
    await frame();
    await openCard();
    expect(pressed()).toBe(1);
  });

  it('is in Arabic too: title, slot hint and the Print button', async () => {
    const rig = await oneMember();
    spyPrint(rig);
    await show(<DeskApp deps={rig.deps} />, 'ar');
    await signIn('Owner', OWNER_PIN);
    await click(button('الأعضاء'));
    await click(button('طباعة كارنيه'));
    expect(dialog().querySelector('h2')?.textContent).toBe('طباعة الكارنيه');
    expect(dialog().textContent).toContain('مكانه في الورقة');
    expect(dialog().querySelector('.btn.pri')?.textContent).toContain('اطبع');
  });
});

describe('batch printing', () => {
  it('selecting some rows shows the bar with sheets; Clear empties it', async () => {
    const rig = await nine();
    await toMembers(rig);
    expect(document.querySelector('.dk-selbar')).toBeNull();
    for (const box of rowChecks().slice(0, 3)) await click(box);
    expect(q('.dk-selbar').textContent).toContain('3 selected · 1 A4 sheet');
    expect(button('Print 3 cards')).toBeTruthy();
    expect(headCheck().indeterminate).toBe(true);
    expect(rowChecks()[0]?.getAttribute('aria-label')).toBe(`Select ${names()[0] ?? ''}`);
    await click(button('Clear'));
    expect(document.querySelector('.dk-selbar')).toBeNull();
    expect(rowChecks().every((box) => !box.checked)).toBe(true);
  });

  it('select all of 9 says 2 sheets and prints them in list order from slot 1', async () => {
    const rig = await nine();
    const spy = spyPrint(rig);
    await toMembers(rig);
    await click(headCheck());
    expect(q('.dk-selbar').textContent).toContain('9 selected · 2 A4 sheets');
    const listed = names();
    await click(button('Print 9 cards'));
    await frame();
    expect(spy.calls).toHaveLength(1);
    const { sheets, slots } = spy.calls[0] ?? { sheets: 0, slots: [] };
    expect(sheets).toBe(2);
    expect(slots).toHaveLength(16);
    expect(slots.slice(0, 9).map((s) => s.name)).toEqual(listed);
    expect(slots.slice(9).every((s) => s.blank)).toBe(true);
    // The sheet stays until the print window is done (a WebView's print() may return early).
    expect(document.querySelector('.dk-print')).not.toBeNull();
    window.dispatchEvent(new Event('afterprint'));
    expect(document.querySelector('.dk-print')).toBeNull();
    // Select all again after un-ticking one, then toggling the head clears everything.
    await click(headCheck());
    expect(document.querySelector('.dk-selbar')).toBeNull();
  });

  it('a new search starts the selection over', async () => {
    const rig = await nine();
    await toMembers(rig);
    await click(headCheck());
    expect(document.querySelector('.dk-selbar')).not.toBeNull();
    await fill(q<HTMLInputElement>('.dk-list-col input[type=search]'), 'Member 0');
    expect(document.querySelector('.dk-selbar')).toBeNull();
  });

  it('a deleted member has no checkbox', async () => {
    const rig = await nine();
    const added = await addMember(rig, 'Gone Gamal');
    const actor = { staff: { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true } };
    await anonymizeCustomer(ctxFor(rig), actor, added.id);
    await toMembers(rig);
    expect(rowChecks()).toHaveLength(9);
    expect(root().querySelector('[aria-label="Select Gone Gamal"]')).toBeNull();
  });
});

describe('the panel button', () => {
  it('is there for a member (a deleted member has no actions at all)', async () => {
    const rig = await oneMember();
    const gone = await addMember(rig, 'Gone Gamal', { start: 0 });
    const actor = { staff: { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true } };
    await anonymizeCustomer(ctxFor(rig), actor, gone.id);
    await toMembers(rig);
    expect(button('Print card').disabled).toBe(false);
  });
});

describe('the sheet', () => {
  const cards = Array.from({ length: 9 }, (_, i) => ({ name: `Member ${String(i + 1)}`, barcode: `A0000000${String(i + 1)}` }));

  it('renders ceil(n / 8) sheets of 8 slots with the date, head and foot', async () => {
    await show(<CardSheet gymName="Iron Gym" date="2026-12-10" cards={cards} />);
    expect(document.querySelectorAll('.dk-sheet')).toHaveLength(2);
    expect(document.querySelectorAll('.dk-slot')).toHaveLength(16);
    expect(document.querySelectorAll('.dk-slot.blank')).toHaveLength(7);
    expect(q('.dk-sheet-head').textContent).toContain('Iron Gym · Member cards · Cut along the dashed line');
    expect(q('.dk-sheet-head').textContent).toContain('2026-12-10');
    expect(q('.dk-sheet-foot').textContent).toBe('85.6 × 54 mm (bank card size) · 8 per sheet');
    expect(q('.dk-mcard-door').textContent).toBe('Show the card at the door · or the card in the Azm app');
  });

  it('puts null slots first as blanks and keeps the card order', async () => {
    await show(<CardSheet gymName="G" date="d" cards={[null, null, cards[0] ?? null]} />);
    expect(document.querySelectorAll('.dk-sheet')).toHaveLength(1);
    const slots = Array.from(document.querySelectorAll('.dk-slot'));
    expect(slots.map((s) => s.classList.contains('blank'))).toEqual([true, true, false, true, true, true, true, true]);
  });

  it('names are dir=auto, the barcode text is dir=ltr, the barcode has the expected bars, and a QR is drawn', async () => {
    await show(<CardSheet gymName="Iron Gym" date="d" cards={[{ name: 'أحمد علي', barcode: 'A00000001' }]} />, 'ar');
    expect(q('.dk-mcard-name').getAttribute('dir')).toBe('auto');
    expect(q('.dk-mcard-name').textContent).toBe('أحمد علي');
    expect(q('.dk-mcard-code').getAttribute('dir')).toBe('ltr');
    expect(q('.dk-mcard-code').textContent).toBe('A00000001');
    const bars = code128('A00000001').filter((_, i) => i % 2 === 0).length;
    expect(document.querySelectorAll('.dk-mcard-bars rect')).toHaveLength(bars);
    expect(q('.dk-mcard-qr path').getAttribute('d')?.length).toBeGreaterThan(0);
    expect(q('.dk-mcard-photo').textContent).toBe('أ');
    expect(q('.dk-mcard-band').textContent).toContain('كارنيه عضوية');
  });

  it('hostile names stay text', async () => {
    const long = 'N'.repeat(80);
    await show(<CardSheet gymName="<img src=x onerror=alert(1)>" date="d" cards={[{ name: '<script>alert(1)</script>', barcode: 'A00000001' }, { name: long, barcode: 'A00000002' }]} />);
    expect(document.querySelector('.dk-print script')).toBeNull();
    expect(document.querySelector('.dk-print img')).toBeNull();
    const nameEls = Array.from(document.querySelectorAll('.dk-mcard-name'));
    expect(nameEls[0]?.textContent).toBe('<script>alert(1)</script>');
    expect(nameEls[1]?.textContent).toBe(long);
    // The name is a one-line box that the stylesheet ellipsises; the full text stays in the title.
    expect(nameEls[1]?.getAttribute('title')).toBe(long);
  });

  it('a barcode Code 128 cannot carry still prints its text, without bars', async () => {
    await show(<CardSheet gymName="G" date="d" cards={[{ name: 'Odd', barcode: 'é' }]} />);
    expect(document.querySelectorAll('.dk-mcard-bars rect')).toHaveLength(0);
    expect(q('.dk-mcard-code').textContent).toBe('é');
  });
});
