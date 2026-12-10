import { useRef } from 'preact/hooks';
import { Icon } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { PairingCode, PairingProgress } from '../desksync/pairing';
import { PinDots, PinPad } from './PinPad';

/** The invite alphabet (no 0, 1, I, L, O): `ABCDEFGHJKMNPQRSTUVWXYZ23456789`. Typed letters become capitals. */
export function cleanCode(text: string): string {
  return text.toUpperCase().replace(/[^A-HJKMN-Z2-9]/g, '');
}

export const CODE_LENGTH = 8;

const ERROR_KEY: Record<PairingCode, MessageKey> = {
  code_unknown: 'dk.pair.err.code_unknown',
  code_expired: 'dk.pair.err.code_expired',
  code_used: 'dk.pair.err.code_used',
  throttled: 'dk.pair.err.throttled',
  offline: 'dk.pair.err.offline',
  bad_pin: 'dk.pair.err.bad_pin',
  error: 'dk.pair.err.error',
};

function ErrorLine({ code }: { readonly code: PairingCode }) {
  const { t } = useI18n();
  return (
    <p class="dk-err-line" role="alert">
      <Icon name="alert" />
      <span>{t(ERROR_KEY[code])}</span>
    </p>
  );
}

function StepLabel({ n }: { readonly n: 1 | 2 | 3 }) {
  const { t } = useI18n();
  return <div class="dk-kicker">{t('dk.pair.step', { n })}</div>;
}

// ---------------------------------------------------------------------------
// Step 1: code + device name

export interface CodeStepProps {
  /** Eight slots; an empty string is an empty box. */
  code: string[];
  deviceName: string;
  error: PairingCode | null;
  onCode: (code: string[]) => void;
  onDeviceName: (name: string) => void;
  onNext: () => void;
}

export function CodeStep({ code, deviceName, error, onCode, onDeviceName, onNext }: CodeStepProps) {
  const { t } = useI18n();
  const boxes = useRef<(HTMLInputElement | null)[]>([]);
  const focus = (i: number) => {
    boxes.current[Math.max(0, Math.min(CODE_LENGTH - 1, i))]?.focus();
  };
  const full = code.every((c) => c !== '');
  const ready = full && deviceName.trim() !== '';

  return (
    <form
      class="dk-card dk-step"
      aria-labelledby="dk-pair-title"
      onSubmit={(event) => {
        event.preventDefault();
        if (ready) onNext();
      }}
    >
      <div class="dk-logo" aria-hidden="true">
        ع
      </div>
      <StepLabel n={1} />
      <h1 id="dk-pair-title" class="dk-h">
        {t('dk.pair.codeTitle')}
      </h1>
      <p class="dk-muted">{t('dk.pair.codeHint')}</p>
      <div class="dk-code" role="group" aria-label={t('dk.pair.codeGroup')} dir="ltr">
        {code.map((char, i) => (
          <input
            key={i}
            ref={(el) => {
              boxes.current[i] = el;
            }}
            class={`dk-box${char === '' ? '' : ' on'}${error === null ? '' : ' bad'}`}
            aria-label={t('dk.pair.char', { n: i + 1 })}
            value={char}
            autoComplete="off"
            autoCapitalize="characters"
            spellcheck={false}
            // Left and right are the screen's, as drawn (the group is left to right).
            onKeyDown={(event) => {
              if (event.key === 'Backspace' && char === '' && i > 0) {
                event.preventDefault();
                onCode(code.map((c, k) => (k === i - 1 ? '' : c)));
                focus(i - 1);
              } else if (event.key === 'ArrowLeft') {
                event.preventDefault();
                focus(i - 1);
              } else if (event.key === 'ArrowRight') {
                event.preventDefault();
                focus(i + 1);
              }
            }}
            onPaste={(event) => {
              event.preventDefault();
              const pasted = cleanCode(event.clipboardData?.getData('text') ?? '').slice(0, CODE_LENGTH);
              if (pasted === '') return;
              onCode(Array.from({ length: CODE_LENGTH }, (_, k) => pasted[k] ?? ''));
              focus(pasted.length >= CODE_LENGTH ? CODE_LENGTH - 1 : pasted.length);
            }}
            onInput={(event) => {
              const input = event.currentTarget;
              let typed = cleanCode(input.value);
              // A filled box keeps its old letter in the value: the new one is what remains.
              if (typed.length > 1 && char !== '') typed = typed.replace(char, '');
              const next = code.slice();
              if (typed === '') {
                next[i] = '';
                input.value = '';
              } else {
                for (let k = 0; k < typed.length && i + k < CODE_LENGTH; k += 1) next[i + k] = typed[k] ?? '';
                input.value = next[i] ?? '';
                focus(i + typed.length);
              }
              onCode(next);
            }}
          />
        ))}
      </div>
      <div class="field">
        <label for="dk-device">{t('dk.pair.deviceName')}</label>
        <input id="dk-device" class="in" value={deviceName} maxLength={80} autoComplete="off" onInput={(e) => { onDeviceName(e.currentTarget.value); }} />
      </div>
      {error === null ? null : <ErrorLine code={error} />}
      <button type="submit" class="btn pri block dk-big" disabled={!ready}>
        {t('dk.pair.continue')}
      </button>
      <p class="dk-muted sm">{t('dk.pair.codeNote')}</p>
    </form>
  );
}

