import { linkHandler, pathOf, type Route } from '../app/router';
import { shortDay } from '../desk/format';
import { useI18n } from '../i18n';
import type { WeeklySummary } from './api';
import { pctText } from './alertText';
import { Money } from '../desk/Money';

// "Last week" on the owner's Today page (docs/designs/retention_insights.md K8): the
// weekly summary the server made on Saturday morning. Numbers only, no names. The
// page hides the card when there is no summary from the last 14 days.

export function LastWeekCard({ gymId, summary }: { readonly gymId: string; readonly summary: WeeklySummary }) {
  const { t, lang } = useI18n();
  const moneyRoute: Route = { name: 'money', gymId, from: summary.weekStart, to: summary.weekEnd };
  const stoppedRoute: Route = { name: 'followup', gymId, list: 'inactive' };
  const change = summary.changePct;
  return (
    <section class="panel" aria-labelledby="owt-lw" data-testid="today-lastweek">
      <h2 class="h2" id="owt-lw">{t('owt.lw.title')}</h2>
      <p class="cap" data-testid="lastweek-range">
        {shortDay(lang, summary.weekStart)} – {shortDay(lang, summary.weekEnd)}
      </p>
      <div class="rep-cash-n" data-testid="lastweek-money"><Money lang={lang} piastres={summary.moneyIn} /></div>
      <p class="cap">{t('owt.lw.moneyIn')}</p>
      <p class={`cap rep-delta${change !== null && change > 0 ? ' up' : ''}`} data-testid="lastweek-change">
        {change === null ? t('owt.lw.noPrev') : t('owt.lw.vs', { pct: pctText(change) })}
      </p>
      <div class="rep-kpis">
        <div class="rep-kpi" data-testid="lastweek-net">
          <span class="rep-kpi-label">{t('owt.lw.net')}</span>
          <b class="rep-kpi-n"><Money lang={lang} piastres={summary.net} /></b>
        </div>
        <div class="rep-kpi" data-testid="lastweek-new">
          <span class="rep-kpi-label">{t('owt.lw.new')}</span>
          <b class="rep-kpi-n num">{summary.newSubs}</b>
        </div>
        <div class="rep-kpi" data-testid="lastweek-renewals">
          <span class="rep-kpi-label">{t('owt.lw.renewals')}</span>
          <b class="rep-kpi-n num">{summary.renewals}</b>
        </div>
        <div class="rep-kpi" data-testid="lastweek-inactive">
          <span class="rep-kpi-label">{t('owt.lw.inactive')}</span>
          <b class="rep-kpi-n num">{summary.inactive}</b>
          <a href={pathOf(stoppedRoute)} data-testid="lastweek-inactive-link" onClick={linkHandler(stoppedRoute)}>
            {t('owt.lw.seeInactive')}
          </a>
        </div>
        <div class="rep-kpi" data-testid="lastweek-flagged">
          <span class="rep-kpi-label">{t('owt.lw.flagged')}</span>
          <b class="rep-kpi-n num">{summary.flagged}</b>
        </div>
      </div>
      <a class="btn" href={pathOf(moneyRoute)} data-testid="lastweek-money-link" onClick={linkHandler(moneyRoute)}>
        {t('owt.lw.seeMoney')}
      </a>
    </section>
  );
}
