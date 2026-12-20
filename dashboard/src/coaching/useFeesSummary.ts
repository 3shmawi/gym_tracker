import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { FeesRepository, FeesSummary } from './fees';

/**
 * Every active client's fee state (coach_fees_summary), or null while it is not known: not asked (no repository),
 * loading or failed, so a chip is simply left out. Reloads quietly every 30 s (the server's `fees` signal goes to the
 * client, not to the coach's web).
 */
export function useFeesSummary(repo: FeesRepository | undefined, gymId: string): FeesSummary | null {
  const [summary, setSummary] = useState<FeesSummary | null>(null);
  const token = useRef(0);
  const load = useCallback(async () => {
    if (!repo) return;
    const mine = ++token.current;
    const result = await repo.summary(gymId);
    if (mine === token.current && result.ok) setSummary(result.value);
  }, [repo, gymId]);
  useEffect(() => {
    setSummary(null);
    void load();
    return () => {
      token.current++;
    };
  }, [load]);
  useAutoRefresh(load, { gymId, kinds: ['fees'] });
  return summary;
}
