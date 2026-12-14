import type { ComponentChildren } from 'preact';
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { navigate } from '../app/router';
import type { Failure } from '../core/failure';
import type { Lang } from '../core/prefs';
import { shortDay } from '../desk/format';
import type { ManagedGym } from '../gyms/gyms';
import { numberLocale, useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { METHODS, RANGE_MIN_DATE, type CashSession, type DeskOwnerRepository, type Method, type ReportRange } from './api';
import { clip } from './alertText';
import { egp, egpOut } from './money';
import { relativeAgo } from './DeskOwnerPage';
import { ReportCache } from './reportCache';
import { CSV_TABLES, csvFileName, downloadCsv, toCsv, type CsvTable } from './reportCsv';
import { bestBucket, bucketDays, changeOf, dayLabel, isGood, presetOf, presetRange, previousRange, PRESETS, rangeLabel, rangeProblem, resolveRange, todayIn, type DateRange, type Preset, type RangeProblem } from './ranges';
import { reportErrorKey } from './TodayPage';

// The owner's Money page (docs/designs/money_reports.md §6.2, §6.3): the money of a
// day, week, month or custom range (at most 366 days) with the previous period beside
// it. Owner, or a captain with desk_reports (report_range checks it too); the CSV is
// the owner's only, and a captain gets no expense categories and no cash-session notes.

type Data =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly report: ReportRange };

type Mode = 'switch' | 'refresh';

const PRESET_KEY: Readonly<Record<Preset, MessageKey>> = {
  today: 'rng.p.today',
  yesterday: 'rng.p.yesterday',
  this_week: 'rng.p.thisWeek',
  last_week: 'rng.p.lastWeek',
  this_month: 'rng.p.thisMonth',
  last_month: 'rng.p.lastMonth',
  custom: 'rng.p.custom',
};
const PROBLEM_KEY: Readonly<Record<RangeProblem, MessageKey>> = {
  incomplete: 'rng.err.incomplete',
  order: 'rng.err.order',
  too_long: 'rng.err.tooLong',
  too_early: 'rng.err.tooEarly',
  future: 'rng.err.future',
};
const METHOD_KEY: Readonly<Record<Method, MessageKey>> = { cash: 'owt.cash', card: 'owt.card', wallet: 'owt.wallet', transfer: 'owt.transfer' };
const CSV_KEY: Readonly<Record<CsvTable, MessageKey>> = {
  days: 'rng.csv.days',
  categories: 'rng.csv.categories',
  packages: 'rng.csv.packages',
  products: 'rng.csv.products',
  sessions: 'rng.csv.sessions',
};
const CATEGORY_KEY: Readonly<Record<string, MessageKey>> = {
  cleaning: 'dk.exp.cat.cleaning',
  maintenance: 'dk.exp.cat.maintenance',
  salaries: 'dk.exp.cat.salaries',
  utilities: 'dk.exp.cat.utilities',
  rent: 'dk.exp.cat.rent',
  other: 'dk.exp.cat.other',
  stock_purchase: 'dk.exp.cat.stock_purchase',
};

