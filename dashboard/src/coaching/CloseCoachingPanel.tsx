import { useState } from 'preact/hooks';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import type { CoachingRepository } from './coaching';
import { coachingErrorText, coachingFailureText } from './coachingText';

/** "Close my coaching" (migration 0054, close_coaching): ends every client, the link and the waiting requests. Owner only; asks first. */
export function CloseCoachingPanel({ gym, coaching, online, onClosed }: { readonly gym: ManagedGym; readonly coaching: CoachingRepository; readonly online: boolean; readonly onClosed: () => void }) {
  const { t } = useI18n();
  const [asking, setAsking] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);

  const close = () => {
    if (busy) return;
    setAsking(false);
    setBusy(true);
    setNotice(null);
    void coaching.close(gym.id).then((result) => {
      setBusy(false);
      if (!result.ok) setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
      else if (!result.value.ok) setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
      else {
        setNotice({ tone: 'ok', text: t('coach.close.done', { count: result.value.value }) });
        onClosed();
      }
    });
  };

  return (
    <section class="panel danger-zone" aria-labelledby="s-close-coaching" data-testid="coach-close">
      <h2 class="h2" id="s-close-coaching">{t('coach.close.title')}</h2>
      <p class="sub">{t('coach.close.body')}</p>
      <button type="button" class="btn danger self-start" data-testid="coach-close-open" disabled={!online || busy} onClick={() => { setAsking(true); }}>
        {busy ? t('coach.close.closing') : t('coach.close.button')}
      </button>
      <div class="live" role="status">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'coach-close-ok' : 'coach-close-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
      {asking ? (
        <Dialog titleId="coach-close-title" onClose={() => { setAsking(false); }}>
          <h2 class="h2" id="coach-close-title">{t('coach.close.title')}</h2>
          <p class="sub">{t('coach.close.body')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setAsking(false); }}>{t('member.cancel')}</button>
            <button type="button" class="btn danger" data-testid="coach-close-confirm" onClick={close}>{t('coach.close.button')}</button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
