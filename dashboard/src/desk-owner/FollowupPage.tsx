import type { ComponentChildren } from 'preact';
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { shortDay } from '../desk/format';
import type { FollowupList } from '../desksync/followup';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { FOLLOWUP_LISTS, type DeskOwnerRepository, type FollowupItem, type FollowupReply } from './api';
import { relativeAgo } from './DeskOwnerPage';
import { followupCsv, followupCsvName } from './followupCsv';
import { openLink, waLink } from './followupLink';
import { Money } from '../desk/Money';
import { downloadCsv } from './reportCsv';
import { reportErrorKey } from './TodayPage';
import { useAutoRefresh } from './useAutoRefresh';

// The owner's Follow-up page (docs/designs/renewals_followup.md 6.5, 6.7): who ends this
// week, who ended and has not come back, who owes money, "as of the last sync". The owner
// sees the rows read only, with a WhatsApp button (the link opens in a new tab; marking
// a contact is done on the desk) and a CSV. A captain with desk_reports sees the counts
// only: the server sends no names or phones, and this page asks for none.

type Data =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly reply: FollowupReply };

type Show = 'all' | 'todo' | 'done';
const SHOWS: readonly Show[] = ['all', 'todo', 'done'];
const SHOW_KEY: Readonly<Record<Show, MessageKey>> = { all: 'dk.fu.state.all', todo: 'dk.fu.state.todo', done: 'dk.fu.state.done' };
const LIST_KEY: Readonly<Record<FollowupList, MessageKey>> = { expiring: 'dk.fu.list.expiring', expired: 'dk.fu.list.expired', debt: 'dk.fu.list.debt', inactive: 'dk.fu.list.inactive' };
const EMPTY_TITLE: Readonly<Record<FollowupList, MessageKey>> = { expiring: 'dk.fu.empty.expiring.title', expired: 'dk.fu.empty.expired.title', debt: 'dk.fu.empty.debt.title', inactive: 'dk.fu.empty.inactive.title' };
const EMPTY_BODY: Readonly<Record<FollowupList, MessageKey>> = { expiring: 'dk.fu.empty.expiring.body', expired: 'dk.fu.empty.expired.body', debt: 'dk.fu.empty.debt.body', inactive: 'dk.fu.empty.inactive.body' };

