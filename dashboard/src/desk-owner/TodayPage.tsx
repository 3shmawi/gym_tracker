import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { linkHandler, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { clockParts, shortDay } from '../desk/format';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { withSlot } from '../ui/rich';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { METHODS, type DeskOwnerRepository, type Method, type ReportToday, type WeeklySummary } from './api';
import { AlertDetail } from './AlertDetail';
import { alertIcon, alertTitle } from './alertText';
import { LastWeekCard } from './LastWeekCard';
import { Money } from '../desk/Money';
import { relativeAgo } from './DeskOwnerPage';
import { AUTO_REFRESH_MS, useAutoRefresh } from './useAutoRefresh';

// The owner's Today page (docs/designs/gym_desk.md §6.8): the money, the
// numbers and what needs a look, "as of the last sync". Owner, or a captain
// with desk_reports (the report_today RPC checks it too). Read only.

/** A reload when the tab comes back is skipped if the last one was this recent (see useAutoRefresh). */
export const REVISIT_MS = AUTO_REFRESH_MS;

type Data =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly report: ReportToday };

type Notice = { readonly text: string };

const METHOD_KEY: Readonly<Record<Method, MessageKey>> = { cash: 'owt.cash', card: 'owt.card', wallet: 'owt.wallet', transfer: 'owt.transfer' };

export function reportErrorKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'owt.errForbidden';
    case 'offline':
      return 'owt.errOffline';
    default:
      return 'owt.errServer';
  }
}

/** The busiest hour (the first one when several tie), or null when nobody came. */
export function busiestHour(byHour: readonly number[]): { readonly hour: number; readonly count: number } | null {
  let best: { hour: number; count: number } | null = null;
  byHour.forEach((count, hour) => {
    if (count > 0 && (!best || count > best.count)) best = { hour, count };
  });
  return best;
}

