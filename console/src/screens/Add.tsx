// A new gym or coach, confirmed with the passkey, then the invite to send
// (docs/features/owner_console.md).
import { useLayoutEffect, useRef, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { parseEmail, parsePlaceName } from '../core/input.ts';
import { daysText, inviteLines, TRIAL_DAYS, type TrialDays } from '../core/invite.ts';
import { usePasskey } from '../core/passkeys.ts';
import type { GymRow } from '../core/shapes.ts';
import { errorText, fill, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Icon } from '../ui/icons.tsx';
import { Banner, Button, ErrorText, useAlive } from '../ui/parts.tsx';
import { Shell, type ShellProps } from '../ui/shell.tsx';
import { InviteMessage } from './InviteMessage.tsx';
import { useLeave } from './Leave.tsx';

interface Added {
  readonly gym: GymRow;
  readonly email: string;
  readonly expiresAt: string;
  readonly days: TrialDays;
}

export function Add({ terms: known, onBack, onOpen, onGone, ...shell }: ShellProps & {
  /** The published terms, as the list read them. */
  terms: string | null;
  onBack: () => void;
  onOpen: (gym: GymRow) => void;
  onGone: (error: 'no_session' | 'not_found') => void;
}) {
  const { t, day } = useI18n();
  const [terms, setTerms] = useState(known);
  const [kind, setKind] = useState<'gym' | 'coach'>('gym');
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [days, setDays] = useState<TrialDays>(14);
  const [invalid, setInvalid] = useState({ name: false, email: false });
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [added, setAdded] = useState<Added | null>(null);
  /** A second tap arrives before the button is drawn disabled. */
  const sending = useRef(false);
  const alive = useAlive();
  const { leave, dialog } = useLeave(added === null && (name !== '' || email !== ''), t.leaveAddBody);

  useLayoutEffect(() => {
    window.scrollTo(0, 0);
  }, [added]);

  /** Asks the server again: keeps the session, and learns of new terms. */
  async function refresh() {
    setLoading(true);
    const answer = await call('gyms', {});
    if (!alive()) return;
    setLoading(false);
    if (answer.ok) setTerms(answer.data.terms);
    else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else if (answer.error !== 'stale') setError(answer.error);
  }

  function fail(kindOfError: ErrorKind | 'stale') {
    sending.current = false;
    if (kindOfError === 'stale') return;
    if (kindOfError === 'no_session' || kindOfError === 'not_found') { onGone(kindOfError); return; }
    if (kindOfError === 'terms_not_ready') setTerms(null);
    setError(kindOfError);
    setBusy(false);
  }

  async function submit() {
    if (sending.current || terms === null) return;
    const place = { name: parsePlaceName(name), email: parseEmail(email) };
    setInvalid({ name: place.name === null, email: place.email === null });
    if (place.name === null || place.email === null) return;
    sending.current = true;
    setBusy(true);
    setError(null);
    const params = { kind, name: place.name, email: place.email, trial_days: days };
    const options = await call('confirm_options', { action: 'add_place', params });
    if (!alive()) return;
    if (!options.ok) { fail(options.error); return; }
    const passkey = await usePasskey(options.data.options);
    if (!alive()) return;
    if (!passkey.ok) { fail(passkey.error); return; }
    const answer = await call('add_place', { ...params, confirm: passkey.response });
    if (!alive()) return;
    if (!answer.ok) { fail(answer.error); return; }
    setAdded({
      email: place.email,
      expiresAt: answer.data.expiresAt,
      days,
      // Enough to open its page, which asks the server for the rest.
      gym: {
        id: answer.data.gymId,
        name: place.name,
        kind,
        demo: false,
        owner: place.name,
        ownerPending: true,
        license: 'trial',
        trialUntil: null,
        cloudUntil: null,
        members: 0,
        createdAt: new Date().toISOString(),
        lastActivity: null,
      },
    });
  }

  const shown = name.trim();
  const preview = inviteLines(t, { name: shown, email: parseEmail(email) ?? '…', until: null, days });
  return (
    <Shell
      // A new frame for the second screen, so that its title takes the focus.
      key={added ? 'added' : 'form'}
      {...shell}
      tab="gyms"
      busy={busy || loading}
      onStay={() => void refresh()}
      onTab={(tab) => { leave(() => { if (tab === 'gyms') onBack(); else shell.onTab(tab); }); }}
      onSignOut={() => { leave(shell.onSignOut); }}
      back={
        <div>
          <button type="button" class="btn btn-quiet back" data-testid="back" onClick={() => { leave(onBack); }}>
            <Icon name="back" />
            <span class="btn-text">{t.allGyms}</span>
          </button>
        </div>
      }
      title={added ? fill(t.addedTitle, { name: `\u2068${added.gym.name}\u2069` }) : t.placeTitle}
      sub={added ? t.addedSub : t.placeSub}
    >
      {added ? (
        <section class="card" data-testid="added">
          <InviteMessage invitation={{ name: added.gym.name, email: added.email, until: day(added.expiresAt), days: added.days }} />
          <div class="actions actions-start">
            <Button onClick={() => { onOpen(added.gym); }} testid="open-added">
              {t.openPage}
            </Button>
          </div>
        </section>
      ) : (
        <>
          {terms === null && (
            <Banner tone="warn" icon="alert" title={t.termsTitle} testid="no-terms">
              {t.termsBody}
            </Banner>
          )}
          <form
            class="grid"
            noValidate
            onSubmit={(event) => {
              event.preventDefault();
              void submit();
            }}
          >
            <section class="card" data-testid="add-form">
              <div class="chips" role="group" aria-label={t.placeType}>
                {(['gym', 'coach'] as const).map((value) => (
                  <button key={value} type="button" class="chip" aria-pressed={kind === value} disabled={busy} data-testid={`kind-${value}`} onClick={() => { setKind(value); }}>
                    {value === 'gym' ? t.kindGym : t.kindCoach}
                  </button>
                ))}
              </div>
              <label class="field">
                {t.placeName}
                <input
                  type="text"
                  value={name}
                  dir="auto"
                  autocomplete="off"
                  readOnly={busy}
                  aria-invalid={invalid.name}
                  data-testid="place-name"
                  onInput={(event) => { setName(event.currentTarget.value); setInvalid((now) => ({ ...now, name: false })); }}
                />
              </label>
              <ErrorText text={invalid.name ? t.placeNameInvalid : null} />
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
                  aria-invalid={invalid.email}
                  data-testid="place-email"
                  onInput={(event) => { setEmail(event.currentTarget.value); setInvalid((now) => ({ ...now, email: false })); }}
                />
              </label>
              <ErrorText text={invalid.email ? t.placeEmailInvalid : null} />
              <p class="cap" id="trial-label">
                {t.placeTrial}
              </p>
              <div class="chips" role="group" aria-labelledby="trial-label">
                {TRIAL_DAYS.map((value) => (
                  <button key={value} type="button" class="chip" aria-pressed={days === value} disabled={busy} data-testid={`days-${value}`} onClick={() => { setDays(value); }}>
                    {daysText(t, value)}
                  </button>
                ))}
              </div>
              {kind === 'gym' && (
                <p class="cap" data-testid="desk-hint">
                  {t.placeDeskHint}
                </p>
              )}
            </section>
            <section class="card" data-testid="preview">
              <h2>{t.placePreview}</h2>
              <div class="quote">
                <p class="strong">{shown === '' ? fill(t.msgTitle, { name: '…' }) : preview.title}</p>
                {preview.lines.map((line) => (
                  <p key={line}>{line}</p>
                ))}
              </div>
              <p class="cap">{t.placeAccepts}</p>
              <div class="quote confirm">
                <div>
                  <p class="strong">{shown === '' ? t.placeAddUnnamed : fill(t.placeAdd, { name: `\u2068${shown}\u2069` })}</p>
                  <p class="cap">{t.placeAfter}</p>
                </div>
                <ErrorText text={error && errorText(t, error, 'action')} />
                <Button kind="primary" icon="face" full submit busy={busy} disabled={terms === null || !shell.online || error === 'blocked'} testid="add-confirm">
                  {t.confirmFace}
                </Button>
              </div>
            </section>
          </form>
        </>
      )}
      {dialog}
    </Shell>
  );
}
