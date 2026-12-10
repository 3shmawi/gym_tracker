import { render } from 'preact';
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { I18nContext, useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { CARDS_PER_SHEET, CardSheet, MemberCard, type CardData } from './CardView';
import { initialOf } from './memberText';

// The slot the next dialog opens on, kept for this computer session (module memory, no storage).
let nextSlot = 1;

/** Notes that `count` cards were printed from `start` on: the next dialog opens after the last one. */
export function rememberPrinted(start: number, count: number): void {
  const last = ((start - 1 + Math.max(count, 1) - 1) % CARDS_PER_SHEET) + 1;
  nextSlot = (last % CARDS_PER_SHEET) + 1;
}

/** For tests: back to slot 1. */
export function resetCardSlot(): void {
  nextSlot = 1;
}

export const currentCardSlot = (): number => nextSlot;

const slots = Array.from({ length: CARDS_PER_SHEET }, (_, i) => i + 1);

export interface CardPrintDialogProps {
  gymName: string;
  card: CardData;
  initialSlot: number;
  onPrint: (slot: number) => void;
  onCancel: () => void;
}

/** Board CardPrint: the card at real size on one side, the 8 places of the sheet on the other. */
export function CardPrintDialog({ gymName, card, initialSlot, onPrint, onCancel }: CardPrintDialogProps) {
  const { t } = useI18n();
  const [slot, setSlot] = useState(initialSlot);
  const current = useRef(slot);
  current.current = slot;
  const print = useRef(onPrint);
  print.current = onPrint;

  // Ctrl+P is Print here: the browser's own print of the page must not open.
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (!event.ctrlKey || event.altKey || event.metaKey) return;
      if (event.key.toLowerCase() !== 'p' && event.code !== 'KeyP') return;
      event.preventDefault();
      print.current(current.current);
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  const [first = '', ...rest] = t('dk.card.title').split(' ');
  return (
    <Dialog titleId="dk-mcard-title" onClose={onCancel} initialFocus='[aria-pressed="true"]' className="dk-mcard-dialog">
      <div class="stack">
        <div>
          <h2 id="dk-mcard-title" class="h2">
            {first} <span class="acc">{rest.join(' ')}</span>
          </h2>
          <p class="sub dk-mcard-kicker">
            <bdi>{card.name}</bdi> · <bdi dir="ltr">{card.barcode}</bdi>
          </p>
        </div>
        <div class="dk-mcard-cols">
          <div class="dk-mcard-prev">
            <h3 class="cap">{t('dk.card.preview')}</h3>
            <MemberCard gymName={gymName} name={card.name} barcode={card.barcode} initial={initialOf(card.name)} photoUrl={card.photoUrl ?? null} />
          </div>
          <fieldset class="dk-slots">
            <legend>{t('dk.card.place')}</legend>
            <p class="sub">
              {t('dk.card.slotHint')}
              {slot > 1 ? ` ${t('dk.card.slotsUsed', { n: slot - 1 })}` : ''}
            </p>
            <div class="dk-slot-grid">
              {slots.map((n) => (
                <button
                  key={n}
                  type="button"
                  class={`dk-slot-btn${n < slot ? ' used' : ''}`}
                  aria-pressed={n === slot}
                  aria-disabled={n < slot ? 'true' : undefined}
                  aria-label={t('dk.card.slot', { n })}
                  onClick={() => {
                    setSlot(n);
                  }}
                >
                  <span class="num" aria-hidden="true">
                    {n}
                  </span>
                </button>
              ))}
            </div>
          </fieldset>
        </div>
        <p class="cap">{t('dk.card.note')}</p>
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button
            type="button"
            class="btn pri"
            onClick={() => {
              onPrint(slot);
            }}
          >
            {t('dk.card.print')} <kbd>Ctrl P</kbd>
          </button>
        </div>
      </div>
    </Dialog>
  );
}

const localDate = (now: Date): string => `${String(now.getFullYear())}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`;

const nextFrame = (): Promise<void> =>
  new Promise<void>((resolve) => {
    // A hidden window may never get a frame: the timer is the way out.
    const timer = setTimeout(resolve, 60);
    if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(() => {
        clearTimeout(timer);
        resolve();
      });
    }
  });

/**
 * Prints cards: renders the sheet into the document (only while printing), waits one frame,
 * calls the injected `print`; the sheet is cleared on `afterprint`, the next print or unmount.
 * `cards` has `null` for the slots to leave blank.
 */
export function useCardPrinter(print: () => void, gymName: string): (cards: readonly (CardData | null)[]) => Promise<void> {
  const i18n = useI18n();
  const i18nRef = useRef(i18n);
  i18nRef.current = i18n;
  const printRef = useRef(print);
  printRef.current = print;
  const gymRef = useRef(gymName);
  gymRef.current = gymName;
  const host = useRef<HTMLDivElement | null>(null);

  const clear = useCallback((): void => {
    if (host.current === null) return;
    render(null, host.current);
    host.current.remove();
    host.current = null;
  }, []);

  useEffect(() => {
    window.addEventListener('afterprint', clear);
    return () => {
      window.removeEventListener('afterprint', clear);
      clear();
    };
  }, [clear]);

  return useCallback(
    async (cards) => {
      clear();
      const el = document.createElement('div');
      el.className = 'dk-print-host';
      document.body.appendChild(el);
      host.current = el;
      render(
        <I18nContext.Provider value={i18nRef.current}>
          <CardSheet gymName={gymRef.current} date={localDate(new Date())} cards={cards} />
        </I18nContext.Provider>,
        el,
      );
      await nextFrame();
      // Not cleared here: a WebView's print() may return before the page is printed.
      // The sheet is hidden on screen; `afterprint`, the next print or leaving the page clears it.
      printRef.current();
    },
    [clear],
  );
}
