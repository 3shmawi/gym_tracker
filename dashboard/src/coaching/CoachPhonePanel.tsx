import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { coachingErrorText, coachingFailureText } from './coachingText';
import { PHONE_MAX, type CoachingRepository } from './coaching';
import { clientWaLink } from './waLink';

type Load = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'gone' } | { readonly state: 'ready'; readonly phone: string | null };

/**
 * "Phone for WhatsApp" on a client's page (migration 0054): the coach saves the client's phone and opens
 * WhatsApp from it. The phone is read through `coach_clients` (no table grant has it) and is never logged.
 */
export function CoachPhonePanel({ gym, membershipId, coaching, online }: { readonly gym: ManagedGym; readonly membershipId: string; readonly coaching: CoachingRepository; readonly online: boolean }) {
  const { t } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);
  const token = useRef(0);

  const read = useCallback(async () => {
    const mine = ++token.current;
    const result = await coaching.clients(gym.id);
    if (mine !== token.current) return;
    if (!result.ok) {
      setLoad({ state: 'failed', failure: result.failure });
      return;
    }
    const client = result.value.find((c) => c.membershipId === membershipId);
    if (!client) {
      setLoad({ state: 'gone' });
      return;
    }
    setLoad({ state: 'ready', phone: client.phone });
    setText(client.phone ?? '');
  }, [coaching, gym.id, membershipId]);

  useEffect(() => {
    void read();
    return () => {
      token.current++;
    };
  }, [read]);

  if (load.state === 'gone') return null;
  const saved = load.state === 'ready' ? load.phone : null;
  const clean = text.trim();
  const tooLong = clean.length > PHONE_MAX;
  const dirty = load.state === 'ready' && clean !== (saved ?? '');
  const wa = clientWaLink(saved);

  const save = (event: Event) => {
    event.preventDefault();
    if (!dirty || busy || !online || tooLong) return;
    setBusy(true);
    setNotice(null);
    void coaching.setPhone(membershipId, clean).then(async (result) => {
      if (!result.ok) setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
      else if (!result.value.ok) setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
      else {
        setNotice({ tone: 'ok', text: t(clean === '' ? 'coach.phone.removed' : 'coach.phone.saved') });
        await read();
      }
      setBusy(false);
    });
  };

  return (
    <section class="panel" aria-labelledby="s-wa-phone" data-testid="coach-phone">
      <h2 class="h2" id="s-wa-phone">{t('coach.phone.title')}</h2>
      <p class="sub">{t('coach.phone.body')}</p>
      {load.state === 'failed' ? (
        <div class="stack-sm">
          <p class="errt" role="alert"><Icon name="alert" />{t(load.failure.kind === 'offline' ? 'state.offline' : 'state.errorBody')}</p>
          <button type="button" class="btn self-start" onClick={() => void read()}>{t('state.retry')}</button>
        </div>
      ) : (
        <form class="stack-sm" onSubmit={save} noValidate>
          <div class="field">
            <label for="coach-phone-input">{t('coach.phone.label')}</label>
            <input
              id="coach-phone-input"
              class={`in${tooLong ? ' bad' : ''}`}
              type="tel"
              inputMode="tel"
              dir="ltr"
              autoComplete="off"
              maxLength={PHONE_MAX + 16}
              value={text}
              disabled={load.state === 'loading'}
              aria-invalid={tooLong}
              aria-describedby="coach-phone-hint"
              data-testid="coach-phone-input"
              onInput={(event) => { setText(event.currentTarget.value); setNotice(null); }}
            />
            <span id="coach-phone-hint" class={tooLong ? 'errt' : 'hint'}>{tooLong ? t('coach.err.badPhone') : t('coach.phone.hint')}</span>
          </div>
          <div class="acts-row">
            <button type="submit" class="btn pri" data-testid="coach-phone-save" disabled={!dirty || busy || !online || tooLong}>{t('coach.phone.save')}</button>
            {wa ? (
              <a class="btn" href={wa} target="_blank" rel="noopener noreferrer" data-testid="coach-phone-wa">{t('coach.phone.whatsapp')}</a>
            ) : null}
          </div>
          {saved !== null && wa === null ? <span class="cap">{t('coach.phone.noLink')}</span> : null}
        </form>
      )}
      <div class="live" role="status">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'coach-phone-ok' : 'coach-phone-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
    </section>
  );
}
