import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { ACTIVITY_GROUPS, KIND_GROUPS, type ActivityCursor, type ActivityGroup, type ActivityQuery, type ActivityRepository, type ActivityRow } from '../activity/activity';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import type { MembersRepository } from '../members/members';
import { activitySentence, activityWhen, actorText } from '../ui/activityText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { useMembersList } from './useMembersList';

// The owner's Activity page (migration 0031): who changed what, newest first.
// The log holds ids and counts; names come from the members list loaded here.

interface Filters {
  readonly person: string;
  readonly group: ActivityGroup | '';
  readonly member: string;
  readonly from: string;
  readonly to: string;
}

const NO_FILTERS: Filters = { person: '', group: '', member: '', from: '', to: '' };
const GROUP_KEYS: Readonly<Record<ActivityGroup, MessageKey>> = {
  members: 'activity.groupMembers',
  staff: 'activity.groupStaff',
  plans: 'activity.groupPlans',
  templates: 'activity.groupTemplates',
  exercises: 'activity.groupExercises',
  invites: 'activity.groupInvites',
  settings: 'activity.groupSettings',
  desk: 'activity.groupDesk',
  body: 'activity.groupBody',
};

type Page =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'missing' }
  | { readonly state: 'ready'; readonly rows: readonly ActivityRow[]; readonly next: ActivityCursor | null; readonly busy: boolean; readonly moreFailed: boolean };

/** A day from a date input, as the start or the end of that local day. */
function dayBound(value: string, end: boolean): Date | undefined {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return undefined;
  const date = end ? new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]), 23, 59, 59, 999) : new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
  return Number.isNaN(date.getTime()) ? undefined : date;
}

function queryOf(filters: Filters): ActivityQuery {
  const from = dayBound(filters.from, false);
  const to = dayBound(filters.to, true);
  return {
    ...(filters.person ? { actor: filters.person } : {}),
    ...(filters.member ? { target: filters.member } : {}),
    ...(filters.group ? { kinds: KIND_GROUPS[filters.group] } : {}),
    ...(from ? { from } : {}),
    ...(to ? { to } : {}),
  };
}

