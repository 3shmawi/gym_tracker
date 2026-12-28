// Renews a pending invite, or moves it to a corrected address, with the passkey.
import { useRef, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { parseEmail } from '../core/input.ts';
import { TRIAL_DAYS, type TrialDays } from '../core/invite.ts';
import { usePasskey } from '../core/passkeys.ts';
import { DAY_MS } from '../core/search.ts';
import type { GymData } from '../core/shapes.ts';
import { errorText, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Button, Dialog, ErrorText, useAlive } from '../ui/parts.tsx';
import { InviteMessage } from './InviteMessage.tsx';

/** The trial the place was added with; null for one made another way. */
function trialDays(gym: GymData): TrialDays | null {
  if (gym.license !== 'trial' || gym.trialUntil === null) return null;
  const days = Math.round((Date.parse(gym.trialUntil) - Date.parse(gym.createdAt)) / DAY_MS);
  return TRIAL_DAYS.find((value) => value === days) ?? null;
}

export function Resend({ gym, onSent, onClose, onGone }: {
  gym: GymData;
  /** The page no longer matches the server. */
  onSent: () => void;
  onClose: () => void;
  onGone: (error: 'no_session' | 'not_found') => void;
}) {
  const { t, day } = useI18n();
  const [email, setEmail] = useState(gym.ownerEmail ?? '');
  const [invalid, setInvalid] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [sent, setSent] = useState<{ email: string; expiresAt: string } | null>(null);
  const sending = useRef(false);
  const alive = useAlive();

  function fail(kind: ErrorKind | 'stale') {
    sending.current = false;
    if (kind === 'stale') return;
    if (kind === 'no_session' || kind === 'not_found') { onGone(kind); return; }
    if (kind === 'no_invite' || kind === 'gym_not_found') onSent();
    setError(kind);
    setBusy(false);
  }

  async function confirm() {
    if (sending.current) return;
    const address = parseEmail(email);
    setInvalid(address === null);
    if (address === null) return;
    sending.current = true;
    setBusy(true);
    setError(null);
    // Null keeps the address the server has.
    const params = { gym_id: gym.id, email: address === gym.ownerEmail?.toLowerCase() ? null : address };
    const options = await call('confirm_options', { action: 'resend_invite', params });
    if (!alive()) return;
    if (!options.ok) { fail(options.error); return; }
    const passkey = await usePasskey(options.data.options);
    if (!alive()) return;
    if (!passkey.ok) { fail(passkey.error); return; }
    const answer = await call('resend_invite', { ...params, confirm: passkey.response });
    if (!alive()) return;
    if (!answer.ok) { fail(answer.error); return; }
    setSent({ email: address, expiresAt: answer.data.expiresAt });
    onSent();
  }

  return (
    <Dialog title={t.resendTitle} onClose={onClose}>
      {sent ? (
        <>
          <p>{t.resendDone}</p>
          <InviteMessage invitation={{ name: gym.name, email: sent.email, until: day(sent.expiresAt), days: trialDays(gym) }} />
          <div class="actions">
            <Button onClick={onClose} testid="dialog-cancel">
              {t.close}
            </Button>
          </div>
        </>
      ) : (
        <>
          <p>{t.resendBody}</p>
          <label class="field">
            {t.placeEmail}
            <input
              type="email"
              value={email}
              dir="ltr"
              autocomplete="off"
              autocapitalize="off"
              spellcheck={false}
              readOnly={busy}
              aria-invalid={invalid}
              data-testid="resend-email"
              onInput={(event) => { setEmail(event.currentTarget.value); setInvalid(false); }}
            />
          </label>
          <ErrorText text={invalid ? t.placeEmailInvalid : error && errorText(t, error, 'action')} />
          <div class="actions">
            <Button kind="primary" icon="face" busy={busy} onClick={() => void confirm()} testid="dialog-confirm">
              {t.confirmFace}
            </Button>
            <Button onClick={onClose} testid="dialog-cancel">
              {t.cancel}
            </Button>
          </div>
        </>
      )}
    </Dialog>
  );
}
