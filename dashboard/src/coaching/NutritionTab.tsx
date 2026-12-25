import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { useOnline } from '../core/online';
import type { Result } from '../core/result';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { Load } from './ClientsView';
import { coachingFailureText } from './coachingText';
import { weekStartOf, type NutritionRepository } from './nutrition';
import { NutritionView, type NutritionData } from './NutritionView';

/** This browser's date. */
const localDay = (): string => {
  const d = new Date();
  return `${String(d.getFullYear())}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};

/**
 * The client's Nutrition tab: loads the plan, the share and this week's days, and reloads quietly every 30 s, on a
 * `nutrition` signal and after a save. A late answer of an older load is ignored. Nothing is logged.
 */
export function NutritionTab({ gym, membershipId, clientName, nutrition }: { readonly gym: ManagedGym; readonly membershipId: string; readonly clientName: string; readonly nutrition: NutritionRepository }) {
  const { t } = useI18n();
  const online = useOnline();
  const [data, setData] = useState<Load<NutritionData>>({ state: 'loading' });
  const token = useRef(0);
  const ready = useRef(false);
  ready.current = data.state === 'ready';

  const load = useCallback(
    async (quiet: boolean): Promise<Result<NutritionData> | null> => {
      const mine = ++token.current;
      if (!quiet) setData({ state: 'loading' });
      const today = localDay();
      const result = await nutrition.load(membershipId, weekStartOf(today));
      if (mine !== token.current) return null;
      if (!result.ok) {
        if (!quiet) setData({ state: 'failed', failure: result.failure });
        return result;
      }
      const value = { ...result.value, today };
      setData({ state: 'ready', value });
      return { ok: true, value };
    },
    [nutrition, membershipId],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  useAutoRefresh(
    async () => {
      if (ready.current) await load(true);
    },
    { gymId: gym.id, kinds: ['nutrition'] },
  );

  return (
    <NutritionView
      online={online}
      clientName={clientName}
      data={data}
      onRetry={() => void load(false)}
      onSave={async (baseVersion, body) => {
        const result = await nutrition.save(membershipId, baseVersion, body);
        if (!result.ok) return { ok: false, changed: false, message: coachingFailureText(t, result.failure) };
        if (!result.value.ok) return { ok: false, changed: true, message: '' };
        // Also drops the answer of a load that started before the save.
        void load(true);
        return { ok: true, version: result.value.version };
      }}
      onLoadLatest={async () => {
        let result = await load(true);
        // A background reload can overtake this one: ask again.
        result ??= await load(true);
        if (result?.ok) return result.value;
        return coachingFailureText(t, result?.failure ?? { kind: 'server' });
      }}
    />
  );
}