// ---------------------------------------------------------------------------
// Step 2: the owner PIN, typed twice

export interface PinStepProps {
  phase: 'first' | 'again';
  digits: number;
  message: 'mismatch' | PairingCode | null;
  /** Step 1 is behind us only when the code was typed here (not when resuming). */
  canGoBack: boolean;
  onDigit: (digit: string) => void;
  onClear: () => void;
  onConfirm: () => void;
  onBack: () => void;
}

export function PinStep({ phase, digits, message, canGoBack, onDigit, onClear, onConfirm, onBack }: PinStepProps) {
  const { t } = useI18n();
  return (
    <section class="dk-card dk-step ink" aria-labelledby="dk-pin-title">
      <div class="dk-kicker">{t('dk.pair.step', { n: 2 })}</div>
      <h1 id="dk-pin-title" class="dk-h">
        {phase === 'first' ? t('dk.pair.pinTitle') : t('dk.pair.pinAgain')}
      </h1>
      <p class="dk-muted">{phase === 'first' ? t('dk.pair.pinBody') : t('dk.pair.pinAgainBody')}</p>
      <PinDots count={digits} />
      {message === null ? null : message === 'mismatch' ? (
        <p class="dk-msg" role="alert">
          {t('dk.pair.pinMismatch')}
        </p>
      ) : (
        <p class="dk-msg" role="alert">
          {t(ERROR_KEY[message])}
        </p>
      )}
      <PinPad onDigit={onDigit} onClear={onClear} onConfirm={onConfirm} disabled={false} size="roomy" />
      <p class="dk-muted sm">{t('dk.pair.pinNote')}</p>
      {canGoBack ? (
        <button type="button" class="btn ghost dk-quiet" onClick={onBack}>
          {t('dk.back')} <kbd>Esc</kbd>
        </button>
      ) : null}
    </section>
  );
}

// ---------------------------------------------------------------------------
// Step 3: restore progress

const ORDER: PairingProgress[] = ['pair', 'owner_pin', 'download', 'renumber', 'pull', 'owner_row', 'done'];
const PERCENT: Record<PairingProgress, number> = { pair: 8, owner_pin: 16, download: 35, renumber: 60, pull: 80, owner_row: 95, done: 100 };
type ItemState = 'done' | 'active' | 'todo';

function itemStates(progress: PairingProgress): ItemState[] {
  const at = ORDER.indexOf(progress);
  const of = (start: number, end: number): ItemState => (at >= end ? 'done' : at >= start ? 'active' : 'todo');
  return [of(0, 3), of(3, 4), of(4, 6)];
}

export interface RestoreStepProps {
  gym: string | null;
  progress: PairingProgress;
  error: PairingCode | null;
  busy: boolean;
  onRetry: () => void;
}

export function RestoreStep({ gym, progress, error, busy, onRetry }: RestoreStepProps) {
  const { t } = useI18n();
  const labels: MessageKey[] = ['dk.pair.s.download', 'dk.pair.s.open', 'dk.pair.s.pull'];
  const states = itemStates(progress);
  return (
    <section class="dk-card dk-step" aria-labelledby="dk-restore-title" aria-busy={busy}>
      <StepLabel n={3} />
      <h1 id="dk-restore-title" class="dk-h">
        {gym === null || gym === '' ? t('dk.pair.restoreTitleNoGym') : t('dk.pair.restoreTitle', { gym })}
      </h1>
      <progress class="bar dk-progress" max={100} value={PERCENT[progress]} aria-label={t('dk.pair.progress')} />
      <ol class="dk-steps">
        {labels.map((label, i) => {
          const state = states[i] ?? 'todo';
          return (
            <li key={label} class={state}>
              <span class="dk-mark" aria-hidden="true">
                {state === 'done' ? '✓' : ''}
              </span>
              <span>{t(label)}</span>
              <span class="sr-only">{t(state === 'done' ? 'dk.pair.stepDone' : state === 'active' ? 'dk.pair.stepActive' : 'dk.pair.stepTodo')}</span>
            </li>
          );
        })}
      </ol>
      <p class="dk-note">{t('dk.pair.resume')}</p>
      {error === null ? null : <ErrorLine code={error} />}
      {error === null ? null : (
        <button type="button" class="btn pri block" disabled={busy} onClick={onRetry}>
          {t('dk.retry')}
        </button>
      )}
    </section>
  );
}