export function TodayPage({ gym, desk, online }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const [data, setData] = useState<Data>({ state: 'loading' });
  const [refreshing, setRefreshing] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [now, setNow] = useState(() => new Date());
  // "Last week": loaded after the numbers, never blocks them; any failure leaves the card out.
  const [weekly, setWeekly] = useState<WeeklySummary | null>(null);
  const token = useRef(0);
  const tRef = useRef(t);
  tRef.current = t;
  const loadedAt = useRef(0);
  const hasData = useRef(false);

  const load = useCallback(
    async (quiet: boolean, silent = false) => {
      const mine = ++token.current;
      if (silent) {
        // A background refresh: no spinner, no notice; a failure keeps what is on screen.
      } else {
        if (quiet) setRefreshing(true);
        else setData({ state: 'loading' });
        setNotice(null);
      }
      const result = await desk.reportToday(gym.id);
      if (mine !== token.current) return;
      setRefreshing(false);
      loadedAt.current = Date.now();
      setNow(new Date());
      if (result.ok) {
        hasData.current = true;
        setData({ state: 'ready', report: result.value });
      } else if (silent && hasData.current) {
        // Nothing new to say: the last good numbers stay.
      } else if (quiet && hasData.current) {
        // The last good numbers stay on screen; the notice says the refresh failed.
        setNotice({ text: tRef.current(reportErrorKey(result.failure)) });
      } else setData({ state: 'failed', failure: result.failure });
    },
    [desk, gym.id],
  );

  useEffect(() => {
    hasData.current = false;
    void load(false);
    return () => {
      token.current++;
    };
  }, [desk, gym.id]);

  useEffect(() => {
    let alive = true;
    setWeekly(null);
    void desk.weeklySummary(gym.id).then((result) => {
      if (alive && result.ok) setWeekly(result.value);
    });
    return () => {
      alive = false;
    };
  }, [desk, gym.id]);

  // "2 minutes ago" stays true while the page is open.
  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 30_000);
    return () => {
      clearInterval(timer);
    };
  }, []);

  // Reloads itself every 30 s while the tab is visible and online (and when it comes back).
  useAutoRefresh(() => (hasData.current ? load(true, true) : undefined), { gymId: gym.id, kinds: ['desk', 'alerts', 'requests', 'members', 'workouts'] });

  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('owt.title')}</h1>
        {data.state === 'ready' ? (
          <p class="sub" data-testid="today-sub">
            <bdi>{gym.name}</bdi> · {shortDay(lang, data.report.date)}
          </p>
        ) : null}
      </div>
      <button type="button" class="btn" data-testid="today-refresh" disabled={!online || data.state === 'loading' || refreshing} onClick={() => void load(true)}>
        {refreshing ? t('owt.refreshing') : t('owt.refresh')}
      </button>
    </div>
  );

  if (data.state === 'loading') {
    return (
      <section class="stack rep" data-gym={gym.id}>
        {head}
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    if (data.failure.reason === 'not_deployed') {
      return (
        <section class="stack rep" data-gym={gym.id}>
          {head}
          <div class="panel" data-testid="today-not-deployed">
            <StateBlock icon="today" title={t('owt.notDeployedTitle')}>
              <p class="sub">{t('owt.notDeployedBody')}</p>
            </StateBlock>
          </div>
        </section>
      );
    }
    return (
      <section class="stack rep" data-gym={gym.id}>
        {head}
        <ErrorView failure={data.failure} onRetry={() => void load(false)} />
      </section>
    );
  }

  const r = data.report;
  const deskRoute: Route = { name: 'desk', gymId: gym.id };
  const alertsRoute: Route = { name: 'alerts', gymId: gym.id };
  const followupRoute: Route = { name: 'followup', gymId: gym.id };
  const methods = METHODS.filter((m) => r.moneyIn.byMethod[m] > 0);
  const delta = r.checkIns.today - r.checkIns.yesterday;
  const peak = busiestHour(r.checkIns.byHour);
  const maxCount = peak?.count ?? 0;
  const deskLine =
    r.desk.state === 'active'
      ? r.desk.lastSeenAt
        ? t('owt.deskActive', { when: relativeAgo(lang, r.desk.lastSeenAt, now) })
        : t('owt.deskNever')
      : t('owt.deskNone');

  return (
    <section class="stack rep" data-gym={gym.id} data-testid="today">
      {head}

      <div class="live" role="status">
        {notice ? (
          <div class="banner err">
            <Icon name="alert" />
            {notice.text}
          </div>
        ) : null}
      </div>

      <div class="rep-top">
        <p class={`rep-desk${r.desk.state === 'active' ? ' on' : ''}`} data-testid="today-desk">
          <span class="rep-dot" aria-hidden="true" />
          <span>{deskLine}</span>
          {r.desk.state === 'none' && gym.role === 'owner' ? (
            <a href={pathOf(deskRoute)} data-testid="today-desk-link" onClick={linkHandler(deskRoute)}>
              {t('owt.deskSetup')}
            </a>
          ) : null}
        </p>
        <p class="cap" data-testid="today-asof">
          {r.asOf ? t('owt.asOf', { when: relativeAgo(lang, r.asOf, now) }) : t('owt.asOfNone')}
        </p>
      </div>

      <section class="rep-hero" aria-labelledby="owt-money" data-testid="today-money">
        <h2 class="rep-hero-label" id="owt-money">{t('owt.moneyIn')}</h2>
        <div class="rep-hero-total" data-testid="today-total"><Money lang={lang} piastres={r.moneyIn.total} /></div>
        <dl class="rep-hero-parts">
          <div>
            <dt>{t('owt.subs')}</dt>
            <dd class="up"><Money lang={lang} piastres={r.moneyIn.subscriptions} /></dd>
          </div>
          <div>
            <dt>{t('owt.sales')}</dt>
            <dd class="up"><Money lang={lang} piastres={r.moneyIn.sales} /></dd>
          </div>
          {r.moneyIn.collections > 0 ? (
            <div>
              <dt>{t('owt.collections')}</dt>
              <dd class="up"><Money lang={lang} piastres={r.moneyIn.collections} /></dd>
            </div>
          ) : null}
          <div>
            <dt>{t('owt.out')}</dt>
            <dd class="out" data-testid="today-out"><Money lang={lang} piastres={r.moneyOut} out /></dd>
          </div>
          {r.refunds > 0 ? (
            <div>
              <dt>{t('owt.refunds')}</dt>
              <dd class="out" data-testid="today-refunds"><Money lang={lang} piastres={r.refunds} out /></dd>
            </div>
          ) : null}
        </dl>
        <ul class="rep-methods" aria-label={t('owt.byMethod')} data-testid="today-methods">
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

      <div class="rep-kpis">
        <div class="rep-kpi" data-testid="kpi-checkins">
          <span class="rep-kpi-label">{t('owt.checkIns')}</span>
          <b class="rep-kpi-n num">{r.checkIns.today}</b>
          <span class={`cap rep-delta${delta > 0 ? ' up' : ''}`}>{delta === 0 ? t('owt.same') : delta > 0 ? t('owt.up', { n: delta }) : t('owt.down', { n: -delta })}</span>
        </div>
        <div class="rep-kpi" data-testid="kpi-subs">
          <span class="rep-kpi-label">{t('owt.newSubs')}</span>
          <b class="rep-kpi-n num">{r.newSubscriptions.total}</b>
          <span class="cap">{t('owt.renewNew', { renewals: r.newSubscriptions.renewals, new: r.newSubscriptions.new })}</span>
        </div>
        <div class="rep-kpi" data-testid="kpi-expiring">
          <span class="rep-kpi-label">{t('owt.expiring')}</span>
          <b class="rep-kpi-n num">{r.expiringWeek}</b>
          <span class="cap warn">{t('owt.expiringHint')}</span>
          <a href={pathOf(followupRoute)} data-testid="today-followup-link" onClick={linkHandler(followupRoute)}>
            {t('fw.seeList')}
          </a>
        </div>
        <div class="rep-kpi" data-testid="kpi-debts">
          <span class="rep-kpi-label">{t('owt.debts')}</span>
          <b class="rep-kpi-n"><Money lang={lang} piastres={r.debts.total} /></b>
          <span class="cap">{t('owt.debtsMembers', { n: r.debts.customers })}</span>
        </div>
      </div>

      {weekly ? <LastWeekCard gymId={gym.id} summary={weekly} /> : null}

      <section class="panel" aria-labelledby="owt-cash" data-testid="today-cash">
        <h2 class="h2" id="owt-cash">{t('owt.cashTitle')}</h2>
        {r.cash.open ? (
          <>
            <div class="rep-cash-n" data-testid="today-cash-expected">{r.cash.expected !== null ? <Money lang={lang} piastres={r.cash.expected} /> : '—'}</div>
            <p class="cap">{t('owt.cashExpected')}</p>
            {r.cash.openedAt ? (
              <p class="cap" data-testid="today-cash-opened">
                {withSlot(
                  t('owt.cashOpened', { time: clockParts(lang, r.cash.openedAt.getTime()).time }),
                  'name',
                  r.cash.staffName ? <bdi>{r.cash.staffName.slice(0, 120)}</bdi> : '—',
                )}
              </p>
            ) : null}
          </>
        ) : (
          <p class="sub" data-testid="today-cash-none">{t('owt.cashNone')}</p>
        )}
      </section>

      <section class="panel" aria-labelledby="owt-hours" data-testid="today-hours">
        <h2 class="h2" id="owt-hours">{t('owt.hours')}</h2>
        {peak ? (
          <>
            <div class="rep-bars" role="img" aria-label={t('owt.hoursAria', { hour: peak.hour, n: peak.count })} dir="ltr">
              {r.checkIns.byHour.map((count, hour) => (
                <span class="rep-bar" key={hour} style={{ height: `${Math.max(count > 0 ? 6 : 0, Math.round((count / maxCount) * 100))}%` }} />
              ))}
            </div>
            <div class="rep-axis cap num" aria-hidden="true" dir="ltr">
              <span>0</span>
              <span>6</span>
              <span>12</span>
              <span>18</span>
            </div>
          </>
        ) : (
          <p class="sub" data-testid="today-hours-empty">{t('owt.hoursEmpty')}</p>
        )}
      </section>

      {r.attention.length > 0 ? (
        <section class="panel" aria-labelledby="owt-attn" data-testid="today-attention">
          <h2 class="h2" id="owt-attn">{t('owt.attention')}</h2>
          <ul class="rep-attn">
            {r.attention.map((a) => (
              <li key={a.id} class="rep-alert">
                <span class="rep-ic" aria-hidden="true"><Icon name={alertIcon(a.kind)} /></span>
                <div class="grow">
                  <div class="rep-alert-title">{alertTitle(t, a.kind, a.amount)}</div>
                  <div class="cap">
                    <AlertDetail lang={lang} alert={a} />
                  </div>
                </div>
              </li>
            ))}
          </ul>
          <a class="btn" href={pathOf(alertsRoute)} data-testid="today-alerts-link" onClick={(event) => { linkHandler(alertsRoute)(event); }}>
            {t('owt.seeAll')}
          </a>
        </section>
      ) : null}
    </section>
  );
}

