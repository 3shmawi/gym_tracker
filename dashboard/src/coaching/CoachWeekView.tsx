import { linkHandler, pathOf, type Route } from '../app/router';
import { useI18n } from '../i18n';
import { formatDate } from '../ui/memberText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { CoachClient } from './coaching';
import { weekSummary } from './week';
import { clientWaLink } from './waLink';
import type { Load } from './ClientsView';

export interface CoachWeekViewProps {
  readonly gymId: string;
  readonly now: Date;
  readonly clients: Load<readonly CoachClient[]>;
  readonly onRetry: () => void;
}

function Row({ client, gymId }: { readonly client: CoachClient; readonly gymId: string }) {
  const { t, lang } = useI18n();
  const route: Route = { name: 'member', gymId, memberId: client.membershipId };
  const wa = clientWaLink(client.phone);
  return (
    <li class="panel who" data-testid="coach-missed-row">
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
export function CoachWeekView({ gymId, now, clients, onRetry }: CoachWeekViewProps) {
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
