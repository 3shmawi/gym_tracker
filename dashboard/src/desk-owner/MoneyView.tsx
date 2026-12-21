import type { ComponentChildren } from 'preact';
import type { Failure } from '../core/failure';
import type { Lang } from '../core/prefs';
import { shortDay } from '../desk/format';
import { numberLocale, useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { METHODS, RANGE_MIN_DATE, type CashSession, type Method, type ReportRange } from './api';
import { clip } from './alertText';
import { Money } from '../desk/Money';
import { egp } from './money';
import { relativeAgo } from './DeskOwnerPage';
import { CSV_TABLES, csvFileName, downloadCsv, toCsv, type CsvTable } from './reportCsv';
import { bestBucket, bucketDays, changeOf, dayLabel, isGood, PRESETS, rangeLabel, type DateRange, type Preset, type RangeProblem } from './ranges';

// The Money report on screen (docs/designs/money_reports.md §6.2, §6.3, §6.4): data and
// callbacks only. The owner's web page (MoneyPage.tsx) and the desk's Reports page
// (desk/ReportsPage.tsx) both render it, each loading the report its own way. The CSV is
// the web owner's only (`showExport`), and a captain gets no expense categories and no
// cash-session notes (the report itself has none).

export type MoneyData =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly report: ReportRange };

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

export interface MoneyViewProps {
  readonly gymId: string;
  readonly gymName: string;
  readonly data: MoneyData;
  readonly range: DateRange;
  /** The chip that is on (`custom` while the custom form is open). */
  readonly preset: Preset;
  /** The latest day a custom range may end on (the gym's today). */
  readonly today: string;
  readonly customOpen: boolean;
  readonly customFrom: string;
  readonly customTo: string;
  readonly customError: RangeProblem | null;
  /** The owner sees cash-session notes (and, with `showExport`, the CSV menu). */
  readonly owner: boolean;
  /** The Export button (web owner only; never on the desk). */
  readonly showExport: boolean;
  /** Show the "synced from the desk x ago" line (the desk's own report has no such time). */
  readonly showAsOf?: boolean;
  readonly online: boolean;
  readonly refreshing: boolean;
  readonly notice: string | null;
  readonly now: Date;
  readonly menuOpen: boolean;
  readonly onMenuOpen: (open: boolean) => void;
  readonly onRetry: () => void;
  readonly onRefresh: () => void;
  readonly onPick: (preset: Preset) => void;
  readonly onCustomFrom: (value: string) => void;
  readonly onCustomTo: (value: string) => void;
  readonly onApplyCustom: (event: Event) => void;
  /** Replaces the loading and the failed state (the desk's own state views). */
  readonly loadingView?: ComponentChildren;
  readonly errorView?: ComponentChildren;
}

