import { useEffect, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { formatCode, type PairingCode } from './api';

/** How long a code works (desk_pairings.expires_at default). The countdown counts from the moment the code arrives, so a wrong clock cannot change it. */
export const CODE_LIFETIME_MS = 10 * 60 * 1000;

/** "9:41": minutes and seconds left, rounded up so 0:00 only shows when the code is dead. */
export function clock(msLeft: number): string {
  const total = Math.max(0, Math.ceil(msLeft / 1000));
  const m = Math.floor(total / 60);
  const s = total % 60;
  return `${String(m)}:${String(s).padStart(2, '0')}`;
}

/** Time left, re-read every second until it runs out. */
export function useCountdown(startedAt: number, lifetime: number = CODE_LIFETIME_MS): number {
  const left = () => Math.max(0, lifetime - (Date.now() - startedAt));
  const [value, setValue] = useState(left);
  useEffect(() => {
    setValue(left());
    const timer = setInterval(() => {
      const next = left();
      setValue(next);
      if (next <= 0) clearInterval(timer);
    }, 1000);
    return () => {
      clearInterval(timer);
    };
    // `left` only reads the two values below.
  }, [startedAt, lifetime]);
  return value;
}

/**
 * The code for a new PC: 8 characters as XXXX-XXXX, a live countdown from
 * 10:00 and a copy button. At 0 the code is gone and a new one is offered.
 */
export function PairingCodeCard({
  code,
  startedAt,
  online,
  busy,
  onNew,
}: {
  readonly code: PairingCode;
  readonly startedAt: number;
  readonly online: boolean;
  readonly busy: boolean;
  readonly onNew: () => void;
}) {
  const { t } = useI18n();
  const left = useCountdown(startedAt);
  const [copy, setCopy] = useState<'idle' | 'done' | 'failed'>('idle');
  const expired = left <= 0;
  const shown = formatCode(code.code);

  const copyCode = async () => {
    try {
      await navigator.clipboard.writeText(shown);
      setCopy('done');
    } catch {
      setCopy('failed');
    }
  };

  if (expired) {
    return (
      <section class="owd-card owd-code" aria-labelledby="owd-code-title" data-testid="pairing-expired">
        <h2 class="h2" id="owd-code-title">{t('owd.codeExpiredTitle')}</h2>
        <p class="owd-hint">{t('owd.codeExpiredBody')}</p>
        <button type="button" class="btn pri" disabled={!online || busy} onClick={onNew}>
          {busy ? t('owd.working') : t('owd.codeNew')}
        </button>
      </section>
    );
  }

  return (
    <section class="owd-card owd-code" aria-labelledby="owd-code-title" data-testid="pairing-code">
      <h2 class="h2" id="owd-code-title">{t('owd.codeTitle')}</h2>
      <p class="owd-code-text num" data-testid="pairing-code-text" aria-label={t('owd.codeAria', { code: shown })}>{shown}</p>
      <p class="owd-hint" data-testid="pairing-code-hint">
        {t('owd.codeHint', { left: clock(left) })}
      </p>
      <div class="acts-row">
        <button type="button" class="btn" onClick={() => void copyCode()}>
          <Icon name="copy" />
          {t('owd.codeCopy')}
        </button>
        <button type="button" class="btn ghost" disabled={!online || busy} onClick={onNew}>
          {busy ? t('owd.working') : t('owd.codeNew')}
        </button>
      </div>
      <p class="owd-hint">{t('owd.codeNote')}</p>
      <div class="live" role="status">
        {copy === 'done' ? <span class="owd-hint">{t('owd.codeCopied')}</span> : null}
        {copy === 'failed' ? <span class="owd-hint" role="alert">{t('owd.codeCopyFailed')}</span> : null}
      </div>
    </section>
  );
}
