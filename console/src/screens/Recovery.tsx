import { useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { normalizeCode } from '../core/input.ts';
import { startSession } from '../core/session.ts';
import { errorText, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Banner, Button, ErrorText, Tile, Title, useAlive } from '../ui/parts.tsx';

export function Recovery({ onRedeemed, onBack, onOff }: { onRedeemed: (recovery: boolean) => void; onBack: () => void; onOff: () => void }) {
  const { t } = useI18n();
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ErrorKind | 'code_format' | null>(null);
  const alive = useAlive();

  async function redeem() {
    const normal = normalizeCode(code);
    if (normal === null) { setError('code_format'); return; }
    setBusy(true);
    setError(null);
    const answer = await call('redeem', { code: normal });
    if (!alive()) return;
    if (!answer.ok) {
      if (answer.error === 'stale') return;
      if (answer.error === 'not_found') { onOff(); return; }
      setError(answer.error);
      setBusy(false); return;
    }
    // The code is used up: it leaves the page with the field.
    setCode('');
    startSession(answer.data.token, Date.now(), true);
    onRedeemed(answer.data.recovery);
  }

  const message = error === null ? null : error === 'code_format' ? t.codeInvalid : errorText(t, error, 'code');
  return (
    <>
      <Tile tone="ok" icon="shield" big />
      <div>
        <Title>{t.recoveryTitle}</Title>
        <p class="sub">{t.recoveryBody}</p>
      </div>
      <Banner tone="warn" icon="clock" title={t.recoveryWarnTitle}>
        {t.recoveryWarnBody}
      </Banner>
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          void redeem();
        }}
      >
        <label class="field">
          <span>{t.codeLabel}</span>
          <input
            class="code"
            type="text"
            dir="ltr"
            autocomplete="off"
            spellcheck={false}
            autocapitalize="none"
            autocorrect="off"
            maxLength={60}
            value={code}
            aria-invalid={error === 'code_format'}
            aria-describedby="code-help"
            data-testid="code"
            onInput={(event) => { setCode(event.currentTarget.value); }}
          />
          <span class="cap" id="code-help">
            {t.codeHelp}
          </span>
        </label>
        <ErrorText text={message} />
        <Button kind="primary" full submit icon="face" busy={busy} testid="redeem">
          {t.recoveryButton}
        </Button>
      </form>
      <Button kind="quiet" full disabled={busy} onClick={onBack}>
        {t.backToSignIn}
      </Button>
    </>
  );
}