/** The time of day of an instant in the gym's zone (the browser's own when the zone is unknown). */
function timeIn(lang: Lang, at: Date, zone: string): string {
  const options: Intl.DateTimeFormatOptions = { hour: 'numeric', minute: '2-digit' };
  try {
    return new Intl.DateTimeFormat(numberLocale(lang), { ...options, timeZone: zone }).format(at);
  } catch {
    return new Intl.DateTimeFormat(numberLocale(lang), options).format(at);
  }
}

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
  const { t, lang } = useI18n();
  const owner = gym.role === 'owner';
  const [zone, setZone] = useState<string | null>(null);
  const today = todayIn(zone);
  const [range, setRange] = useState<DateRange>(() => resolveRange(from, to, todayIn(null)));
  const [customOpen, setCustomOpen] = useState(false);
  const [customFrom, setCustomFrom] = useState(range.from);
  const [customTo, setCustomTo] = useState(range.to);
  const [customError, setCustomError] = useState<RangeProblem | null>(null);
  const [data, setData] = useState<Data>({ state: 'loading' });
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
  const preset = customOpen ? 'custom' : presetOf(range, today);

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
      if (mode === 'refresh') cache.current.clear();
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
      setNotice(null);
      if (hasData.current) setRefreshing(true);
      else setData({ state: 'loading' });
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
    const next = presetRange(p, today);
    if (next) choose(next);
  };
  const apply = (event: Event) => {
    event.preventDefault();
    const problem = rangeProblem(customFrom, customTo, today);
    setCustomError(problem);
    if (!problem) choose({ from: customFrom, to: customTo });
  };

  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('rng.title')}</h1>
        <p class="sub" data-testid="money-sub">
          <bdi>{gym.name}</bdi> · {rangeLabel(lang, range)}
        </p>
      </div>
      <div class="rng-acts">
        {owner && data.state === 'ready' ? (
          <div class="rng-export">
            <button type="button" class="btn" data-testid="money-csv" aria-expanded={menuOpen} aria-controls="rng-csv-menu" onClick={() => { setMenuOpen(!menuOpen); }}>
              {t('rng.export')}
            </button>
            {menuOpen ? (
              <div id="rng-csv-menu" class="rng-menu" role="group" aria-label={t('rng.export')} onKeyDown={(e) => { if (e.key === 'Escape') setMenuOpen(false); }}>
                {CSV_TABLES.map((table) => (
                  <button
                    type="button"
                    class="btn ghost"
                    key={table}
                    data-testid={`csv-${table}`}
                    onClick={() => {
                      downloadCsv(csvFileName(table, data.report), toCsv(table, data.report, t));
                      setMenuOpen(false);
                    }}
                  >
                    {t(CSV_KEY[table])}
                  </button>
                ))}
              </div>
            ) : null}
          </div>
        ) : null}
        <button type="button" class="btn" data-testid="money-refresh" disabled={!online || data.state === 'loading' || refreshing} onClick={() => void load('refresh')}>
          {refreshing ? t('owt.refreshing') : t('owt.refresh')}
        </button>
      </div>
    </div>
  );

  const chips = (
    <div class="chips rep-presets" role="group" aria-label={t('rng.presets')}>
      {PRESETS.map((p) => (
        <button type="button" key={p} class={`chip${preset === p ? ' on' : ''}`} aria-pressed={preset === p} data-testid={`preset-${p}`} onClick={() => { pick(p); }}>
          {t(PRESET_KEY[p])}
        </button>
      ))}
    </div>
  );

  const custom = customOpen ? (
    <form class="panel rng-custom" onSubmit={apply} data-testid="money-custom" noValidate>
      <label class="field">
        <span>{t('rng.from')}</span>
        <input type="date" value={customFrom} min={RANGE_MIN_DATE} max={today} data-testid="custom-from" onInput={(e) => { setCustomFrom((e.target as HTMLInputElement).value); }} />
      </label>
      <label class="field">
        <span>{t('rng.to')}</span>
        <input type="date" value={customTo} min={RANGE_MIN_DATE} max={today} data-testid="custom-to" onInput={(e) => { setCustomTo((e.target as HTMLInputElement).value); }} />
      </label>
      <button type="submit" class="btn pri" data-testid="custom-apply">{t('rng.apply')}</button>
      <div class="live" role="status">
        {customError ? <p class="rng-err" data-testid="custom-error">{t(PROBLEM_KEY[customError])}</p> : null}
      </div>
    </form>
  ) : null;

  const shell = (body: ComponentChildren) => (
    <section class="stack rep" data-gym={gym.id}>
      {head}
      {chips}
      {custom}
      {body}
    </section>
  );

  if (data.state === 'loading') return shell(<LoadingView />);
  if (data.state === 'failed') {
    if (data.failure.reason === 'not_deployed') {
      return shell(
        <div class="panel" data-testid="money-not-deployed">
          <StateBlock icon="today" title={t('owt.notDeployedTitle')}>
            <p class="sub">{t('owt.notDeployedBody')}</p>
          </StateBlock>
        </div>,
      );
    }
    return shell(<ErrorView failure={data.failure} onRetry={() => void load('switch')} />);
  }

  const r = data.report;
  const cmp = r.previous;
  const compare = cmp ? rangeLabel(lang, { from: cmp.from, to: cmp.to }) : null;
  const empty = r.moneyIn.total === 0 && r.refunds.total === 0 && r.moneyOut.total === 0 && r.subscriptions.count === 0;
  const methods = METHODS.filter((m) => r.moneyIn.byMethod[m] > 0);
  const total = r.days.reduce((a, d) => ({ in: a.in + d.in, refunds: a.refunds + d.refunds, out: a.out + d.out, net: a.net + d.net }), { in: 0, refunds: 0, out: 0, net: 0 });

  /** "+12%" with its "vs 1–14 Oct" (read by a screen reader, shown for the net). */
  const delta = (current: number, before: number | undefined, reversed: boolean, full: boolean) => {
    if (!cmp || before === undefined || !compare) return null;
    const change = changeOf(current, before);
    if (!change) return null;
    const good = isGood(change, reversed);
    const text = change.direction === 'up' ? t('rng.up', { n: change.percent }) : change.direction === 'down' ? t('rng.down', { n: -change.percent }) : t('rng.same');
    return (
      <span class={`rng-delta${good === null ? '' : good ? ' good' : ' bad'}`} data-direction={change.direction}>
        <bdi>{text}</bdi>
        <span class={full ? undefined : 'sr-only'}> {t('rng.vs', { range: compare })}</span>
      </span>
    );
  };

  const asOf = r.asOf ? t('owt.asOf', { when: relativeAgo(lang, r.asOf, now) }) : t('owt.asOfNone');

  return shell(
    <>
      <div class="live" role="status">
        {notice ? (
          <div class="banner err">
            <Icon name="alert" />
            {notice}
          </div>
        ) : null}
      </div>
      <div class="rep-top">
        <p class="cap" data-testid="money-compare">{compare ? t('rng.compareWith', { range: compare }) : t('rng.noCompare')}</p>
        <p class="cap" data-testid="money-asof">{asOf}</p>
      </div>

      {empty ? (
        <div class="panel" data-testid="money-empty">
          <StateBlock icon="today" title={t('rng.emptyTitle')}>
            <p class="sub">{t('rng.emptyBody')}</p>
          </StateBlock>
        </div>
      ) : (
        <div class="stack" aria-busy={refreshing} data-testid="money">
          <section class="rep-hero" aria-labelledby="rng-net">
            <h2 class="rep-hero-label" id="rng-net">{t('rng.net')}</h2>
            <div class={`rep-hero-total num${r.net < 0 ? ' rng-neg' : ''}`} data-testid="money-net">{egp(lang, r.net)}</div>
            <div class="cap rng-hero-delta" data-testid="money-net-change">{delta(r.net, cmp?.net, false, true)}</div>
            <dl class="rep-hero-parts">
              <div>
                <dt>{t('rng.moneyIn')}</dt>
                <dd class="num up" data-testid="money-in">{egp(lang, r.moneyIn.total)} {delta(r.moneyIn.total, cmp?.moneyIn, false, false)}</dd>
              </div>
              <div>
                <dt>{t('owt.subs')}</dt>
                <dd class="num up">{egp(lang, r.moneyIn.subscriptions)}</dd>
              </div>
              <div>
                <dt>{t('owt.sales')}</dt>
                <dd class="num up">{egp(lang, r.moneyIn.sales)}</dd>
              </div>
              <div>
                <dt>{t('owt.collections')}</dt>
                <dd class="num up">{egp(lang, r.moneyIn.collections)}</dd>
              </div>
              <div>
                <dt>{t('owt.refunds')}</dt>
                <dd class="num out" data-testid="money-refunds">{egpOut(lang, r.refunds.total)} {delta(r.refunds.total, cmp?.refunds, true, false)}</dd>
              </div>
              <div>
                <dt>{t('owt.out')}</dt>
                <dd class="num out" data-testid="money-out">{egpOut(lang, r.moneyOut.total)} {delta(r.moneyOut.total, cmp?.moneyOut, true, false)}</dd>
              </div>
              {r.moneyOut.stockPurchases > 0 ? (
                <div>
                  <dt>{t('rng.stock')}</dt>
                  <dd class="num out" data-testid="money-stock">{egpOut(lang, r.moneyOut.stockPurchases)}</dd>
                </div>
              ) : null}
            </dl>
            <ul class="rep-methods" aria-label={t('owt.byMethod')} data-testid="money-methods">
              {methods.length === 0 ? (
                <li>—</li>
              ) : (
                methods.map((m) => (
                  <li key={m}>
                    {t(METHOD_KEY[m])} <b class="num">{egp(lang, r.moneyIn.byMethod[m])}</b>
                  </li>
                ))
              )}
            </ul>
          </section>

          <Chart report={r} lang={lang} />

          <section class="panel" aria-labelledby="rng-days" data-testid="money-days">
            <h2 class="h2" id="rng-days">{t('rng.byDay')}</h2>
            <div class="rng-wide tbl-wrap">
              <table class="rng-table" data-testid="money-table">
                <thead>
                  <tr>
                    <th scope="col">{t('rng.colDate')}</th>
                    <th scope="col" class="num">{t('rng.colIn')}</th>
                    <th scope="col" class="num">{t('rng.colRefunds')}</th>
                    <th scope="col" class="num">{t('rng.colOut')}</th>
                    <th scope="col" class="num">{t('rng.colNet')}</th>
                  </tr>
                </thead>
                <tbody>
                  {r.days.map((d) => (
                    <tr key={d.date}>
                      <th scope="row">{dayLabel(lang, d.date, true)}</th>
                      <td class="num">{egp(lang, d.in)}</td>
                      <td class="num">{egp(lang, d.refunds)}</td>
                      <td class="num">{egp(lang, d.out)}</td>
                      <td class={`num${d.net < 0 ? ' rng-neg' : ''}`}>{egp(lang, d.net)}</td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr data-testid="money-table-total">
                    <th scope="row">{t('rng.total')}</th>
                    <td class="num">{egp(lang, total.in)}</td>
                    <td class="num">{egp(lang, total.refunds)}</td>
                    <td class="num">{egp(lang, total.out)}</td>
                    <td class={`num${total.net < 0 ? ' rng-neg' : ''}`}>{egp(lang, total.net)}</td>
                  </tr>
                </tfoot>
              </table>
            </div>
            <ul class="rng-narrow rep-list" data-testid="money-daylist">
              {r.days.map((d) => (
                <li key={d.date} class="rng-row">
                  <b>{dayLabel(lang, d.date, true)}</b>
                  <span class="cap num">
                    {t('rng.colIn')} {egp(lang, d.in)} · {t('rng.colOut')} {egp(lang, d.out)}
                    {d.refunds > 0 ? ` · ${t('rng.colRefunds')} ${egp(lang, d.refunds)}` : ''}
                  </span>
                  <span class={`num${d.net < 0 ? ' rng-neg' : ''}`}>{egp(lang, d.net)}</span>
                </li>
              ))}
              <li class="rng-row rng-total">
                <b>{t('rng.total')}</b>
                <span class="cap num">
                  {t('rng.colIn')} {egp(lang, total.in)} · {t('rng.colOut')} {egp(lang, total.out)}
                </span>
                <span class={`num${total.net < 0 ? ' rng-neg' : ''}`}>{egp(lang, total.net)}</span>
              </li>
            </ul>
          </section>

          {r.moneyOut.byCategory ? (
            <section class="panel" aria-labelledby="rng-cats" data-testid="money-cats">
              <h2 class="h2" id="rng-cats">{t('rng.categories')}</h2>
              {r.moneyOut.byCategory.length === 0 ? (
                <p class="sub">—</p>
              ) : (
                <ul class="rep-list">
                  {r.moneyOut.byCategory.map((c, i) => {
                    const key = CATEGORY_KEY[c.category.trim().toLowerCase()];
                    const max = Math.max(1, ...(r.moneyOut.byCategory ?? []).map((x) => x.amount));
                    return (
                      <li key={`${c.category}-${i}`} class="rng-cat">
                        <span class="rng-cat-name">{key ? t(key) : <bdi>{clip(c.category)}</bdi>}</span>
                        <span class="num">{egp(lang, c.amount)}</span>
                        <span class="rng-meter" aria-hidden="true">
                          <span style={{ width: `${Math.max(2, Math.round((c.amount / max) * 100))}%` }} />
                        </span>
                      </li>
                    );
                  })}
                </ul>
              )}
            </section>
          ) : null}

          <section class="panel" aria-labelledby="rng-subs" data-testid="money-subs">
            <h2 class="h2" id="rng-subs">{t('rng.subsTitle')}</h2>
            <div class="rep-kpis">
              <div class="rep-kpi">
                <span class="rep-kpi-label">{t('rng.subsSold')}</span>
                <b class="rep-kpi-n num" data-testid="subs-count">{r.subscriptions.count}</b>
                {delta(r.subscriptions.count, cmp?.subscriptions, false, false)}
              </div>
              <div class="rep-kpi">
                <span class="rep-kpi-label">{t('rng.subsNew')}</span>
                <b class="rep-kpi-n num" data-testid="subs-new">{r.subscriptions.new}</b>
              </div>
              <div class="rep-kpi">
                <span class="rep-kpi-label">{t('rng.subsRenewals')}</span>
                <b class="rep-kpi-n num" data-testid="subs-renewals">{r.subscriptions.renewals}</b>
              </div>
              <div class="rep-kpi">
                <span class="rep-kpi-label">{t('rng.subsValue')}</span>
                <b class="rep-kpi-n num">{egp(lang, r.subscriptions.value)}</b>
              </div>
            </div>
            {r.subscriptions.byPackage.length > 0 ? (
              <ul class="rep-list" aria-label={t('rng.packages')} data-testid="money-packages">
                {r.subscriptions.byPackage.map((p, i) => (
                  <li key={`${p.package}-${i}`} class="rng-row">
                    <b><bdi>{clip(p.package)}</bdi></b>
                    <span class="cap num">{t('rng.count', { n: p.count })}</span>
                    <span class="num">{egp(lang, p.value)}</span>
                  </li>
                ))}
              </ul>
            ) : null}
          </section>

          <section class="panel" aria-labelledby="rng-products" data-testid="money-products">
            <h2 class="h2" id="rng-products">{t('rng.products')}</h2>
            {r.products.length === 0 ? (
              <p class="sub">{t('rng.productsNone')}</p>
            ) : (
              <ul class="rep-list">
                {r.products.map((p, i) => (
                  <li key={`${p.name}-${i}`} class="rng-row">
                    <b><bdi>{clip(p.name)}</bdi></b>
                    <span class="cap num">{t('rng.qty', { n: p.qty })}</span>
                    <span class="num">{egp(lang, p.revenue)}</span>
                  </li>
                ))}
              </ul>
            )}
          </section>

          <Sessions report={r} lang={lang} owner={owner} />
        </div>
      )}
    </>,
  );
}

/** One bar pair (money in, money out) per day, or per week over 62 days. No chart library. */
function Chart({ report, lang }: { readonly report: ReportRange; readonly lang: Lang }) {
  const { t } = useI18n();
  const buckets = bucketDays(report.days);
  const best = bestBucket(buckets);
  const weekly = buckets[0]?.weekly === true;
  const max = Math.max(1, ...buckets.map((b) => Math.max(b.in, b.out)));
  const height = (n: number) => `${n > 0 ? Math.max(4, Math.round((n / max) * 100)) : 0}%`;
  return (
    <section class="panel" aria-labelledby="rng-chart" data-testid="money-chart-panel">
      <h2 class="h2" id="rng-chart">{weekly ? t('rng.chartWeeks') : t('rng.chartDays')}</h2>
      {best ? (
        <>
          <div
            class="rep-bars rng-bars"
            role="img"
            dir="ltr"
            data-testid="money-chart"
            aria-label={t(weekly ? 'rng.bestWeek' : 'rng.bestDay', { day: dayLabel(lang, best.date), amount: egp(lang, best.in) })}
          >
            {buckets.map((b) => (
              <span class="rng-grp" key={b.date}>
                <span class="rep-bar" style={{ height: height(b.in) }} />
                <span class="rep-bar rng-bar-out" style={{ height: height(b.out) }} />
              </span>
            ))}
          </div>
          <div class="rng-axis cap num" aria-hidden="true" dir="ltr">
            <span>{dayLabel(lang, buckets[0]?.date ?? report.from)}</span>
            <span>{dayLabel(lang, report.to)}</span>
          </div>
          <p class="cap rng-legend">
            <span><i class="rng-sw" aria-hidden="true" /> {t('rng.colIn')}</span>
            <span><i class="rng-sw out" aria-hidden="true" /> {t('rng.colOut')}</span>
          </p>
        </>
      ) : (
        <p class="sub" data-testid="money-chart-empty">{t('rng.chartNone')}</p>
      )}
    </section>
  );
}

/** Closed cash sessions, like the desk's past shifts (board Cash). The owner sees the notes. */
function Sessions({ report, lang, owner }: { readonly report: ReportRange; readonly lang: Lang; readonly owner: boolean }) {
  const { t } = useI18n();
  const rows = report.cashSessions;
  const shift = (s: CashSession) => `${shortDay(lang, s.businessDate)} · ${timeIn(lang, s.openedAt, report.timeZone)}`;
  const diff = (s: CashSession) => (
    <span class={`num${s.flagged ? ' rng-neg' : ''}`}>
      {egp(lang, s.difference)}
      {s.flagged ? (
        <>
          <span aria-hidden="true"> ⚑</span>
          <span class="sr-only"> {t('rng.flagged')}</span>
        </>
      ) : null}
    </span>
  );
  const note = (s: CashSession) => (owner && s.note ? <p class="cap rng-note" data-testid="session-note"><bdi>{clip(s.note)}</bdi></p> : null);
  return (
    <section class="panel" aria-labelledby="rng-sessions" data-testid="money-sessions">
      <h2 class="h2" id="rng-sessions">{t('rng.sessions')}</h2>
      {rows.length === 0 ? (
        <p class="sub" data-testid="money-sessions-none">{t('rng.sessionsNone')}</p>
      ) : (
        <>
          <div class="rng-wide tbl-wrap">
            <table class="rng-table" data-testid="money-sessions-table">
              <thead>
                <tr>
                  <th scope="col">{t('rng.colShift')}</th>
                  <th scope="col">{t('rng.colStaff')}</th>
                  <th scope="col" class="num">{t('rng.colExpected')}</th>
                  <th scope="col" class="num">{t('rng.colCounted')}</th>
                  <th scope="col" class="num">{t('rng.colDifference')}</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((s) => (
                  <tr key={`${s.closedAt.getTime()}${shift(s)}`} data-flagged={s.flagged}>
                    <th scope="row">
                      {shift(s)}
                      {note(s)}
                    </th>
                    <td>{s.staffName ? <bdi>{clip(s.staffName)}</bdi> : '—'}</td>
                    <td class="num">{egp(lang, s.expected)}</td>
                    <td class="num">{egp(lang, s.counted)}</td>
                    <td>{diff(s)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <ul class="rng-narrow rep-list" data-testid="money-sessions-list">
            {rows.map((s) => (
              <li key={`${s.closedAt.getTime()}${shift(s)}`} class="rng-row">
                <b>{shift(s)}</b>
                <span class="cap">{s.staffName ? <bdi>{clip(s.staffName)}</bdi> : '—'}</span>
                <span class="cap num">{t('rng.colExpected')} {egp(lang, s.expected)} · {t('rng.colCounted')} {egp(lang, s.counted)}</span>
                {diff(s)}
                {note(s)}
              </li>
            ))}
          </ul>
          {report.cashSessionsTruncated ? <p class="cap" data-testid="money-sessions-more">{t('rng.sessionsMore')}</p> : null}
        </>
      )}
    </section>
  );
}
