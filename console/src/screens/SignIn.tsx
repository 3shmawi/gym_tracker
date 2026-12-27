import { useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { usePasskey } from '../core/passkeys.ts';
import { startSession } from '../core/session.ts';
import { errorText, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Brand } from '../ui/frame.tsx';
import { Button, ErrorText, Title, useAlive } from '../ui/parts.tsx';

export function SignIn({ notice, onSignedIn, onRecovery, onOff }: { notice: boolean; onSignedIn: () => void; onRecovery: () => void; onOff: () => void }) {
  const { t } = useI18n();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ErrorKind | null>(null);
  const alive = useAlive();

  function fail(kind: ErrorKind | 'stale') {
    if (kind === 'stale') return;
    if (kind === 'not_found') onOff();
    else {
      setError(kind);
      setBusy(false);
    }
  }

  async function signIn() {
    setBusy(true);
    setError(null);
    const options = await call('sign_in_options', {});
    if (!alive()) return;
    if (!options.ok) { fail(options.error); return; }
    const passkey = await usePasskey(options.data.options);
    if (!alive()) return;
    if (!passkey.ok) { fail(passkey.error); return; }
    const session = await call('sign_in', { response: passkey.response });
    if (!alive()) return;
    if (!session.ok) { fail(session.error); return; }
    startSession(session.data.token);
    onSignedIn();
  }

  return (
    <>
      <Brand big />
      <div>
        <Title>{t.signInTitle}</Title>
        <p class="sub">{t.signInBody}</p>
      </div>
      {notice && (
        <p class="notice" role="status">
          {t.signedOut}
        </p>
      )}
      <ErrorText text={error && errorText(t, error, 'sign_in')} />
      <Button kind="primary" full icon="face" busy={busy} onClick={() => void signIn()} testid="sign-in">
        {t.signInButton}
      </Button>
      <p class="cap">{t.signInCaption}</p>
      <Button kind="quiet" full disabled={busy} onClick={onRecovery} testid="to-recovery">
        {t.toRecovery}
      </Button>
    </>
  );
}
