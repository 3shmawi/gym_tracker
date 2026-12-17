import { useCallback, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { CARDS_PER_SHEET, CardSheet, MemberCard, type CardData } from './CardView';
import { initialOf } from './memberText';
import { usePrintHost } from './printHost';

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
  /** Sends the card as a picture on WhatsApp (the button shows only when given). */
  onWhatsapp?: () => void;
  /** Saves the card as a PNG in Downloads (the button shows only when given). */
  onSaveImage?: () => void;
  /** A picture action is running: both buttons wait. */
  busy?: boolean;
  /** Why WhatsApp can't be used for this member (no number), shown next to the disabled button. */
  waDisabledReason?: string | null;
}

/** Board CardPrint: the card at real size on one side, the 8 places of the sheet on the other. */
export function CardPrintDialog({ gymName, card, initialSlot, onPrint, onCancel, onWhatsapp, onSaveImage, busy = false, waDisabledReason = null }: CardPrintDialogProps) {
  const { t } = useI18n();
  const [slot, setSlot] = useState(initialSlot);
  const current = useRef(slot);
  current.current = slot;
  const print = useRef(onPrint);
  print.current = onPrint;

  // Ctrl+P is Print here: the browser's own print of the page must not open.
  // A layout effect: the key handler is in place before the dialog is painted (no window for a key press).
  useLayoutEffect(() => {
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
        {waDisabledReason === null || onWhatsapp === undefined ? null : (
          <p class="cap" id="dk-mcard-wa-reason">
            {waDisabledReason}
          </p>
        )}
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          {onSaveImage === undefined ? null : (
            <button type="button" class="btn" disabled={busy} onClick={onSaveImage}>
              {t('dk.card.saveImage')}
            </button>
          )}
          {onWhatsapp === undefined ? null : (
            <button
              type="button"
              class="btn"
              disabled={busy || waDisabledReason !== null}
              aria-describedby={waDisabledReason === null ? undefined : 'dk-mcard-wa-reason'}
              onClick={onWhatsapp}
            >
              {t('dk.card.whatsapp')}
            </button>
          )}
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

/**
 * Prints cards: renders the sheet into the print host (only shown while printing), waits one frame,
 * calls the injected `print`; the sheet is cleared on `afterprint`, the next print or unmount.
 * `cards` has `null` for the slots to leave blank.
 */
export function useCardPrinter(print: () => void, gymName: string): (cards: readonly (CardData | null)[]) => Promise<void> {
  const printNode = usePrintHost(print);
  const gymRef = useRef(gymName);
  gymRef.current = gymName;
  return useCallback(
    (cards) => printNode(<CardSheet gymName={gymRef.current} date={localDate(new Date())} cards={cards} />),
    [printNode],
  );
}
