import { useI18n, type MessageKey } from '../i18n';
import { StateBlock } from '../ui/states';
import { Icon } from '../ui/icons';
import { FOLLOWUP_LISTS, type FollowupList, type FollowupMark, type FollowupResult, type FollowupRow } from '../desksync/followup';
import { waNumber } from '../desksync/whatsapp';
import { ago, formatMoney, shortDay } from './format';
import { LoadingBlock, PageError } from './StateViews';

export type ShowState = 'todo' | 'done' | 'all';

const LIST_LABEL: Record<FollowupList, MessageKey> = { expiring: 'dk.fu.list.expiring', expired: 'dk.fu.list.expired', debt: 'dk.fu.list.debt', inactive: 'dk.fu.list.inactive' };
const SHOWS: { show: ShowState; label: MessageKey }[] = [
  { show: 'todo', label: 'dk.fu.state.todo' },
  { show: 'done', label: 'dk.fu.state.done' },
  { show: 'all', label: 'dk.fu.state.all' },
];

export interface FollowupViewProps {
  state: { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; data: FollowupResult };
  list: FollowupList;
  show: ShowState;
  /** A package name to keep, or null for all. */
  pkg: string | null;
  now: number;
  readOnly: boolean;
  online: boolean;
  /** The highlighted row (keyboard), by customer id. */
  selectedId: string | null;
  onList: (list: FollowupList) => void;
  onShow: (show: ShowState) => void;
  onPkg: (pkg: string | null) => void;
  onSelect: (customerId: string) => void;
  onWhatsapp: (row: FollowupRow) => void;
  onMark: (row: FollowupRow) => void;
  onOpen: (customerId: string) => void;
  onRetry: () => void;
}

/** The rows the filters keep: the state chip (to contact, contacted, all) and the package. */
export function visibleRows(rows: readonly FollowupRow[], show: ShowState, pkg: string | null): FollowupRow[] {
  return rows.filter((r) => (show === 'all' || (show === 'done') === (r.contacted !== null)) && (pkg === null || r.packageName === pkg));
}

/** "Contacted · 2 days ago · Sara · WhatsApp". */
function ContactedCell({ mark, now }: { readonly mark: FollowupMark | null; readonly now: number }) {
  const i18n = useI18n();
  const { t } = i18n;
  if (mark === null) return <span class="dk-quiet">{t('dk.fu.contacted.none')}</span>;
  return (
    <span class="dk-fu-contacted">
      <span class="badge ok">{t('dk.fu.contacted')}</span>
      <span class="cap">
        {ago(i18n, now, mark.createdAt)}
        {mark.staffName === null ? null : (
          <>
            {' · '}
            <bdi>{mark.staffName}</bdi>
          </>
        )}
        {' · '}
        {t(mark.channel === 'whatsapp' ? 'dk.fu.channel.whatsapp' : 'dk.fu.channel.other')}
      </span>
    </span>
  );
}

function WhenText({ list, days }: { readonly list: FollowupList; readonly days: number | null }) {
  const { t } = useI18n();
  if (days === null) return null;
  if (list === 'expiring') return <>{days === 0 ? t('dk.fu.when.today') : days === 1 ? t('dk.fu.when.tomorrow') : t('dk.fu.when.in', { n: days })}</>;
  return <>{days === 1 ? t('dk.fu.when.yesterday') : t('dk.fu.when.ago', { n: days })}</>;
}

