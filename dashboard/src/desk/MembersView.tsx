import type { Ref } from 'preact';
import { useEffect, useRef } from 'preact/hooks';
import { StateBlock } from '../ui/states';
import { Icon } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { CustomerFilter, CustomerSummary } from '../desksync/customers';
import { Money } from './Money';
import { statusChip } from './memberText';
import { MemberPanelView, type MemberPanelProps } from './MemberPanelView';
import { PhotoAvatar } from './PhotoAvatar';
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
  /** Ids ticked for batch card printing. */
  checked: readonly string[];
  searchRef: Ref<HTMLInputElement>;
  onQuery: (query: string) => void;
  onFilter: (filter: CustomerFilter) => void;
  onSelect: (customerId: string) => void;
  onNew: () => void;
  onToggle: (customerId: string) => void;
  onToggleAll: () => void;
  onClearChecked: () => void;
  onPrintChecked: () => void;
  onRetryList: () => void;
  onRetryPanel: () => void;
}

/** The select-all box of the table head: ticked when every row is, half-ticked when some are. */
function SelectAll({ rows, checked, onToggleAll }: { readonly rows: readonly CustomerSummary[]; readonly checked: readonly string[]; readonly onToggleAll: () => void }) {
  const { t } = useI18n();
  const box = useRef<HTMLInputElement>(null);
  const count = rows.filter((row) => checked.includes(row.id)).length;
  const all = rows.length > 0 && count === rows.length;
  useEffect(() => {
    if (box.current !== null) box.current.indeterminate = count > 0 && !all;
  }, [count, all]);
  return <input ref={box} type="checkbox" class="dk-row-check" aria-label={t('dk.members.selectAll')} checked={all} onChange={onToggleAll} />;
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
        <button type="button" class="btn pri" data-guide-target="new-member" disabled={readOnly} onClick={props.onNew}>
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
        <table class="dk-table sel">
          <thead>
            <tr>
              <td class="dk-sel">
                <SelectAll rows={list.data.rows} checked={props.checked} onToggleAll={props.onToggleAll} />
              </td>
              <th scope="col">{t('dk.members.col.member')}</th>
              <th scope="col">{t('dk.members.col.package')}</th>
              <th scope="col">{t('dk.members.col.status')}</th>
              <th scope="col">{t('dk.members.col.debt')}</th>
            </tr>
          </thead>
          <tbody>
            {list.data.rows.map((row) => {
              const chip = statusChip(row.subscription?.view ?? null);
              const on = row.id === selectedId;
              return (
                <tr key={row.id} class={on ? 'on' : ''}>
                  <td class="dk-sel">
                    <input type="checkbox" class="dk-row-check" aria-label={t('dk.members.select', { name: row.name })} checked={props.checked.includes(row.id)} onChange={() => { props.onToggle(row.id); }} />
                  </td>
                  <th scope="row">
                    <button type="button" class="dk-name-btn ph" aria-current={on ? 'true' : undefined} onClick={() => { props.onSelect(row.id); }}>
                      <PhotoAvatar photoId={row.photoId} name={row.name} className="dk-ini sm" />
                      <span class="dk-row-main">
                        <b class="dk-ell" title={row.name}>
                          <bdi>{row.name}</bdi>
                        </b>
                        <span class="dk-code-s" dir="ltr">
                          {row.barcode}
                        </span>
                      </span>
                    </button>
                  </th>
                  <td>
                    <span class="dk-ell" title={row.subscription?.name}>
                      <bdi>{row.subscription?.name ?? '—'}</bdi>
                    </span>
                  </td>
                  <td>
                    {row.archived ? <span class="badge">{t('dk.mp.archived')}</span> : <span class={`badge ${chip.tone}`}>{t(chip.key)}</span>}
                  </td>
                  <td>{row.debt > 0 ? <b class="debt-n"><Money lang={lang} piastres={row.debt} /></b> : <span class="dk-quiet">—</span>}</td>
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
          <button type="button" class="btn pri dk-act" data-guide-target="new-member" disabled={readOnly} onClick={props.onNew}>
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
        {props.checked.length === 0 ? null : (
          <div class="dk-selbar">
            <span role="status">{t(Math.ceil(props.checked.length / 8) === 1 ? 'dk.members.selectedOne' : 'dk.members.selected', { n: props.checked.length, m: Math.ceil(props.checked.length / 8) })}</span>
            <button type="button" class="btn sm pri" onClick={props.onPrintChecked}>
              {t('dk.members.printN', { n: props.checked.length })}
            </button>
            <button type="button" class="btn sm" onClick={props.onClearChecked}>
              {t('dk.members.clearSelection')}
            </button>
          </div>
        )}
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
