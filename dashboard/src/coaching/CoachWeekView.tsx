import { linkHandler, pathOf, type Route } from '../app/router';
import { useI18n, type MessageKey } from '../i18n';
import { formatDate } from '../ui/memberText';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { CoachClient } from './coaching';
import type { CheckinState, WeekCheckin } from './checkins';
import { calendarDate, weekdayName } from './checkinsText';
import { weekdayOf } from './checkins';
import { daysBetween, type FeesSummary } from './fees';
import { dateText, dueText } from './feesText';
import { formatMoney } from './money';
import { weekSummary } from './week';
import { clientWaLink } from './waLink';
import type { Load } from './ClientsView';

export interface CoachWeekViewProps {
  readonly gymId: string;
  readonly now: Date;
  readonly clients: Load<readonly CoachClient[]>;
  /** This week's check-in state of every active client (C2b). Absent: no check-in section. */
  readonly checkins?: Load<readonly WeekCheckin[]> | undefined;
  /** The fees summary (C4a2): the "Due to renew" section. Absent: no section. */
  readonly renewals?: Load<FeesSummary> | undefined;
  readonly onRetry: () => void;
  readonly onRetryCheckins?: (() => void) | undefined;
}

const STATE_LABEL: Readonly<Record<CheckinState, MessageKey>> = {
  submitted: 'coach.ci.count.submitted',
  open: 'coach.ci.count.open',
  not_yet: 'coach.ci.count.notYet',
  missed: 'coach.ci.count.missed',
};
const STATE_ORDER: readonly CheckinState[] = ['submitted', 'open', 'not_yet', 'missed'];
const STATE_BADGE: Readonly<Record<CheckinState, string>> = { submitted: 'ok', open: 'warn', not_yet: '', missed: 'err' };

/** Counts of submitted / waiting / not yet / missed, and one row per client; a submitted row opens the client's Check-ins tab at that week. */
function Checkins({ gymId, clients, checkins, onRetry }: { readonly gymId: string; readonly clients: readonly CoachClient[]; readonly checkins: Load<readonly WeekCheckin[]>; readonly onRetry: () => void }) {
  const { t, lang } = useI18n();
  if (checkins.state === 'loading') return <LoadingView />;
  if (checkins.state === 'failed') {
    return (
      <div class="banner err" role="alert" data-testid="coach-checkins-failed">
        <Icon name="alert" />
        <span>{t('coach.ci.loadFailed')}</span>
        <button type="button" class="btn sm" onClick={onRetry}>{t('state.retry')}</button>
      </div>
    );
  }
  const names = new Map(clients.map((c) => [c.membershipId, c.name]));
  const rows = checkins.value.filter((r) => names.has(r.membershipId)).sort((a, b) => STATE_ORDER.indexOf(a.state) - STATE_ORDER.indexOf(b.state) || (a.unseen === b.unseen ? 0 : a.unseen ? -1 : 1) || (names.get(a.membershipId) ?? '').localeCompare(names.get(b.membershipId) ?? ''));
  const count = (state: CheckinState) => rows.filter((r) => r.state === state).length;
  return (
    <section class="stack-sm" aria-labelledby="coach-checkins" data-testid="coach-checkins">
      <h2 class="h2" id="coach-checkins">{t('coach.ci.title')}</h2>
      <div class="row-stats" role="group" aria-label={t('coach.ci.counts')}>
        {STATE_ORDER.map((state) => (
          <div class="stat" key={state} data-testid={`coach-ci-count-${state}`}>
            <b>{count(state)}</b>
            <span class="cap">{t(STATE_LABEL[state])}</span>
          </div>
        ))}
      </div>
      <ul class="mcards" aria-label={t('coach.ci.list')} data-testid="coach-checkin-rows">
        {rows.map((row) => {
          const name = names.get(row.membershipId) ?? '';
          const route: Route = { name: 'member', gymId, memberId: row.membershipId, tab: 'checkins', week: row.weekStart };
          const day = weekdayOf(row.due);
          return (
            <li class="panel who ci-row" key={row.membershipId} data-testid="coach-checkin-row" data-state={row.state}>
              <span class="meta grow stack-xs">
                {row.state === 'submitted' ? (
                  <a class="plain" href={pathOf(route)} aria-label={t('coach.ci.open', { name })} onClick={linkHandler(route)}><b>{name}</b></a>
                ) : (
                  <b>{name}</b>
                )}
                {row.state === 'open' || row.state === 'not_yet' ? <span class="cap">{t('coach.ci.dueOn', { day: day === null ? calendarDate(lang, row.due) : weekdayName(lang, day) })}</span> : null}
              </span>
              <span class="row-icon">
                {row.unseen ? <span class="badge keep" data-testid="coach-ci-new"><span class="dot-mark" aria-hidden="true" />{t('coach.ci.new')}</span> : null}
                <span class={`badge ${STATE_BADGE[row.state]}`.trim()}>{t(STATE_LABEL[row.state])}</span>
              </span>
            </li>
          );
        })}
      </ul>
    </section>
  );
}

