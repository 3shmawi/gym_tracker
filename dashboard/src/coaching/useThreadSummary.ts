import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { MESSAGE_SIGNAL_DEBOUNCE_MS, useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { MessagesRepository, ThreadSummary } from './messages';

/**
 * The unread count, last message and mute of every active client (coach_threads_summary), or null while it is not
 * known: not asked (no repository), loading or failed, so a badge is simply left out. Reloads quietly on the space's
 * `messages` signal and every 30 s.
 */
export function useThreadSummary(repo: MessagesRepository | undefined, gymId: string): ReadonlyMap<string, ThreadSummary> | null {
  const [summary, setSummary] = useState<ReadonlyMap<string, ThreadSummary> | null>(null);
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
  useAutoRefresh(load, { gymId, kinds: ['messages'], signalDebounceMs: MESSAGE_SIGNAL_DEBOUNCE_MS });
  return summary;
}