/** Board Customer (the dense table with filter chips) for the three follow-up lists. */
export function FollowupView(props: FollowupViewProps) {
  const { t, lang } = useI18n();
  const { state, list, show, pkg, now, readOnly, online } = props;
  const data = state.kind === 'ready' ? state.data : null;
  const rows = data === null ? [] : data.lists[list];
  const packages = [...new Set(rows.map((r) => r.packageName).filter((p): p is string => p !== null))].sort((a, b) => a.localeCompare(b));
  const byPackage = pkg === null ? rows : rows.filter((r) => r.packageName === pkg);
  const shown = visibleRows(rows, show, pkg);
  const todo = byPackage.filter((r) => r.contacted === null).length;
  const countOf = (s: ShowState): number => (s === 'all' ? byPackage.length : byPackage.filter((r) => (s === 'done') === (r.contacted !== null)).length);
  const withDate = list !== 'debt';

  let body;
  if (state.kind === 'loading') body = <LoadingBlock />;
  else if (state.kind === 'error') body = <PageError onRetry={props.onRetry} />;
  else if (rows.length === 0) {
    body = (
      <StateBlock icon="check" title={t(`dk.fu.empty.${list}.title` as MessageKey)}>
        <p class="sub">{t(`dk.fu.empty.${list}.body` as MessageKey)}</p>
      </StateBlock>
    );
  } else if (shown.length === 0) {
    const kind = pkg !== null ? 'pkg' : show === 'todo' ? 'todo' : 'done';
    body = (
      <StateBlock icon="search" title={t(`dk.fu.none.${kind}.title` as MessageKey)}>
        <p class="sub">{t(`dk.fu.none.${kind}.body` as MessageKey)}</p>
      </StateBlock>
    );
  } else {
    body = (
      <div class="dk-tablebox">
        <table class="dk-table fu" aria-label={t('dk.fu.table')}>
          <thead>
            <tr>
              <th scope="col">{t('dk.fu.col.member')}</th>
              <th scope="col">{t('dk.fu.col.package')}</th>
              {withDate ? <th scope="col">{t(list === 'expiring' ? 'dk.fu.col.ends' : list === 'inactive' ? 'dk.fu.col.away' : 'dk.fu.col.ended')}</th> : null}
              <th scope="col" class="end">
                {t('dk.fu.col.debt')}
              </th>
              <th scope="col">{t('dk.fu.col.visit')}</th>
              <th scope="col">{t('dk.fu.col.contacted')}</th>
              <th scope="col">
                <span class="sr-only">{t('dk.fu.col.actions')}</span>
              </th>
            </tr>
          </thead>
          <tbody>
            {shown.map((row) => {
              const name = row.deleted ? t('dk.deletedMember') : row.name;
              const digits = row.deleted ? null : waNumber(row.phone);
              const on = row.customerId === props.selectedId;
              return (
                <tr key={`${row.list}:${row.customerId}`} class={on ? 'on' : ''} aria-current={on ? 'true' : undefined} data-row={row.customerId} onClick={() => { props.onSelect(row.customerId); }}>
                  <th scope="row">
                    <span class="dk-row-main">
                      <b class="dk-ell" dir="auto" title={name}>
                        <bdi>{name}</bdi>
                      </b>
                      <span class="dk-code-s" dir="ltr">
                        {row.deleted ? '' : row.barcode}
                      </span>
                    </span>
                    {row.archived ? <span class="badge">{t('dk.mp.archived')}</span> : null}
                  </th>
                  <td>
                    <span class="dk-ell" dir="auto" title={row.packageName ?? undefined}>
                      <bdi>{row.packageName ?? '—'}</bdi>
                    </span>
                  </td>
                  {withDate ? (
                    <td>
                      {list === 'inactive' ? (
                        row.days === null ? (
                          '—'
                        ) : (
                          <span class="dk-fu-date">
                            <b class="num">{t('dk.fu.away.since', { n: row.days })}</b>
                            {row.endDate === null ? null : <span class="cap">{t('dk.fu.away.ends', { date: shortDay(lang, row.endDate) })}</span>}
                          </span>
                        )
                      ) : row.endDate === null ? (
                        '—'
                      ) : (
                        <span class="dk-fu-date">
                          <b class="num">{shortDay(lang, row.endDate)}</b>
                          <span class="cap">
                            <WhenText list={list} days={row.days} />
                          </span>
                        </span>
                      )}
                    </td>
                  ) : null}
                  <td class="end">{row.debt > 0 ? <b class="debt-n num">{formatMoney(lang, row.debt)}</b> : <span class="dk-quiet">—</span>}</td>
                  <td>{row.lastVisit === null ? <span class="dk-quiet">{t('dk.fu.visit.none')}</span> : <span class="num">{shortDay(lang, row.lastVisit)}</span>}</td>
                  <td>
                    <ContactedCell mark={row.contacted} now={now} />
                  </td>
                  <td class="end">
                    {row.deleted ? null : (
                      <span class="dk-row-btns">
                        {digits === null ? (
                          <span class="cap">{t('dk.fu.noMobile')}</span>
                        ) : (
                          <button type="button" class="btn sm pri" aria-label={t('dk.fu.wa.to', { name })} onClick={() => { props.onWhatsapp(row); }}>
                            {t('dk.fu.wa')}
                          </button>
                        )}
                        <button type="button" class="btn sm" disabled={readOnly} aria-label={t('dk.fu.mark.for', { name })} onClick={() => { props.onMark(row); }}>
                          {t('dk.fu.mark')}
                        </button>
                        <button type="button" class="btn sm" aria-label={t('dk.fu.open.for', { name })} onClick={() => { props.onOpen(row.customerId); }}>
                          {t('dk.fu.open')}
                        </button>
                      </span>
                    )}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  }

  return (
    <div class="dk-fu">
      <div class="dk-pagehead">
        <div>
          <h1 class="dk-title">{t('dk.fu.title')}</h1>
          {data === null ? null : <p class="dk-lead">{t('dk.fu.lead', { n: todo })}</p>}
        </div>
      </div>
      <div class="dk-tabs-s" role="group" aria-label={t('dk.fu.lists')}>
        {FOLLOWUP_LISTS.map((item) => (
          <button key={item} type="button" aria-pressed={list === item} class={list === item ? 'on' : ''} onClick={() => { props.onList(item); }}>
            {t(LIST_LABEL[item])} {data === null ? null : <span class="num">{data.counts[item]}</span>}
          </button>
        ))}
      </div>
      <div class="dk-fu-filters">
        <div class="dk-tabs-s sub" role="group" aria-label={t('dk.fu.state.label')}>
          {SHOWS.map((item) => (
            <button key={item.show} type="button" aria-pressed={show === item.show} class={show === item.show ? 'on' : ''} onClick={() => { props.onShow(item.show); }}>
              {t(item.label)} {data === null ? null : <span class="num">{countOf(item.show)}</span>}
            </button>
          ))}
        </div>
        {packages.length === 0 ? null : (
          <div class="dk-fu-pkg">
            <label for="dk-fu-pkg">{t('dk.fu.pkg.label')}</label>
            <select
              id="dk-fu-pkg"
              class="in"
              value={pkg ?? ''}
              onChange={(e) => {
                const value = e.currentTarget.value;
                props.onPkg(value === '' ? null : value);
              }}
            >
              <option value="" selected={pkg === null}>
                {t('dk.fu.pkg.all')}
              </option>
              {packages.map((p) => (
                <option key={p} value={p} selected={pkg === p}>
                  {p}
                </option>
              ))}
            </select>
          </div>
        )}
      </div>
      {online ? null : (
        <p class="cap dk-fu-note" role="status">
          <Icon name="offline" /> {t('dk.fu.offline')}
        </p>
      )}
      {body}
      {shown.length === 0 ? null : <p class="cap dk-fu-note">{t('dk.fu.keys')}</p>}
    </div>
  );
}
