import type { Ref } from 'preact';
import { StateBlock } from '../ui/states';
import { Icon } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { CustomerFilter, CustomerSummary } from '../desksync/customers';
import { formatMoney } from './format';
import { statusChip } from './memberText';
import { MemberPanelView, type MemberPanelProps } from './MemberPanelView';
import { LoadingBlock, PageError } from './StateViews';

export interface MembersData {
  rows: CustomerSummary[];
  counts: Record<CustomerFilter, number>;
  /** Everyone, whatever the search says. */
  total: number;
}

export type PanelState = { kind: 'none' } | { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; props: MemberPanelProps };

export interface MembersViewProps {
  list: { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; data: MembersData };
  panel: PanelState;
  query: string;
  filter: CustomerFilter;
  selectedId: string | null;
  readOnly: boolean;
  searchRef: Ref<HTMLInputElement>;
  onQuery: (query: string) => void;
  onFilter: (filter: CustomerFilter) => void;
  onSelect: (customerId: string) => void;
  onNew: () => void;
  onRetryList: () => void;
  onRetryPanel: () => void;
}

const TABS: { filter: CustomerFilter; label: MessageKey }[] = [
  { filter: 'all', label: 'dk.members.tab.all' },
  { filter: 'active', label: 'dk.members.tab.active' },
  { filter: 'expiring', label: 'dk.members.tab.expiring' },
  { filter: 'expired', label: 'dk.members.tab.expired' },
  { filter: 'debt', label: 'dk.members.tab.debt' },
];

/** Board 4: the member list (search, tabs, table) beside the member panel. */
export function MembersView(props: MembersViewProps) {
  const { t, lang } = useI18n();
  const { list, panel, query, filter, selectedId, readOnly, searchRef } = props;
  const data = list.kind === 'ready' ? list.data : null;
  const searching = query.trim() !== '';

  let body;
  if (list.kind === 'loading') body = <LoadingBlock />;
  else if (list.kind === 'error') body = <PageError onRetry={props.onRetryList} />;
  else if (list.data.total === 0 && !searching) {
    body = (
      <StateBlock icon="members" title={t('dk.members.empty.title')}>
        <p class="sub">{t('dk.members.empty.body')}</p>
        <button type="button" class="btn pri" disabled={readOnly} onClick={props.onNew}>
          {t('dk.members.new')} <kbd>F3</kbd>
        </button>
      </StateBlock>
    );
  } else if (list.data.rows.length === 0) {
    body = (
      <StateBlock icon="search" title={t(searching ? 'dk.members.noMatch' : 'dk.members.noneHere')}>
        <p class="sub">{t(searching ? 'dk.members.noMatchBody' : 'dk.members.noneHereBody')}</p>
      </StateBlock>
    );
  } else {
    body = (
      <div class="dk-tablebox">
        <table class="dk-table">
          <thead>
            <tr>
              <th scope="col">{t('dk.members.col.member')}</th>
              <th scope="col">{t('dk.members.col.package')}</th>
              <th scope="col">{t('dk.members.col.status')}</th>
              <th scope="col" class="end">
                {t('dk.members.col.debt')}
              </th>
            </tr>
          </thead>
          <tbody>
            {list.data.rows.map((row) => {
              const chip = statusChip(row.subscription?.view ?? null);
              const on = row.id === selectedId;
              return (
                <tr key={row.id} class={on ? 'on' : ''}>
                  <th scope="row">
                    <button type="button" class="dk-name-btn" aria-current={on ? 'true' : undefined} onClick={() => { props.onSelect(row.id); }}>
                      <b class="dk-ell" dir="auto" title={row.name}>
                        {row.name}
                      </b>
                      <span class="dk-code-s" dir="ltr">
                        {row.barcode}
                      </span>
                    </button>
                  </th>
                  <td>
                    <span class="dk-ell" dir="auto" title={row.subscription?.name}>
                      {row.subscription?.name ?? '—'}
                    </span>
                  </td>
                  <td>
                    {row.archived ? <span class="badge">{t('dk.mp.archived')}</span> : <span class={`badge ${chip.tone}`}>{t(chip.key)}</span>}
                  </td>
                  <td class="end">{row.debt > 0 ? <b class="debt-n">{formatMoney(lang, row.debt)}</b> : <span class="dk-quiet">—</span>}</td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  }

  return (
    <div class="dk-members">
      <section class="dk-list-col" aria-labelledby="dk-members-h">
        <div class="dk-pagehead">
          <h1 id="dk-members-h" class="dk-title">
            {t('dk.members.title')} {data === null ? null : <span class="acc num">{data.total}</span>}
          </h1>
          <button type="button" class="btn pri dk-act" disabled={readOnly} onClick={props.onNew}>
            {t('dk.members.new')} <kbd>F3</kbd>
          </button>
        </div>
        <div class="dk-search wide">
          <Icon name="search" />
          <input ref={searchRef} type="search" dir="auto" autoComplete="off" aria-label={t('dk.members.search')} placeholder={t('dk.members.searchPlaceholder')} value={query} onInput={(e) => { props.onQuery(e.currentTarget.value); }} />
          {searching && data !== null ? <span class="dk-count" role="status">{t('dk.members.results', { n: data.counts.all })}</span> : null}
        </div>
        <div class="dk-tabs-s" role="group" aria-label={t('dk.members.filter')}>
          {TABS.map((item) => (
            <button key={item.filter} type="button" aria-pressed={filter === item.filter} class={filter === item.filter ? 'on' : ''} onClick={() => { props.onFilter(item.filter); }}>
              {t(item.label)} {data === null ? null : <span class="num">{data.counts[item.filter]}</span>}
            </button>
          ))}
        </div>
        {body}
      </section>
      {panel.kind === 'none' ? null : panel.kind === 'loading' ? (
        <div class="dk-panel">
          <LoadingBlock />
        </div>
      ) : panel.kind === 'error' ? (
        <div class="dk-panel">
          <PageError onRetry={props.onRetryPanel} />
        </div>
      ) : (
        <MemberPanelView {...panel.props} />
      )}
    </div>
  );
}