/** Clients who are due or due soon, oldest "paid until" first, each a link to their Payments tab; and this month's total. */
function Renewals({ gymId, clients, renewals, onRetry }: { readonly gymId: string; readonly clients: readonly CoachClient[]; readonly renewals: Load<FeesSummary>; readonly onRetry: () => void }) {
  const { t, lang } = useI18n();
  if (renewals.state === 'loading') return <LoadingView />;
  if (renewals.state === 'failed') {
    return (
      <div class="banner err" role="alert" data-testid="coach-due-failed">
        <Icon name="alert" />
        <span>{t('fees.due.failed')}</span>
        <button type="button" class="btn sm" onClick={onRetry}>{t('state.retry')}</button>
      </div>
    );
  }
  const { today, monthTotal } = renewals.value;
  const names = new Map(clients.map((c) => [c.membershipId, c.name]));
  const rows = [...renewals.value.clients]
    .flatMap(([id, fee]) => (names.has(id) && (fee.state === 'due' || fee.state === 'due_soon') && fee.paidUntil !== null ? [{ id, name: names.get(id) ?? '', state: fee.state, until: fee.paidUntil }] : []))
    .sort((a, b) => daysBetween(b.until, a.until) || a.name.localeCompare(b.name));
  return (
    <section class="stack-sm" aria-labelledby="coach-due" data-testid="coach-due">
      <h2 class="h2" id="coach-due">{t('fees.due.title')}</h2>
      {rows.length === 0 ? (
        <div class="banner ok" data-testid="coach-due-none">{t('fees.due.none')}</div>
      ) : (
        <ul class="mcards" data-testid="coach-due-rows">
          {rows.map((row) => {
            const route: Route = { name: 'member', gymId, memberId: row.id, tab: 'payments' };
            return (
              <li class="panel who ci-row due-row" key={row.id} data-testid="coach-due-row" data-state={row.state}>
                <span class="meta grow stack-xs">
                  <a class="plain" href={pathOf(route)} aria-label={t('fees.due.open', { name: row.name })} onClick={linkHandler(route)}><b>{row.name}</b></a>
                  <span class="cap">{t('fees.paidUntil', { date: dateText(lang, row.until) })}</span>
                </span>
                <span class={`badge ${row.state === 'due' ? 'err' : 'warn'}`} data-testid="coach-due-text">{dueText(t, row.until, today)}</span>
              </li>
            );
          })}
        </ul>
      )}
      <p class="cap" data-testid="coach-due-month">{t('fees.due.month', { amount: formatMoney(lang, monthTotal) })}</p>
    </section>
  );
}

function Row({ client, gymId }: { readonly client: CoachClient; readonly gymId: string }) {
  const { t, lang } = useI18n();
  const route: Route = { name: 'member', gymId, memberId: client.membershipId };
  const wa = clientWaLink(client.phone);
  return (
    <li class="panel who ci-row" data-testid="coach-missed-row">
      <span class="meta grow stack-xs">
        <a class="plain" href={pathOf(route)} aria-label={t('coach.list.open', { name: client.name })} onClick={linkHandler(route)}>
          <b>{client.name}</b>
        </a>
        <span class="cap">{client.lastWorkoutAt ? t('coach.list.last', { date: formatDate(lang, client.lastWorkoutAt) }) : t('coach.list.never')}</span>
      </span>
      {wa ? (
        <a class="btn" href={wa} target="_blank" rel="noopener noreferrer" aria-label={t('coach.week.whatsapp', { name: client.name })} data-testid="coach-wa">
          {t('coach.phone.whatsapp')}
        </a>
      ) : null}
    </li>
  );
}

/** "3 of 5 clients trained this week" and the ones who didn't, longest ago first. */
export function CoachWeekView({ gymId, now, clients, checkins, renewals, onRetry, onRetryCheckins }: CoachWeekViewProps) {
  const { t } = useI18n();
  if (clients.state === 'loading') return <LoadingView />;
  if (clients.state === 'failed') return <ErrorView failure={clients.failure} onRetry={onRetry} />;
  const week = weekSummary(clients.value, now);
  if (week.total === 0) {
    return (
      <div class="panel" data-testid="coach-week-empty">
        <StateBlock icon="members" title={t('coach.list.empty')}>
          <p class="sub">{t('coach.clients.sub')}</p>
        </StateBlock>
      </div>
    );
  }
  return (
    <>
      {renewals ? <Renewals gymId={gymId} clients={clients.value} renewals={renewals} onRetry={onRetry} /> : null}
      {checkins ? <Checkins gymId={gymId} clients={clients.value} checkins={checkins} onRetry={onRetryCheckins ?? onRetry} /> : null}
      <p class="sub" data-testid="coach-week-header">{t('coach.week.header', { done: week.trained, total: week.total })}</p>
      <section class="stack-sm" aria-labelledby="coach-missed">
        <h2 class="h2" id="coach-missed">{t('coach.week.missed')}</h2>
        {week.missed.length === 0 ? (
          <div class="banner ok" data-testid="coach-week-all">{t('coach.week.none')}</div>
        ) : (
          <ul class="mcards" data-testid="coach-missed">
            {week.missed.map((client) => (
              <Row key={client.membershipId} client={client} gymId={gymId} />
            ))}
          </ul>
        )}
      </section>
    </>
  );
}
