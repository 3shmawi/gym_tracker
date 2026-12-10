import { useI18n } from '../i18n';

export const PIN_LENGTH = 6;

/** Six dots: filled for each digit typed. Never shows the digits. Left to right as drawn. */
export function PinDots({ count }: { readonly count: number }) {
  const { t } = useI18n();
  return (
    <div class="dk-dots" dir="ltr" role="img" aria-label={t('dk.sw.dots', { n: count })}>
      {Array.from({ length: PIN_LENGTH }, (_, i) => (
        <span key={i} class={i < count ? 'on' : ''} />
      ))}
    </div>
  );
}

/** The on-screen keypad (1-9, clear, 0, confirm), left to right as drawn. The keyboard works too (`usePinKeys`). */
export function PinPad({ onDigit, onClear, onConfirm, disabled, size = 'md' }: { readonly onDigit: (digit: string) => void; readonly onClear: () => void; readonly onConfirm: () => void; readonly disabled: boolean; readonly size?: 'md' | 'roomy' }) {
  const { t } = useI18n();
  const digit = (d: string) => (
    <button key={d} type="button" class="dk-key" disabled={disabled} onClick={() => { onDigit(d); }}>
      {d}
    </button>
  );
  return (
    <div class={`dk-pad ${size}`} dir="ltr">
      {['1', '2', '3', '4', '5', '6', '7', '8', '9'].map(digit)}
      <button type="button" class="dk-key quiet" disabled={disabled} aria-label={t('dk.key.clear')} onClick={onClear}>
        {t('dk.key.clear')}
      </button>
      {digit('0')}
      <button type="button" class="dk-key go" disabled={disabled} aria-label={t('dk.key.confirm')} onClick={onConfirm}>
        ✓
      </button>
    </div>
  );
}