export function ActivityPage({ gym, activity, members, online }: { readonly gym: ManagedGym; readonly activity: ActivityRepository; readonly members: MembersRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const list = useMembersList(members, gym.id);
  const [filters, setFilters] = useState<Filters>(NO_FILTERS);
  const [page, setPage] = useState<Page>({ state: 'loading' });
  const token = useRef(0);
  // For the background refresh: the newest page is swapped only while "Show more" was not used.
  const pageRef = useRef(page);
  pageRef.current = page;
  const pagedMore = useRef(false);
  const filtersRef = useRef(filters);
  filtersRef.current = filters;

  const load = useCallback(
    async (next: Filters) => {
      const mine = ++token.current;
      pagedMore.current = false;
      setPage({ state: 'loading' });
      const result = await activity.page(gym.id, queryOf(next));
      if (mine !== token.current) return;
      if (!result.ok) setPage({ state: 'failed', failure: result.failure });
      else if (result.value === null) setPage({ state: 'missing' });
      else setPage({ state: 'ready', rows: result.value.rows, next: result.value.next, busy: false, moreFailed: false });
    },
    [activity, gym.id],
  );

  useEffect(() => {
    void load(filters);
    return () => {
      token.current++;
    };
  }, [filters, load]);

  useAutoRefresh(
    async () => {
      const current = pageRef.current;
      const paged = () => pagedMore.current;
      if (current.state !== 'ready' || current.busy || paged()) return;
      const mine = ++token.current;
      const [result] = await Promise.all([activity.page(gym.id, queryOf(filtersRef.current)), list.refresh()]);
      if (mine !== token.current || paged()) return;
      if (result.ok && result.value) setPage({ state: 'ready', rows: result.value.rows, next: result.value.next, busy: false, moreFailed: false });
    },
    { gymId: gym.id, kinds: ['workouts', 'members'] },
  );

  const loadMore = async () => {
    if (page.state !== 'ready' || page.next === null || page.busy) return;
    const mine = ++token.current;
    pagedMore.current = true;
    setPage({ ...page, busy: true, moreFailed: false });
    const result = await activity.page(gym.id, { ...queryOf(filters), before: page.next });
    if (mine !== token.current) return;
    if (result.ok && result.value) setPage({ state: 'ready', rows: [...page.rows, ...result.value.rows], next: result.value.next, busy: false, moreFailed: false });
    else setPage({ ...page, busy: false, moreFailed: true });
  };

  const people = list.data.state === 'ready' ? list.data.members : [];
  const names = useMemo(() => new Map(people.map((m) => [m.id, m.name])), [people]);
  const now = useMemo(() => new Date(), [page]);
  const filtered = filters !== NO_FILTERS && (filters.person !== '' || filters.group !== '' || filters.member !== '' || filters.from !== '' || filters.to !== '');
  const change = (patch: Partial<Filters>) => {
    setFilters({ ...filters, ...patch });
  };

  const head = (
    <div class="stack-sm">
      <h1 class="h1">{t('activity.title')}</h1>
      <p class="sub">{t('activity.subtitle')}</p>
    </div>
  );

  if (list.data.state === 'failed') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <ErrorView failure={list.data.failure} onRetry={() => void list.reload()} />
      </section>
    );
  }
  if (list.data.state === 'loading') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <LoadingView />
      </section>
    );
  }

  const staff = people.filter((m) => m.role !== 'trainee');
  const trainees = people.filter((m) => m.role === 'trainee');

  const body = (() => {
    if (page.state === 'loading') return <LoadingView />;
    if (page.state === 'failed') return <ErrorView failure={page.failure} onRetry={() => void load(filters)} />;
    if (page.state === 'missing') {
      return (
        <div class="panel">
          <StateBlock icon="clock" title={t('activity.missingTitle')}>
            <p class="sub">{t('activity.missingBody')}</p>
          </StateBlock>
        </div>
      );
    }
    if (page.rows.length === 0) {
      return (
        <div class="panel">
          {filtered ? (
            <StateBlock icon="search" title={t('activity.noMatchTitle')}>
              <p class="sub">{t('activity.noMatchBody')}</p>
              <button type="button" class="btn" onClick={() => { setFilters(NO_FILTERS); }}>{t('activity.clearFilters')}</button>
            </StateBlock>
          ) : (
            <StateBlock icon="clock" title={t('activity.emptyTitle')}>
              <p class="sub">{t('activity.emptyBody')}</p>
            </StateBlock>
          )}
        </div>
      );
    }
    return (
      <>
        <ol class="gym-list" data-testid="activity-list" aria-label={t('activity.list')}>
          {page.rows.map((row) => (
            <li key={row.id} class="panel" data-testid="activity-row" data-kind={row.kind}>
              <p class="plain-text">
                <b>{actorText(t, row, { names })}</b> {activitySentence(t, lang, row, { names })}
                {' · '}
                <time class="cap" dateTime={row.at.toISOString()}>{activityWhen(t, lang, row.at, now)}</time>
              </p>
            </li>
          ))}
        </ol>
        {page.moreFailed ? <p class="cap" role="alert">{t('activity.moreFailed')}</p> : null}
        {page.next !== null ? (
          <button type="button" class="btn self-start" data-testid="activity-more" disabled={page.busy || !online} onClick={() => void loadMore()}>
            {page.busy ? t('activity.loadingMore') : t('activity.more')}
          </button>
        ) : null}
      </>
    );
  })();

  return (
    <section class="stack" data-gym={gym.id}>
      {head}
      <form class="toolbar" role="search" data-guide-target="activity-filters" aria-label={t('activity.filters')} onSubmit={(event) => { event.preventDefault(); }}>
        <div class="field">
          <label for="act-person">{t('activity.filterPerson')}</label>
          <select id="act-person" class="in" data-testid="activity-filter-person" value={filters.person} onChange={(event) => { change({ person: event.currentTarget.value }); }}>
            <option value="">{t('activity.anyone')}</option>
            {staff.map((m) => (
              <option key={m.id} value={m.id}>{m.name}</option>
            ))}
          </select>
        </div>
        <div class="field">
          <label for="act-kind">{t('activity.filterKind')}</label>
          <select id="act-kind" class="in" data-testid="activity-filter-kind" value={filters.group} onChange={(event) => { change({ group: (ACTIVITY_GROUPS.find((g) => g === event.currentTarget.value) ?? '') }); }}>
            <option value="">{t('activity.anyKind')}</option>
            {ACTIVITY_GROUPS.map((g) => (
              <option key={g} value={g}>{t(GROUP_KEYS[g])}</option>
            ))}
          </select>
        </div>
        <div class="field">
          <label for="act-member">{t('activity.filterMember')}</label>
          <select id="act-member" class="in" data-testid="activity-filter-member" value={filters.member} onChange={(event) => { change({ member: event.currentTarget.value }); }}>
            <option value="">{t('activity.anyMember')}</option>
            {trainees.map((m) => (
              <option key={m.id} value={m.id}>{m.name}</option>
            ))}
          </select>
        </div>
        <div class="field narrow-field">
          <label for="act-from">{t('activity.filterFrom')}</label>
          <input id="act-from" class="in" type="date" data-testid="activity-filter-from" value={filters.from} max={filters.to || undefined} onChange={(event) => { change({ from: event.currentTarget.value }); }} />
        </div>
        <div class="field narrow-field">
          <label for="act-to">{t('activity.filterTo')}</label>
          <input id="act-to" class="in" type="date" data-testid="activity-filter-to" value={filters.to} min={filters.from || undefined} onChange={(event) => { change({ to: event.currentTarget.value }); }} />
        </div>
        {filtered ? <button type="button" class="btn ghost self-end" onClick={() => { setFilters(NO_FILTERS); }}>{t('activity.clearFilters')}</button> : null}
      </form>
      {body}
    </section>
  );
}
