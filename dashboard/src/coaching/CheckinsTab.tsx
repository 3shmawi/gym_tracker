import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { useOnline } from '../core/online';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { PlansRepository } from '../plans/plans';
import type { ProgressRepository, Workout } from '../progress/progress';
import { gymWeek, weekOfStart } from '../progress/weeks';
import type { Load } from './ClientsView';
import { CheckinsView, failureOrRefusal, type DaySetting, type WorkLoad } from './CheckinsView';
import { weekdayOf, type Checkin } from './checkins';
import type { CoachingRepository } from './coaching';

/** What the tab needs to compare a week with the plan (absent: the line is left out, as in tests without it). */
export interface WorkDeps {
  readonly progress: ProgressRepository;
  readonly plans: PlansRepository;
}

/**
 * The client's Check-ins tab: loads the check-ins, the plan and workouts for "Logged 3 of 4 planned" and the
 * client's check-in day and its saved setting, marks the check-in the coach came for (else the newest unseen) as seen, reloads on the
 * space's `checkins` signal and every 30 s, and saves replies and the day.
 */
export function CheckinsTab({ gym, membershipId, clientName, coaching, work, week }: { readonly gym: ManagedGym; readonly membershipId: string; readonly clientName: string; readonly coaching: CoachingRepository; readonly work?: WorkDeps | undefined; readonly week?: string | undefined }) {
  const { t } = useI18n();
  const online = useOnline();
  const [checkins, setCheckins] = useState<Load<readonly Checkin[]>>({ state: 'loading' });
  const [dayNow, setDayNow] = useState<number | null>(null);
  const [daySetting, setDaySetting] = useState<DaySetting | null>(null);
  const [data, setData] = useState<{ readonly planned: number | null; readonly workouts: readonly Workout[] } | 'loading' | 'failed' | 'none'>(work ? 'loading' : 'none');
  const token = useRef(0);
  const marked = useRef(new Set<string>());

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setCheckins({ state: 'loading' });
      const [result, states, days] = await Promise.all([coaching.clientCheckins(membershipId), coaching.weekStates(gym.id), coaching.checkinDays(gym.id)]);
      if (mine !== token.current) return;
      if (result.ok) {
        setCheckins({ state: 'ready', value: result.value });
        // Opening the tab marks what the coach came for: the week from This week, else the newest not seen yet.
        const target = result.value.find((c) => c.weekStart === week && c.seenAt === null) ?? result.value.find((c) => c.seenAt === null);
        if (target && !marked.current.has(target.id)) {
          marked.current.add(target.id);
          coaching.markSeen(target.id);
        }
      } else if (!quiet) setCheckins({ state: 'failed', failure: result.failure });
      if (states.ok) {
        const mineState = states.value.find((s) => s.membershipId === membershipId);
        setDayNow(mineState ? weekdayOf(mineState.due) : null);
      }
      // Unknown (null) when the read failed or this client is not in the list: the select starts on its prompt.
      setDaySetting(days.ok && days.value.clients.has(membershipId) ? { own: days.value.clients.get(membershipId) ?? null, space: days.value.spaceDay } : null);
    },
    [coaching, gym.id, membershipId, week],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  useEffect(() => {
    if (!work) return undefined;
    const { progress: progressRepo, plans: plansRepo } = work;
    let live = true;
    setData('loading');
    void Promise.all([progressRepo.load(membershipId), plansRepo.get(membershipId)]).then(([progress, plan]) => {
      if (!live) return;
      if (!progress.ok || !plan.ok) setData('failed');
      else setData({ planned: plan.value.plan && plan.value.plan.days.length > 0 ? plan.value.plan.days.length : null, workouts: progress.value.recent });
    });
    return () => {
      live = false;
    };
  }, [work?.progress, work?.plans, membershipId]);

  useAutoRefresh(() => load(true), { gymId: gym.id, kinds: ['checkins'] });

  const workLoad: WorkLoad = useMemo(() => {
    if (data === 'none') return { state: 'none' };
    if (data === 'loading') return { state: 'loading' };
    if (data === 'failed') return { state: 'failed' };
    return {
      state: 'ready',
      workouts: (weekStart: string) => {
        const number = weekOfStart(weekStart);
        return { done: number === null ? 0 : data.workouts.filter((w) => gymWeek(w.finishedAt) === number).length, planned: data.planned };
      },
    };
  }, [data]);

  const onReply = async (checkin: Checkin, text: string): Promise<string | null> => {
    const result = await coaching.reply(checkin.id, text);
    const message = failureOrRefusal(t, result);
    if (message === null) {
      setCheckins((now) => (now.state === 'ready' ? { state: 'ready', value: now.value.map((c) => (c.id === checkin.id ? { ...c, reply: text, repliedAt: new Date(), seenAt: c.seenAt ?? new Date() } : c)) } : now));
      void load(true);
    }
    return message;
  };

  const onDay = async (weekday: number | null): Promise<string | null> => {
    const result = await coaching.setClientDay(membershipId, weekday);
    const message = failureOrRefusal(t, result);
    if (message === null) {
      // The saved day is known now; a weekday is also the day check-ins open, "the space's day" comes back with the reload.
      setDaySetting((now) => (now ? { ...now, own: weekday } : now));
      if (weekday !== null) setDayNow(weekday);
      else void load(true);
    }
    return message;
  };

  return (
    <CheckinsView
      coaching={coaching}
      online={online}
      clientName={clientName}
      checkins={checkins}
      work={workLoad}
      dayNow={dayNow}
      daySetting={daySetting}
      focusWeek={week}
      onRetry={() => void load(false)}
      onReply={onReply}
      onDay={onDay}
    />
  );
}
