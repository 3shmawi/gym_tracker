import { StateBlock } from '../ui/states';
import { useI18n } from '../i18n';
import type { TodayStats } from '../desksync/customers';
import type { TodayCheckIn } from '../desksync/checkin';
import { DELETED_CUSTOMER_NAME } from '../desksync/customers';
import { timeOf } from './format';
import { initialOf, resultChip } from './memberText';
import { AppCheckInMark } from './AppCheckInMark';

export interface TodayData {
  stats: TodayStats;
  /** Newest first. */
  recent: TodayCheckIn[];
  /** Member requests waiting for an answer. */
  requests: number;
}

export interface TodayViewProps {
  data: TodayData;
  readOnly: boolean;
  onNew: () => void;
  onCheckIn: () => void;
  /** Opens the Follow-up page (the owner's PIN is asked first for staff without `remind`). */
  onFollowup: () => void;
  /** Opens the Requests page (the owner's PIN is asked first for staff without `requests`). */
  onRequests: () => void;
  onOpenMember: (customerId: string) => void;
}

const R = 66;
const CIRC = 2 * Math.PI * R;
const SEGMENTS = [
  { key: 'active', label: 'dk.today.subs.active', tone: 'ok' },
  { key: 'frozen', label: 'dk.today.subs.frozen', tone: 'keep' },
  { key: 'expired', label: 'dk.today.subs.expired', tone: 'err' },
  { key: 'no_sessions', label: 'dk.today.subs.noSessions', tone: 'warn' },
] as const;

