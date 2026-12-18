import { useState } from 'preact/hooks';
import { MoneyView, type MoneyData } from '../desk-owner/MoneyView';
import { presetOf, presetRange, previousRange, rangeProblem, resolveRange, todayIn, type DateRange, type Preset, type RangeProblem } from '../desk-owner/ranges';
import { reportRange } from '../desksync/reports';
import { loadSettings } from '../desksync/settings';
import { useLoad, useNow } from './hooks';
import type { PageEnv } from './pageEnv';
import { LoadingBlock, PageError } from './StateViews';

// The desk's Reports page (N3b, docs/designs/money_reports.md 6.4): the web owner's money
// report, read from the local database, so it works offline. The page is behind the
// `reports` permission or the owner's PIN (ShellPage). Only the desk's owner row sees
// expense categories and cash-session notes; the owner's PIN opens the page for someone
// else but does not make them the owner. There is no CSV here, and no name, amount or
// note is ever logged.
export function ReportsPage({ env }: { readonly env: PageEnv }) {
  const zone = useLoad(async () => (await loadSettings(env.ctx.store)).time_zone, [env.ctx.store]);
  if (zone.state.kind === 'loading') return <LoadingBlock />;
  if (zone.state.kind === 'error') return <PageError onRetry={zone.retry} />;
  return <ReportsBody env={env} zone={zone.state.data} />;
}

function ReportsBody({ env, zone }: { readonly env: PageEnv; readonly zone: string }) {
  const { ctx } = env;
  const owner = env.staff.role === 'owner';
  const now = useNow(60_000);
  const today = todayIn(zone, new Date(now));
  const [range, setRange] = useState<DateRange>(() => resolveRange(undefined, undefined, todayIn(zone)));
  const [customOpen, setCustomOpen] = useState(false);
  const [customFrom, setCustomFrom] = useState(range.from);
  const [customTo, setCustomTo] = useState(range.to);
  const [customError, setCustomError] = useState<RangeProblem | null>(null);
  const previous = previousRange(range, today);
  const [picked, setPicked] = useState<Preset | null>(null);
  const preset = customOpen ? 'custom' : presetOf(range, today, picked);

  // Re-read when the range changes, or when data may have changed (a write here, a sync pull).
  const { state, retry } = useLoad(() => reportRange(ctx, range.from, range.to, previous, owner), [ctx.store, env.refresh, range.from, range.to, previous?.from, previous?.to, owner]);

  const choose = (next: DateRange): void => {
    setCustomOpen(false);
    setRange(next);
  };
  const pick = (p: Preset): void => {
    if (p === 'custom') {
      setCustomFrom(range.from);
      setCustomTo(range.to);
      setCustomError(null);
      setCustomOpen(true);
      return;
    }
    setPicked(p);
    const next = presetRange(p, today);
    if (next !== null) choose(next);
  };
  const apply = (event: Event): void => {
    event.preventDefault();
    const problem = rangeProblem(customFrom, customTo, today);
    setCustomError(problem);
    if (problem === null) choose({ from: customFrom, to: customTo });
  };

  const data: MoneyData = state.kind === 'ready' ? { state: 'ready', report: state.data } : state.kind === 'loading' ? { state: 'loading' } : { state: 'failed', failure: { kind: 'server' } };
  return (
    <MoneyView
      gymId="desk"
      gymName={env.gymName}
      data={data}
      range={range}
      preset={preset}
      today={today}
      customOpen={customOpen}
      customFrom={customFrom}
      customTo={customTo}
      customError={customError}
      owner={owner}
      showExport={false}
      showAsOf={false}
      online
      refreshing={false}
      notice={null}
      now={new Date(now)}
      menuOpen={false}
      onMenuOpen={() => undefined}
      onRetry={retry}
      onRefresh={retry}
      onPick={pick}
      onCustomFrom={setCustomFrom}
      onCustomTo={setCustomTo}
      onApplyCustom={apply}
      loadingView={<LoadingBlock />}
      errorView={<PageError onRetry={retry} />}
    />
  );
}
