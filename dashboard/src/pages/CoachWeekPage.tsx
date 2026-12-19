import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { Load } from '../coaching/ClientsView';
import { CoachWeekView } from '../coaching/CoachWeekView';
import type { CoachClient, CoachingRepository } from '../coaching/coaching';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';

/**
 * "This week": who trained since Saturday 00:00 (Cairo) and who didn't (docs/designs/online_coaching.md §6.1).
 * Reloads on the space's `workouts` and `members` signals, every 30 s, and when the tab comes back.
 */
export function CoachWeekPage({ gym, coaching }: { readonly gym: ManagedGym; readonly coaching: CoachingRepository }) {
  const { t } = useI18n();
  const [clients, setClients] = useState<Load<readonly CoachClient[]>>({ state: 'loading' });
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setClients({ state: 'loading' });
      const result = await coaching.clients(gym.id);
      if (mine !== token.current) return;
      if (result.ok) {
        setClients({ state: 'ready', value: result.value });
        setNow(new Date());
      } else if (!quiet) setClients({ state: 'failed', failure: result.failure });
    },
    [coaching, gym.id],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  useAutoRefresh(() => load(true), { gymId: gym.id, kinds: ['workouts', 'members'] });

  return (
    <section class="stack" data-gym={gym.id} data-testid="coach-week-page">
      <div class="stack-sm">
        <h1 class="h1">{t('coach.week.title')}</h1>
        <p class="cap">{t('coach.week.sub')}</p>
      </div>
      <CoachWeekView gymId={gym.id} now={now} clients={clients} onRetry={() => void load(false)} />
    </section>
  );
}