/** Board "Main": the numbers, the latest check-ins, the subscriptions card. Income, packages and alerts come in later versions. */
export function TodayView({ data, readOnly, onNew, onCheckIn, onFollowup, onRequests, onOpenMember }: TodayViewProps) {
  const { t } = useI18n();
  const { stats, recent } = data;

  if (stats.members === 0) {
    return (
      <div class="dk-today">
        <h1 class="dk-title">{t('dk.today.title')}</h1>
        <StateBlock icon="members" title={t('dk.today.empty.title')}>
          <p class="sub">{t('dk.today.empty.body')}</p>
          <button type="button" class="btn pri" disabled={readOnly} onClick={onNew}>
            {t('dk.today.newMember')} <kbd>F3</kbd>
          </button>
        </StateBlock>
      </div>
    );
  }

  let offset = 0;
  const arcs = SEGMENTS.map((seg) => {
    const length = stats.subs.all === 0 ? 0 : (CIRC * stats.subs[seg.key]) / stats.subs.all;
    const arc = { ...seg, length, offset };
    offset += length;
    return arc;
  });
  const summary = t('dk.today.subs.summary', { all: stats.subs.all, active: stats.subs.active, frozen: stats.subs.frozen, expired: stats.subs.expired, none: stats.subs.no_sessions });

  return (
    <div class="dk-today">
      <div class="dk-pagehead">
        <div>
          <h1 class="dk-title">{t('dk.today.title')}</h1>
          <p class="dk-lead">{t('dk.today.lead', { n: stats.checkedIn })}</p>
        </div>
        <div class="dk-head-acts">
          <button type="button" class="btn dk-act" disabled={readOnly} onClick={onNew}>
            {t('dk.today.newMember')} <kbd>F3</kbd>
          </button>
          <button type="button" class="btn pri dk-act" onClick={onCheckIn}>
            {t('dk.today.checkIn')} <kbd>F2</kbd>
          </button>
        </div>
      </div>

      <section class="dk-kpis" aria-label={t('dk.today.numbers')}>
        <div class="dk-kpi">
          <div class="k">{t('dk.today.kpi.attendance')}</div>
          <div class="v num">{stats.checkedIn}</div>
        </div>
        <div class="dk-kpi">
          <div class="k">{t('dk.today.kpi.active')}</div>
          <div class="v num">{stats.active}</div>
        </div>
        <div class="dk-kpi ink">
          <div class="k">{t('dk.today.kpi.expiring')}</div>
          <div class="v num">{stats.expiringWeek}</div>
          <div class="dk-kpi-foot">
            <span class="num" data-testid="dk-expiring-contacted">
              {t('dk.today.kpi.contacted', { n: stats.expiringContacted })}
            </span>
            <button type="button" class="dk-link" onClick={onFollowup}>
              {t('dk.today.kpi.open')}
            </button>
          </div>
          <div class="dk-kpi-foot">
            <span class="num" data-testid="dk-inactive-count">
              {t('dk.today.kpi.inactive', { n: stats.inactiveCount })}
            </span>
          </div>
        </div>
      </section>

      <section class="dk-card-s dk-req-tile" aria-labelledby="dk-req-h" data-testid="dk-requests-tile">
        <div>
          <h2 id="dk-req-h" class="h2">
            {t('dk.today.req.title')}
          </h2>
          <p class="sub num" data-testid="dk-requests-count">
            {data.requests === 0 ? t('dk.today.req.none') : t('dk.today.req.count', { n: data.requests })}
          </p>
        </div>
        <button type="button" class="dk-link" onClick={onRequests}>
          {t('dk.today.req.open')}
        </button>
      </section>

      <div class="dk-split">
        <section class="dk-card-s dk-grow2" aria-labelledby="dk-recent-h">
          <div class="dk-card-head">
            <h2 id="dk-recent-h" class="h2">
              {t('dk.today.recent')}
            </h2>
            <button type="button" class="dk-link" onClick={onCheckIn}>
              {t('dk.today.allCheckIns')}
            </button>
          </div>
          {recent.length === 0 ? (
            <p class="sub dk-empty-line">{t('dk.today.noCheckIns')}</p>
          ) : (
            <ul class="dk-rows">
              {recent.map((row) => {
                const chip = resultChip(row.result, row.voided);
                const name = row.anonymized || row.name === DELETED_CUSTOMER_NAME ? t('dk.deletedMember') : row.name;
                return (
                  <li key={row.id}>
                    <button type="button" class="dk-row" onClick={() => { onOpenMember(row.customerId); }}>
                      <span class="dk-ini" aria-hidden="true">
                        {initialOf(name)}
                      </span>
                      <span class="dk-row-main">
                        <b class="dk-ell" dir="auto" title={name}>
                          {name}
                        </b>
                        <span class="dk-code-s" dir="ltr">
                          {row.barcode}
                        </span>
                        <AppCheckInMark row={row} />
                      </span>
                      <span class={`badge ${chip.tone}`}>{t(chip.key)}</span>
                      <TimeText ms={row.at} />
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </section>

        <aside class="dk-card-s dk-side" aria-labelledby="dk-subs-h">
          <div class="dk-card-head">
            <h2 id="dk-subs-h" class="h2">
              {t('dk.today.subs')}
            </h2>
            <span class="badge ok">{t('dk.today.live')}</span>
          </div>
          <div class="dk-donut">
            <svg role="img" aria-label={summary} width="170" height="170" viewBox="0 0 170 170">
              <circle class="track" cx="85" cy="85" r={R} fill="none" stroke-width="18" />
              {arcs
                .filter((arc) => arc.length > 0)
                .map((arc) => (
                  <circle key={arc.key} class={`seg ${arc.tone}`} cx="85" cy="85" r={R} fill="none" stroke-width="18" stroke-dasharray={`${arc.length} ${CIRC}`} stroke-dashoffset={-arc.offset} transform="rotate(-90 85 85)" />
                ))}
              <text x="85" y="86" text-anchor="middle" class="big">
                {stats.subs.all}
              </text>
              <text x="85" y="110" text-anchor="middle" class="small">
                {t('dk.today.subs.unit')}
              </text>
            </svg>
          </div>
          <ul class="dk-legend">
            {SEGMENTS.map((seg) => (
              <li key={seg.key}>
                <span class={`sw ${seg.tone}`} aria-hidden="true" />
                {t(seg.label)}
                <b class="num">{stats.subs[seg.key]}</b>
              </li>
            ))}
          </ul>
        </aside>
      </div>
    </div>
  );
}

function TimeText({ ms }: { readonly ms: number }) {
  const { lang } = useI18n();
  return <span class="dk-time num">{timeOf(lang, ms)}</span>;
}