export function FollowupPage({ gym, desk, online, initialList }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean; readonly initialList?: FollowupList | undefined }) {
  const { t, lang } = useI18n();
  const owner = gym.role === 'owner';
  const [list, setList] = useState<FollowupList>(initialList ?? 'expiring');
  const [show, setShow] = useState<Show>('all');
  const [data, setData] = useState<Data>({ state: 'loading' });
  const [refreshing, setRefreshing] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [asking, setAsking] = useState(false);
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);
  const hasData = useRef(false);
  const tRef = useRef(t);
  tRef.current = t;

  const load = useCallback(
    async (which: FollowupList, quiet: boolean, silent = false) => {
      const mine = ++token.current;
      if (!silent) {
        setNotice(null);
        if (quiet && hasData.current) setRefreshing(true);
        else setData({ state: 'loading' });
      }
      const result = await desk.followupList(gym.id, which);
      if (mine !== token.current) return;
      setRefreshing(false);
      setNow(new Date());
      if (result.ok) {
        hasData.current = true;
        setData({ state: 'ready', reply: result.value });
      } else if (silent && hasData.current) {
        // a background refresh keeps the old rows and says nothing
      } else if (quiet && hasData.current) setNotice(tRef.current(reportErrorKey(result.failure)));
      else {
        hasData.current = false;
        setData({ state: 'failed', failure: result.failure });
      }
    },
    [desk, gym.id],
  );

  useEffect(() => {
    hasData.current = false;
  }, [desk, gym.id]);

  useEffect(() => {
    void load(list, hasData.current);
    return () => {
      token.current++;
    };
  }, [load, list]);

  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 30_000);
    return () => {
      clearInterval(timer);
    };
  }, []);

  const askingRef = useRef(asking);
  askingRef.current = asking;
  useAutoRefresh(() => (hasData.current && !askingRef.current ? load(list, true, true) : undefined), { gymId: gym.id, kinds: ['desk', 'members'] });

  const pickList = (next: FollowupList) => {
    if (next === list) return;
    setAsking(false);
    setList(next);
  };

  const ready = data.state === 'ready' ? data.reply : null;
  const detail = ready?.detail ?? null;
  const shown = detail === null ? [] : detail.rows.filter((r) => (show === 'all' ? true : show === 'todo' ? r.contacted === null : r.contacted !== null));
  const cut = detail?.truncated ? { shown: detail.rows.length, total: detail.total } : null;

  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('fw.title')}</h1>
        <p class="sub" data-testid="followup-sub">
          <bdi>{gym.name}</bdi>
          {ready ? <> · {shortDay(lang, ready.date)}</> : null}
        </p>
      </div>
      <div class="rng-acts">
        {owner && detail && shown.length > 0 ? (
          <button type="button" class="btn" data-testid="followup-csv" aria-expanded={asking} aria-controls="followup-ask" onClick={() => { setAsking(!asking); }}>
            {cut ? t('fw.exportFirst', { n: cut.shown }) : t('fw.export')}
          </button>
        ) : null}
        <button type="button" class="btn" data-testid="followup-refresh" disabled={!online || data.state === 'loading' || refreshing} onClick={() => void load(list, true)}>
          {refreshing ? t('owt.refreshing') : t('owt.refresh')}
        </button>
      </div>
    </div>
  );

  const shell = (body: ComponentChildren) => (
    <section class="stack rep" data-gym={gym.id} data-testid="followup">
      {head}
      {body}
    </section>
  );

  if (data.state === 'loading') return shell(<LoadingView />);
  if (data.state === 'failed') {
    if (data.failure.reason === 'not_deployed') {
      return shell(
        <div class="panel" data-testid="followup-not-deployed">
          <StateBlock icon="today" title={t('owt.notDeployedTitle')}>
            <p class="sub">{t('owt.notDeployedBody')}</p>
          </StateBlock>
        </div>,
      );
    }
    return shell(<ErrorView failure={data.failure} onRetry={() => void load(list, false)} />);
  }

  const r = data.reply;
  const asOf = r.asOf ? t('owt.asOf', { when: relativeAgo(lang, r.asOf, now) }) : t('owt.asOfNone');
  const live = (
    <div class="live" role="status">
      {notice ? (
        <div class="banner err">
          <Icon name="alert" />
          {notice}
        </div>
      ) : null}
    </div>
  );
  const top = (
    <div class="rep-top">
      <p class="cap" data-testid="followup-asof">{asOf}</p>
    </div>
  );
  const noDesk = r.asOf === null && FOLLOWUP_LISTS.every((l) => r.counts[l] === 0);

  // A captain with desk_reports: three count cards, no names, no phones.
  if (detail === null) {
    return shell(
      <>
        {live}
        {top}
        {noDesk ? <p class="sub" data-testid="followup-nodesk">{t('fw.noDesk')}</p> : null}
        <div class="rep-kpis" data-testid="followup-cards">
          {FOLLOWUP_LISTS.map((l) => (
            <div class="rep-kpi" key={l} data-testid={`card-${l}`}>
              <span class="rep-kpi-label">{t(LIST_KEY[l])}</span>
              <b class="rep-kpi-n num">{r.counts[l]}</b>
              <span class="cap">{t('fw.captainCard', { n: r.contacted[l] })}</span>
            </div>
          ))}
        </div>
        <p class="sub" data-testid="followup-owner-only">{t('fw.captainOnly')}</p>
      </>,
    );
  }

  const endLabel: MessageKey = list === 'expiring' ? 'dk.fu.col.ends' : list === 'inactive' ? 'dk.fu.col.away' : 'dk.fu.col.ended';
  const when = (item: FollowupItem): string | null => {
    if (item.days === null) return null;
    if (list === 'expiring') return item.days === 0 ? t('dk.fu.when.today') : item.days === 1 ? t('dk.fu.when.tomorrow') : t('dk.fu.when.in', { n: item.days });
    return item.days === 1 ? t('dk.fu.when.yesterday') : t('dk.fu.when.ago', { n: item.days });
  };

  const name = (item: FollowupItem) => (item.deleted ? t('fw.deleted') : <bdi>{item.name}</bdi>);
  const badge = (item: FollowupItem) => (item.archived ? <span class="cap"> · {t('fw.archived')}</span> : null);
  const endCell = (item: FollowupItem) =>
    list === 'inactive' ? (
      item.days === null ? (
        '—'
      ) : (
        <>
          <span class="num">{t('dk.fu.away.since', { n: item.days })}</span>
          {item.endDate === null ? null : <span class="cap"> · {t('dk.fu.away.ends', { date: shortDay(lang, item.endDate) })}</span>}
        </>
      )
    ) : item.endDate === null ? (
      '—'
    ) : (
      <>
        <span class="num">{shortDay(lang, item.endDate)}</span>
        <span class="cap"> · {when(item)}</span>
      </>
    );
  const visit = (item: FollowupItem) => (item.lastVisit === null ? t('dk.fu.visit.none') : shortDay(lang, item.lastVisit));
  const contacted = (item: FollowupItem) =>
    item.contacted === null ? (
      <span data-contacted="no">{t('dk.fu.contacted.none')}</span>
    ) : (
      <span data-contacted="yes">
        {t('dk.fu.contacted')} · {relativeAgo(lang, item.contacted.at, now)}
        {item.contacted.staffName ? <> · <bdi>{item.contacted.staffName}</bdi></> : null} · {t(item.contacted.channel === 'whatsapp' ? 'dk.fu.channel.whatsapp' : 'dk.fu.channel.other')}
      </span>
    );
  const action = (item: FollowupItem) => {
    if (item.deleted) return null;
    const url = waLink(item, list, detail.templates, lang);
    if (url === null) return <span class="cap" data-testid={`nomobile-${item.customerId}`}>{t('dk.fu.noMobile')}</span>;
    return (
      <button
        type="button"
        class="btn"
        data-testid={`wa-${item.customerId}`}
        aria-label={t('dk.fu.wa.to', { name: item.name })}
        onClick={() => {
          openLink(url);
        }}
      >
        {t('dk.fu.wa')}
      </button>
    );
  };
  const money = (item: FollowupItem) => (item.debt > 0 ? <span><Money lang={lang} piastres={item.debt} /></span> : '—');

  const wide = (
    <div class="rng-wide tbl-wrap">
      <table class="rng-table" data-testid="followup-table">
        <caption class="sr-only">{t('fw.rowsLabel')}</caption>
        <thead>
          <tr>
            <th scope="col">{t('dk.fu.col.member')}</th>
            <th scope="col">{t('dk.fu.col.package')}</th>
            {list === 'debt' ? null : <th scope="col">{t(endLabel)}</th>}
            <th scope="col" class="num">{t('dk.fu.col.debt')}</th>
            <th scope="col">{t('dk.fu.col.visit')}</th>
            <th scope="col">{t('dk.fu.col.contacted')}</th>
            <th scope="col">{t('dk.fu.col.actions')}</th>
          </tr>
        </thead>
        <tbody>
          {shown.map((item) => (
            <tr key={item.customerId} data-testid={`row-${item.customerId}`}>
              <th scope="row">
                {name(item)}
                {badge(item)}
              </th>
              <td>{item.packageName ? <bdi>{item.packageName}</bdi> : '—'}</td>
              {list === 'debt' ? null : <td>{endCell(item)}</td>}
              <td class="num">{money(item)}</td>
              <td>{visit(item)}</td>
              <td>{contacted(item)}</td>
              <td>{action(item)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const narrow = (
    <ul class="rng-narrow rep-list" data-testid="followup-list">
      {shown.map((item) => (
        <li key={item.customerId} class="rng-row" data-testid={`card-row-${item.customerId}`}>
          <b>
            {name(item)}
            {badge(item)}
          </b>
          <span class="cap">{item.packageName ? <bdi>{item.packageName}</bdi> : '—'}</span>
          {list === 'debt' ? null : <span class="cap">{t(endLabel)}: {endCell(item)}</span>}
          {item.debt > 0 ? <span class="cap">{t('dk.fu.col.debt')}: {money(item)}</span> : null}
          <span class="cap">{t('dk.fu.col.visit')}: {visit(item)}</span>
          <span class="cap">{contacted(item)}</span>
          {action(item)}
        </li>
      ))}
    </ul>
  );

  const body =
    detail.rows.length === 0 ? (
      <div class="panel" data-testid="followup-empty">
        <StateBlock icon="members" title={t(EMPTY_TITLE[list])}>
          <p class="sub">{t(EMPTY_BODY[list])}</p>
        </StateBlock>
      </div>
    ) : shown.length === 0 ? (
      <div class="panel" data-testid="followup-none">
        <StateBlock icon="members" title={t('fw.empty.filtered')}>
          <p class="sub">{t(show === 'todo' ? 'dk.fu.none.todo.body' : 'dk.fu.none.done.body')}</p>
        </StateBlock>
      </div>
    ) : (
      <section class="panel" aria-label={t('fw.rowsLabel')} data-testid="followup-rows">
        {wide}
        {narrow}
      </section>
    );

  return shell(
    <>
      {live}
      {top}
      {noDesk ? <p class="sub" data-testid="followup-nodesk">{t('fw.noDesk')}</p> : null}
      <div class="chips rep-presets" role="group" aria-label={t('fw.lists')}>
        {FOLLOWUP_LISTS.map((l) => (
          <button type="button" key={l} class={`chip${list === l ? ' on' : ''}`} aria-pressed={list === l} data-testid={`list-${l}`} onClick={() => { pickList(l); }}>
            {t(LIST_KEY[l])} <b class="num">{r.counts[l]}</b>
          </button>
        ))}
      </div>
      <p class="cap" data-testid="followup-contacted">{t('fw.contactedOf', { done: r.contacted[list], total: r.counts[list] })}</p>
      <p class="cap" data-testid="followup-note">{t('fw.noteWeb')}</p>
      <div class="chips rep-presets" role="group" aria-label={t('dk.fu.state.label')}>
        {SHOWS.map((s) => (
          <button type="button" key={s} class={`chip${show === s ? ' on' : ''}`} aria-pressed={show === s} data-testid={`show-${s}`} onClick={() => { setShow(s); }}>
            {t(SHOW_KEY[s])}
          </button>
        ))}
      </div>
      {cut ? <p class="cap" data-testid="followup-truncated">{t('fw.truncated', { shown: cut.shown, total: cut.total })}</p> : null}
      {asking ? (
        <div id="followup-ask" class="panel" role="group" aria-label={t('fw.export')} data-testid="followup-ask" onKeyDown={(e) => { if (e.key === 'Escape') setAsking(false); }}>
          <p class="sub" data-testid="followup-privacy">{t('fw.privacy')}</p>
          <div class="rng-acts">
            <button
              type="button"
              class="btn pri"
              data-testid="followup-download"
              onClick={() => {
                downloadCsv(followupCsvName(list, r.date), followupCsv(shown, cut, t));
                setAsking(false);
              }}
            >
              {t('fw.download')}
            </button>
            <button type="button" class="btn ghost" data-testid="followup-cancel" onClick={() => { setAsking(false); }}>
              {t('fw.cancel')}
            </button>
          </div>
        </div>
      ) : null}
      {body}
    </>,
  );
}
