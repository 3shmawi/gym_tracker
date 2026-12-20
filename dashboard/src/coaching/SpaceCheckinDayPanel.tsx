import { useEffect, useState } from 'preact/hooks';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { WEEKDAY_ORDER } from './checkins';
import { weekdayName } from './checkinsText';
import type { CoachingRepository } from './coaching';
import { coachingErrorText, coachingFailureText } from './coachingText';

/**
 * "Weekly check-in day" (migration 0058, set_space_checkin_day): the default weekday check-ins open for the clients of
 * this space. The saved day is read with coach_checkin_days (migration 0059): the select shows it, with a "Now: Friday"
 * line. When that read fails the select starts on a prompt, as before, and the message after a save is the answer.
 */
export function SpaceCheckinDayPanel({ gym, coaching, online }: { readonly gym: ManagedGym; readonly coaching: CoachingRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  // The saved day: undefined while loading, null when the read failed.
  const [known, setKnown] = useState<number | null | undefined>(undefined);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);

  useEffect(() => {
    let live = true;
    setKnown(undefined);
    void coaching.checkinDays(gym.id).then((result) => {
      if (live) setKnown(result.ok ? result.value.spaceDay : null);
    });
    return () => {
      live = false;
    };
  }, [coaching, gym.id]);

  const change = (raw: string) => {
    if (raw === '' || busy) return;
    const weekday = Number(raw);
    setBusy(true);
    setNotice(null);
    void coaching.setSpaceDay(gym.id, weekday).then((result) => {
      setBusy(false);
      if (!result.ok) setNotice({ tone: 'err', text: coachingFailureText(t, result.failure) });
      else if (!result.value.ok) setNotice({ tone: 'err', text: coachingErrorText(t, result.value.error) });
      else {
        setKnown(weekday);
        setNotice({ tone: 'ok', text: t('coach.ci.space.saved', { day: weekdayName(lang, weekday) }) });
      }
    });
  };

  return (
    <section class="panel stack-sm" aria-labelledby="s-checkin-day" data-testid="space-checkin-day">
      <h2 class="h2" id="s-checkin-day">{t('coach.ci.space.title')}</h2>
      <p class="sub">{t('coach.ci.space.body')}</p>
      {typeof known === 'number' ? <p class="sub" data-testid="space-checkin-day-now">{t('coach.ci.space.current', { day: weekdayName(lang, known) })}</p> : null}
      <div class="field">
        <label for="space-checkin-day" class="sr-only">{t('coach.ci.space.title')}</label>
        <select id="space-checkin-day" class="in" value={typeof known === 'number' ? String(known) : ''} disabled={!online || busy || known === undefined} data-testid="space-checkin-day-select" onChange={(event) => { change(event.currentTarget.value); }}>
          {typeof known === 'number' ? null : <option value="">{t('coach.ci.space.choose')}</option>}
          {WEEKDAY_ORDER.map((d) => (
            <option key={d} value={String(d)}>{weekdayName(lang, d)}</option>
          ))}
        </select>
      </div>
      <div class="live" role="status">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'space-checkin-day-ok' : 'space-checkin-day-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
    </section>
  );
}
