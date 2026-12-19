import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { navigate } from '../app/router';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { DeskOwnerRepository } from './api';
import { MoneyView, type MoneyData } from './MoneyView';
import { ReportCache } from './reportCache';
import { presetOf, presetRange, previousRange, rangeProblem, resolveRange, todayIn, type DateRange, type Preset, type RangeProblem } from './ranges';
import { reportErrorKey } from './TodayPage';
import { useAutoRefresh } from './useAutoRefresh';

// The owner's Money page (docs/designs/money_reports.md §6.2, §6.3): the money of a
// day, week, month or custom range (at most 366 days) with the previous period beside
// it. Owner, or a captain with desk_reports (report_range checks it too); the CSV is
// the owner's only, and a captain gets no expense categories and no cash-session notes.

type Mode = 'switch' | 'refresh' | 'background';

export function MoneyPage({
  gym,
  desk,
  online,
  from,
  to,
}: {
  readonly gym: ManagedGym;
  readonly desk: DeskOwnerRepository;
  readonly online: boolean;
  /** The range of the address, when it has one. */
  readonly from?: string | undefined;
  readonly to?: string | undefined;
}) {
  const { t } = useI18n();
  const owner = gym.role === 'owner';
  const [zone, setZone] = useState<string | null>(null);
  const today = todayIn(zone);
  const [range, setRange] = useState<DateRange>(() => resolveRange(from, to, todayIn(null)));
  const [customOpen, setCustomOpen] = useState(false);
  const [customFrom, setCustomFrom] = useState(range.from);
  const [customTo, setCustomTo] = useState(range.to);
  const [customError, setCustomError] = useState<RangeProblem | null>(null);
  const [data, setData] = useState<MoneyData>({ state: 'loading' });
  const [refreshing, setRefreshing] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);
  const cache = useRef(new ReportCache());
  const hasData = useRef(false);
  const tRef = useRef(t);
  tRef.current = t;
  const previous = previousRange(range, today);
  const [picked, setPicked] = useState<Preset | null>(null);
  const preset = customOpen ? 'custom' : presetOf(range, today, picked);

  // The gym's zone arrives with the first reply. Near midnight its date can differ from
  // the browser's, so a preset worked out on the browser's date is moved to the gym's
  // (the same preset, its own dates). A custom range is kept as it is.
  const shownZone = useRef<string | null>(null);
  useEffect(() => {
    if (zone === shownZone.current) return;
    const before = todayIn(shownZone.current);
    shownZone.current = zone;
    setRange((cur) => {
      const p = presetOf(cur, before);
      const next = p === 'custom' ? null : presetRange(p, todayIn(zone));
      return next === null || (next.from === cur.from && next.to === cur.to) ? cur : next;
    });
  }, [zone]);

  // The address changed (Back, a link): follow it.
  useEffect(() => {
    const next = resolveRange(from, to, todayIn(zone));
    setRange((cur) => (cur.from === next.from && cur.to === next.to ? cur : next));
  }, [from, to]);

  const load = useCallback(
    async (mode: Mode) => {
      const key = ReportCache.key(gym.id, range, previous);
      if (mode === 'refresh' || mode === 'background') cache.current.clear();
      else {
        const hit = cache.current.get(key);
        if (hit) {
          hasData.current = true;
          setNotice(null);
          setRefreshing(false);
          setData({ state: 'ready', report: hit });
          token.current++;
          return;
        }
      }
      const mine = ++token.current;
      if (mode !== 'background') {
        setNotice(null);
        if (hasData.current) setRefreshing(true);
        else setData({ state: 'loading' });
      }
      const result = await desk.reportRange(gym.id, range.from, range.to, previous);
      if (mine !== token.current) return;
      setRefreshing(false);
      setNow(new Date());
      if (result.ok) {
        hasData.current = true;
        cache.current.set(key, result.value);
        setZone(result.value.timeZone);
        setData({ state: 'ready', report: result.value });
        return;
      }
      if (mode === 'background' && hasData.current && result.failure.kind !== 'forbidden') return; // keep the numbers, say nothing
      if (result.failure.kind === 'forbidden') cache.current.clear();
      if (mode === 'refresh' && hasData.current) setNotice(tRef.current(reportErrorKey(result.failure)));
      else {
        hasData.current = false;
        setData({ state: 'failed', failure: result.failure });
      }
    },
    [desk, gym.id, range.from, range.to, previous?.from, previous?.to],
  );

  useEffect(() => {
    void load('switch');
    return () => {
      token.current++;
    };
  }, [load]);

  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 30_000);
    return () => {
      clearInterval(timer);
    };
  }, []);

  useAutoRefresh(() => (hasData.current ? load('background') : undefined), { gymId: gym.id, kinds: ['desk'] });

  const choose = (next: DateRange) => {
    setCustomOpen(false);
    setMenuOpen(false);
    setRange(next);
    navigate({ name: 'money', gymId: gym.id, from: next.from, to: next.to });
  };
  const pick = (p: Preset) => {
    if (p === 'custom') {
      setCustomFrom(range.from);
      setCustomTo(range.to);
      setCustomError(null);
      setCustomOpen(true);
      return;
    }
    setPicked(p);
    const next = presetRange(p, today);
    if (next) choose(next);
  };
  const apply = (event: Event) => {
    event.preventDefault();
    const problem = rangeProblem(customFrom, customTo, today);
    setCustomError(problem);
    if (!problem) choose({ from: customFrom, to: customTo });
  };

  return (
    <MoneyView
      gymId={gym.id}
      gymName={gym.name}
      data={data}
      range={range}
      preset={preset}
      today={today}
      customOpen={customOpen}
      customFrom={customFrom}
      customTo={customTo}
      customError={customError}
      owner={owner}
      showExport
      online={online}
      refreshing={refreshing}
      notice={notice}
      now={now}
      menuOpen={menuOpen}
      onMenuOpen={setMenuOpen}
      onRetry={() => void load('switch')}
      onRefresh={() => void load('refresh')}
      onPick={pick}
      onCustomFrom={setCustomFrom}
      onCustomTo={setCustomTo}
      onApplyCustom={apply}
    />
  );
}
