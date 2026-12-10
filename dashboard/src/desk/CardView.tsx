import { useI18n } from '../i18n';
import { code128 } from './code128';
import { initialOf } from './memberText';
import { qrPath } from './qrSvg';

export const CARDS_PER_SHEET = 8;
/** Quiet zone of a Code 128 barcode, in modules, on each side. */
const QUIET = 10;

export interface CardData {
  name: string;
  barcode: string;
  /** An object URL of the member's photo (null or missing: the initial is shown). */
  photoUrl?: string | null;
}

/** The barcode as bars (one rect each); a value Code 128 can't carry draws nothing but keeps its text. */
function Barcode({ value }: { readonly value: string }) {
  let widths: number[];
  try {
    widths = code128(value);
  } catch {
    widths = [];
  }
  const total = widths.reduce((sum, w) => sum + w, 0) + 2 * QUIET;
  const bars: { x: number; w: number }[] = [];
  let x = QUIET;
  widths.forEach((w, index) => {
    if (index % 2 === 0) bars.push({ x, w });
    x += w;
  });
  return (
    <svg class="dk-mcard-bars" viewBox={`0 0 ${total} 10`} preserveAspectRatio="none" aria-hidden="true" focusable="false" shape-rendering="crispEdges">
      {bars.map((bar) => (
        <rect key={bar.x} x={bar.x} y="0" width={bar.w} height="10" />
      ))}
    </svg>
  );
}

function Qr({ value }: { readonly value: string }) {
  const { size, d } = qrPath(value);
  return (
    <svg class="dk-mcard-qr" viewBox={`-2 -2 ${size + 4} ${size + 4}`} aria-hidden="true" focusable="false" shape-rendering="crispEdges">
      <path d={d} />
    </svg>
  );
}

/** One member card at real size (85.6 × 54 mm): used in the preview and on the sheet. */
export function MemberCard({ gymName, name, barcode, initial, photoUrl = null }: { readonly gymName: string; readonly name: string; readonly barcode: string; readonly initial: string; readonly photoUrl?: string | null }) {
  const { t } = useI18n();
  return (
    <div class="dk-mcard">
      <div class="dk-mcard-band">
        <b class="dk-ell" dir="auto">
          {gymName}
        </b>
        <span>{t('dk.card.band')}</span>
      </div>
      <div class="dk-mcard-body">
        <div class="dk-mcard-photo" aria-hidden="true">
          {photoUrl === null ? initial : <img src={photoUrl} alt="" />}
        </div>
        <div class="dk-mcard-main">
          <b class="dk-mcard-name" dir="auto" title={name}>
            {name}
          </b>
          <Barcode value={barcode} />
          <span class="dk-mcard-code" dir="ltr">
            {barcode}
          </span>
        </div>
        <Qr value={barcode} />
      </div>
      <p class="dk-mcard-door">{t('dk.card.door')}</p>
    </div>
  );
}

/** What prints: A4 sheets of 8 cards (2 × 4); `null` is a slot left blank. Hidden on screen. */
export function CardSheet({ gymName, date, cards }: { readonly gymName: string; readonly date: string; readonly cards: readonly (CardData | null)[] }) {
  const { t } = useI18n();
  const sheets: (CardData | null)[][] = [];
  for (let i = 0; i < cards.length; i += CARDS_PER_SHEET) sheets.push(cards.slice(i, i + CARDS_PER_SHEET));
  return (
    <section class="dk-print" aria-hidden="true">
      {sheets.map((sheet, index) => (
        <div class="dk-sheet" key={index}>
          <p class="dk-sheet-head">
            <span dir="auto">{t('dk.card.sheetHead', { gym: gymName })}</span>
            <span dir="ltr">{date}</span>
          </p>
          <div class="dk-sheet-grid">
            {Array.from({ length: CARDS_PER_SHEET }, (_, slot) => {
              const card = sheet[slot] ?? null;
              return card === null ? (
                <div class="dk-slot blank" key={slot} />
              ) : (
                <div class="dk-slot" key={slot}>
                  <MemberCard gymName={gymName} name={card.name} barcode={card.barcode} initial={initialOf(card.name)} photoUrl={card.photoUrl ?? null} />
                </div>
              );
            })}
          </div>
          <p class="dk-sheet-foot">{t('dk.card.sheetFoot')}</p>
        </div>
      ))}
    </section>
  );
}