export function MoneyView({
  gymId,
  gymName,
  data,
  range,
  preset,
  today,
  customOpen,
  customFrom,
  customTo,
  customError,
  owner,
  showExport,
  showAsOf = true,
  online,
  refreshing,
  notice,
  now,
  menuOpen,
  onMenuOpen,
  onRetry,
  onRefresh,
  onPick,
  onCustomFrom,
  onCustomTo,
  onApplyCustom,
  loadingView,
  errorView,
}: MoneyViewProps) {
  const { t, lang } = useI18n();
  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('rng.title')}</h1>
        <p class="sub" data-testid="money-sub">
          <bdi>{gymName}</bdi> · {rangeLabel(lang, range)}
        </p>
      </div>
      <div class="rng-acts">
        {owner && showExport && data.state === 'ready' ? (
          <div class="rng-export">
            <button type="button" class="btn" data-testid="money-csv" aria-expanded={menuOpen} aria-controls="rng-csv-menu" onClick={() => { onMenuOpen(!menuOpen); }}>
              {t('rng.export')}
            </button>
            {menuOpen ? (
              <div id="rng-csv-menu" class="rng-menu" role="group" aria-label={t('rng.export')} onKeyDown={(e) => { if (e.key === 'Escape') onMenuOpen(false); }}>
                {CSV_TABLES.map((table) => (
                  <button
                    type="button"
                    class="btn ghost"
                    key={table}
                    data-testid={`csv-${table}`}
                    onClick={() => {
                      downloadCsv(csvFileName(table, data.report), toCsv(table, data.report, t));
                      onMenuOpen(false);
                    }}
                  >
                    {t(CSV_KEY[table])}
                  </button>
                ))}
              </div>
            ) : null}
          </div>
        ) : null}
        <button type="button" class="btn" data-testid="money-refresh" disabled={!online || data.state === 'loading' || refreshing} onClick={onRefresh}>
          {refreshing ? t('owt.refreshing') : t('owt.refresh')}
        </button>
      </div>
    </div>
  );

  const chips = (
    <div class="chips rep-presets" role="group" data-guide-target="money-range" aria-label={t('rng.presets')}>
      {PRESETS.map((p) => (
        <button type="button" key={p} class={`chip${preset === p ? ' on' : ''}`} aria-pressed={preset === p} data-testid={`preset-${p}`} onClick={() => { onPick(p); }}>
          {t(PRESET_KEY[p])}
        </button>
      ))}
    </div>
  );

  const custom = customOpen ? (
    <form class="panel rng-custom" onSubmit={onApplyCustom} data-testid="money-custom" noValidate>
      <label class="field">
        <span>{t('rng.from')}</span>
        <input type="date" value={customFrom} min={RANGE_MIN_DATE} max={today} data-testid="custom-from" onInput={(e) => { onCustomFrom((e.target as HTMLInputElement).value); }} />
      </label>
      <label class="field">
        <span>{t('rng.to')}</span>
        <input type="date" value={customTo} min={RANGE_MIN_DATE} max={today} data-testid="custom-to" onInput={(e) => { onCustomTo((e.target as HTMLInputElement).value); }} />
      </label>
      <button type="submit" class="btn pri" data-testid="custom-apply">{t('rng.apply')}</button>
      <div class="live" role="status">
        {customError ? <p class="rng-err" data-testid="custom-error">{t(PROBLEM_KEY[customError])}</p> : null}
      </div>
    </form>
  ) : null;

  const shell = (body: ComponentChildren) => (
    <section class="stack rep" data-gym={gymId}>
      {head}
      {chips}
      {custom}
      {body}
    </section>
  );

  if (data.state === 'loading') return shell(loadingView ?? <LoadingView />);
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
    return shell(errorView ?? <ErrorView failure={data.failure} onRetry={onRetry} />);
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
        {showAsOf ? <p class="cap" data-testid="money-asof">{asOf}</p> : null}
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
            <div class={`rep-hero-total${r.net < 0 ? ' rng-neg' : ''}`} data-testid="money-net"><Money lang={lang} piastres={r.net} /></div>
            <div class="cap rng-hero-delta" data-testid="money-net-change">{delta(r.net, cmp?.net, false, true)}</div>
            <dl class="rep-hero-parts">
              <div>
                <dt>{t('rng.moneyIn')}</dt>
                <dd class="up" data-testid="money-in"><Money lang={lang} piastres={r.moneyIn.total} /> {delta(r.moneyIn.total, cmp?.moneyIn, false, false)}</dd>
              </div>
              <div>
                <dt>{t('owt.subs')}</dt>
                <dd class="up"><Money lang={lang} piastres={r.moneyIn.subscriptions} /></dd>
              </div>
              <div>
                <dt>{t('owt.sales')}</dt>
                <dd class="up"><Money lang={lang} piastres={r.moneyIn.sales} /></dd>
              </div>
              <div>
                <dt>{t('owt.collections')}</dt>
                <dd class="up"><Money lang={lang} piastres={r.moneyIn.collections} /></dd>
              </div>
              <div>
                <dt>{t('owt.refunds')}</dt>
                <dd class="out" data-testid="money-refunds"><Money lang={lang} piastres={r.refunds.total} out /> {delta(r.refunds.total, cmp?.refunds, true, false)}</dd>
              </div>
              <div>
                <dt>{t('owt.out')}</dt>
                <dd class="out" data-testid="money-out"><Money lang={lang} piastres={r.moneyOut.total} out /> {delta(r.moneyOut.total, cmp?.moneyOut, true, false)}</dd>
              </div>
              {r.moneyOut.stockPurchases > 0 ? (
                <div>
                  <dt>{t('rng.stock')}</dt>
                  <dd class="out" data-testid="money-stock"><Money lang={lang} piastres={r.moneyOut.stockPurchases} out /></dd>
                </div>
              ) : null}
            </dl>
            <ul class="rep-methods" aria-label={t('owt.byMethod')} data-testid="money-methods">
              {methods.length === 0 ? (
                <li>—</li>
              ) : (
                methods.map((m) => (
                  <li key={m}>
                    {t(METHOD_KEY[m])} <b><Money lang={lang} piastres={r.moneyIn.byMethod[m]} /></b>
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
                      <td><Money lang={lang} piastres={d.in} /></td>
                      <td><Money lang={lang} piastres={d.refunds} /></td>
                      <td><Money lang={lang} piastres={d.out} /></td>
                      <td class={d.net < 0 ? 'rng-neg' : ''}><Money lang={lang} piastres={d.net} /></td>
                    </tr>
                  ))}
                </tbody>
                <tfoot>
                  <tr data-testid="money-table-total">
                    <th scope="row">{t('rng.total')}</th>
                    <td><Money lang={lang} piastres={total.in} /></td>
                    <td><Money lang={lang} piastres={total.refunds} /></td>
                    <td><Money lang={lang} piastres={total.out} /></td>
                    <td class={total.net < 0 ? 'rng-neg' : ''}><Money lang={lang} piastres={total.net} /></td>
                  </tr>
                </tfoot>
              </table>
            </div>
            <ul class="rng-narrow rep-list" data-testid="money-daylist">
              {r.days.map((d) => (
                <li key={d.date} class="rng-row">
                  <b>{dayLabel(lang, d.date, true)}</b>
                  <span class="cap">
                    {t('rng.colIn')} <Money lang={lang} piastres={d.in} /> · {t('rng.colOut')} <Money lang={lang} piastres={d.out} />
                    {d.refunds > 0 ? <> · {t('rng.colRefunds')} <Money lang={lang} piastres={d.refunds} /></> : ''}
                  </span>
                  <span class={d.net < 0 ? 'rng-neg' : ''}><Money lang={lang} piastres={d.net} /></span>
                </li>
              ))}
              <li class="rng-row rng-total">
                <b>{t('rng.total')}</b>
                <span class="cap">
                  {t('rng.colIn')} <Money lang={lang} piastres={total.in} /> · {t('rng.colOut')} <Money lang={lang} piastres={total.out} />
                </span>
                <span class={total.net < 0 ? 'rng-neg' : ''}><Money lang={lang} piastres={total.net} /></span>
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
                        <span><Money lang={lang} piastres={c.amount} /></span>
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
                <b class="rep-kpi-n"><Money lang={lang} piastres={r.subscriptions.value} /></b>
              </div>
            </div>
            {r.subscriptions.byPackage.length > 0 ? (
              <ul class="rep-list" aria-label={t('rng.packages')} data-testid="money-packages">
                {r.subscriptions.byPackage.map((p, i) => (
                  <li key={`${p.package}-${i}`} class="rng-row">
                    <b><bdi>{clip(p.package)}</bdi></b>
                    <span class="cap">{t('rng.count', { n: p.count })}</span>
                    <span><Money lang={lang} piastres={p.value} /></span>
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
                    <span class="cap">{t('rng.qty', { n: p.qty })}</span>
                    <span><Money lang={lang} piastres={p.revenue} /></span>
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
    <span class={s.difference < 0 || (s.flagged && s.difference === 0) ? 'rng-neg' : s.difference > 0 ? 'rng-over' : ''}>
      <Money lang={lang} piastres={s.difference} signed />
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
                    <td><Money lang={lang} piastres={s.expected} /></td>
                    <td><Money lang={lang} piastres={s.counted} /></td>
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
                <span class="cap rng-staff">{s.staffName ? <bdi>{clip(s.staffName)}</bdi> : '—'}</span>
                <dl class="rng-shift-grid">
                  <dt>{t('rng.colExpected')}</dt>
                  <dd><Money lang={lang} piastres={s.expected} /></dd>
                  <dt>{t('rng.colCounted')}</dt>
                  <dd><Money lang={lang} piastres={s.counted} /></dd>
                  <dt>{t('rng.colDifference')}</dt>
                  <dd>{diff(s)}</dd>
                </dl>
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
