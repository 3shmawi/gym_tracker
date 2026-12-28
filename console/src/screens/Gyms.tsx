// Every gym and coach, searched and filtered in the page (docs/features/owner_console.md).
import { useEffect, useLayoutEffect, useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { FILTERS, filterGyms, renewal, type Filter, type Query } from '../core/search.ts';
import type { GymRow, GymsData } from '../core/shapes.ts';
import { errorText, fill, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Icon } from '../ui/icons.tsx';
import { Banner, Button, ErrorText, useAlive } from '../ui/parts.tsx';
import { Shell, type ShellProps } from '../ui/shell.tsx';

/** What survives opening a gym and coming back. In memory only. */
export interface ListMemory {
  search: string;
  filter: Filter;
  demo: boolean;
  scroll: number;
  data: GymsData | null;
}

export const newListMemory = (): ListMemory => ({ search: '', filter: 'all', demo: false, scroll: 0, data: null });

export function Gyms({ memory, onOpen, onAdd, onGone, ...shell }: ShellProps & { memory: ListMemory; onOpen: (gym: GymRow) => void; onAdd: () => void; onGone: (error: 'no_session' | 'not_found') => void }) {
  const { t } = useI18n();
  const [data, setData] = useState(memory.data);
  const [error, setError] = useState<ErrorKind | null>(null);
  const [loading, setLoading] = useState(false);
  const [query, setQuery] = useState<Query>({ search: memory.search, filter: memory.filter, demo: memory.demo });
  const alive = useAlive();

  async function load() {
    setLoading(true);
    const answer = await call('gyms', {});
    if (!alive()) return;
    setLoading(false);
    if (answer.ok) {
      memory.data = answer.data;
      setData(answer.data);
      setError(null);
    } else if (answer.error === 'no_session' || answer.error === 'not_found') onGone(answer.error);
    else if (answer.error !== 'stale') setError(answer.error);
  }

  useEffect(() => {
    void load();
  }, []);

  // After the title took the focus: back to where the list was left.
  useLayoutEffect(() => {
    window.scrollTo(0, memory.scroll);
  }, []);

  function change(next: Partial<Query>) {
    const changed = { ...query, ...next };
    Object.assign(memory, changed);
    setQuery(changed);
  }

  function open(gym: GymRow) {
    memory.scroll = window.scrollY;
    onOpen(gym);
  }

  const add = (
    <div>
      <Button kind="primary" icon="plus" onClick={onAdd} testid="add-place">
        {t.addPlace}
      </Button>
    </div>
  );
  const shown = data ? filterGyms(data.gyms, query, Date.now()) : [];
  const all = data ? data.gyms.filter((gym) => query.demo || !gym.demo).length : 0;
  const names: Record<Filter, string> = { all: t.filterAll, gym: t.filterGym, coach: t.filterCoach, renews: t.filterRenews, quiet: t.filterQuiet };
  return (
    <Shell {...shell} tab="gyms" busy={loading} onStay={() => void load()} title={t.gymsTitle} sub={t.gymsSub}>
      {data && data.alertsFailing > 0 && (
        <Banner tone="danger" icon="alert" title={t.alertsTitle} testid="alerts-failing">
          {fill(t.alertsBody, { n: data.alertsFailing })}
        </Banner>
      )}
      <ErrorText text={error && errorText(t, error, 'action')} />
      {error && (
        <div>
          <Button onClick={() => void load()} busy={loading} testid="retry">
            {t.retry}
          </Button>
        </div>
      )}
      {data ? (
        data.gyms.length === 0 ? (
          <section class="card" data-testid="gyms-empty">
            <h2>{t.gymsEmptyTitle}</h2>
            <p class="cap">{t.gymsEmptyBody}</p>
            {add}
          </section>
        ) : (
          <>
            {add}
            <label class="field search">
              {t.searchLabel}
              <span class="search-box">
                <Icon name="search" />
                <input
                  type="search"
                  value={query.search}
                  placeholder={t.searchHint}
                  autocomplete="off"
                  spellcheck={false}
                  data-testid="search"
                  onInput={(event) => { change({ search: event.currentTarget.value }); }}
                />
              </span>
            </label>
            <div class="chips" role="group" aria-label={t.filterLabel}>
              {FILTERS.map((filter) => (
                <button key={filter} type="button" class="chip" aria-pressed={query.filter === filter} data-testid={`filter-${filter}`} onClick={() => { change({ filter }); }}>
                  {names[filter]}
                </button>
              ))}
              <button type="button" class="chip chip-apart" aria-pressed={query.demo} data-testid="filter-demo" onClick={() => { change({ demo: !query.demo }); }}>
                {t.filterDemo}
              </button>
            </div>
            <p class="cap" role="status" data-testid="count">
              {fill(t.countOf, { n: shown.length, all })}
            </p>
            {shown.length === 0 ? (
              <p class="cap" data-testid="no-match">
                {t.gymsNoMatch}
              </p>
            ) : (
              <section class="card gyms">
                <Rows gyms={shown} onOpen={open} />
              </section>
            )}
            {data.more && (
              <p class="cap" data-testid="gyms-more">
                {t.gymsMore}
              </p>
            )}
          </>
        )
      ) : (
        !error && (
          <div class="card skeleton" role="status" aria-label={t.loading} data-testid="loading">
            <span />
            <span />
            <span />
            <span />
          </div>
        )
      )}
    </Shell>
  );
}

/** The plan in words; a license this page doesn't know is shown as it is. */
export function Plan({ license }: { license: string | null }) {
  const { t } = useI18n();
  if (license === null) return <>{t.planOpen}</>;
  const words: Record<string, string> = { none: t.planNone, trial: t.planTrial, perpetual: t.planPerpetual };
  return Object.hasOwn(words, license) ? <>{words[license]}</> : <bdi dir="ltr">{license}</bdi>;
}

// The roles are written out because the narrow layout changes `display`, which
// makes some browsers forget that this is a table.
function Rows({ gyms, onOpen }: { gyms: readonly GymRow[]; onOpen: (gym: GymRow) => void }) {
  const { t, day, ago } = useI18n();
  const label = (text: string, always = false) => (
    <span class={always ? 'cell-label shown' : 'cell-label'} aria-hidden="true">
      {text}
    </span>
  );
  return (
    <table class="gyms-table" role="table" aria-label={t.gymsTitle} data-testid="gyms">
      <thead role="rowgroup">
        <tr role="row">
          {[t.colName, t.colType, t.colOwner, t.colPlan, t.colRenewal, t.colMembers, t.colLast].map((name) => (
            <th key={name} role="columnheader" scope="col">
              {name}
            </th>
          ))}
        </tr>
      </thead>
      <tbody role="rowgroup">
        {gyms.map((gym) => {
          const date = renewal(gym);
          return (
            <tr key={gym.id} role="row" data-testid="gym-row">
              <td role="cell" class="cell-name">
                <button type="button" class="link" data-testid="open-gym" onClick={() => { onOpen(gym); }}>
                  <bdi>{gym.name}</bdi>
                </button>
                {gym.demo && <span class="tag tone-info">{t.filterDemo}</span>}
                {gym.ownerPending && gym.owner !== null && <span class="tag tone-warn">{t.inviteWaiting}</span>}
              </td>
              <td role="cell" class="cell-type">
                {gym.kind === 'coach' ? t.kindCoach : t.kindGym}
              </td>
              <td role="cell" class="cell-owner">
                {gym.owner === null ? '—' : <bdi>{gym.owner}</bdi>}
              </td>
              <td role="cell" class="cell-plan">
                <Plan license={gym.license} />
              </td>
              <td role="cell" class="cell-renewal">
                {label(t.colRenewal, true)}
                <bdi class="num">{date === null ? '—' : day(date)}</bdi>
              </td>
              <td role="cell" class="cell-members">
                {label(t.colMembers, true)}
                <bdi class="num">{gym.members}</bdi>
              </td>
              <td role="cell" class="cell-last">
                {label(t.colLast, gym.lastActivity === null)}
                {gym.lastActivity === null ? t.noActivity : <bdi>{ago(gym.lastActivity)}</bdi>}
              </td>
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}
