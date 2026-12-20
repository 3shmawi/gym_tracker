import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { Load } from '../coaching/ClientsView';
import { CoachWeekView } from '../coaching/CoachWeekView';
import type { WeekCheckin } from '../coaching/checkins';
import type { CoachClient, CoachingRepository } from '../coaching/coaching';
import type { ManagedGym } from '../gyms/gyms';
import { PushPanel } from '../desk-owner/PushPanel';
import type { PushService } from '../desk-owner/push';
import { useI18n } from '../i18n';

/**
 * "This week": who trained since Saturday 00:00 (Cairo) and who didn't (docs/designs/online_coaching.md §6.1).
 * "Alerts on this phone" sits under the heading when the browser can do it (the daily check-ins alert, migration 0059).
 * Reloads on the space's `workouts`, `members` and `checkins` signals, every 30 s, and when the tab comes back.
 */
export function CoachWeekPage({ gym, coaching, push, online }: { readonly gym: ManagedGym; readonly coaching: CoachingRepository; readonly push: PushService | null; readonly online: boolean }) {
  const { t } = useI18n();
  const [clients, setClients] = useState<Load<readonly CoachClient[]>>({ state: 'loading' });
  const [checkins, setCheckins] = useState<Load<readonly WeekCheckin[]>>({ state: 'loading' });
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setClients({ state: 'loading' });
      if (!quiet) setCheckins({ state: 'loading' });
      const [result, states] = await Promise.all([coaching.clients(gym.id), coaching.weekStates(gym.id)]);
      if (mine !== token.current) return;
      if (result.ok) {
        setClients({ state: 'ready', value: result.value });
        setNow(new Date());
      } else if (!quiet) setClients({ state: 'failed', failure: result.failure });
      // The check-ins fail on their own: the clients and who didn't train still show.
      if (states.ok) setCheckins({ state: 'ready', value: states.value });
      else if (!quiet) setCheckins({ state: 'failed', failure: states.failure });
    },
    [coaching, gym.id],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  useAutoRefresh(() => load(true), { gymId: gym.id, kinds: ['workouts', 'members', 'checkins'] });

  return (
    <section class="stack" data-gym={gym.id} data-testid="coach-week-page">
      <div class="stack-sm">
        <h1 class="h1">{t('coach.week.title')}</h1>
        <p class="cap">{t('coach.week.sub')}</p>
      </div>
      {push ? <PushPanel service={push} gymId={gym.id} online={online} weeklySwitch={false} lead={t('owp.coachLead')} /> : null}
      <CoachWeekView gymId={gym.id} now={now} clients={clients} checkins={checkins} onRetry={() => void load(false)} />
    </section>
  );
}
