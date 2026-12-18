import { useCallback, useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { numberLocale, useI18n, type MessageKey } from '../i18n';
import type { Lang } from '../core/prefs';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { withSlot } from '../ui/rich';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { MAX_SEEN_IDS, type AlertsPage as AlertsData, type DeskOwnerRepository, type GymAlert, type HeldTx } from './api';
import { AlertDetail } from './AlertDetail';
import { PushPanel } from './PushPanel';
import type { PushService } from './push';
import { alertIcon, alertTitle, clip } from './alertText';
import { relativeAgo } from './DeskOwnerPage';
import { egp } from './money';
import { useAutoRefresh } from './useAutoRefresh';

// The owner's Alerts page (docs/designs/gym_desk.md §6.8, Appendix C): what
// needs a look, newest first, and (owner only) the records an old PC made after
// the desk moved, to add or reject. Owner, or a captain with desk_reports.

type Filter = 'unseen' | 'all';

type Data =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly items: readonly GymAlert[]; readonly next: number | null; readonly unseen: number };

type Notice = { readonly tone: 'ok' | 'err'; readonly text: string };

/** The records of one old PC, in the order they arrived. */
export interface HeldGroup {
  readonly device: string;
  readonly txs: readonly HeldTx[];
  /** Records (operations) in all of them. */
  readonly records: number;
  readonly total: number;
  readonly tables: Readonly<Record<string, number>>;
  readonly first: Date | null;
  readonly last: Date | null;
}

const KNOWN_TABLES = ['subscriptions', 'sales', 'expenses', 'payments', 'check_ins'] as const;
const at = (tx: HeldTx): number => tx.receivedAt?.getTime() ?? 0;

/** One group per PC name, every group's transactions oldest first. */
export function groupHeld(list: readonly HeldTx[]): HeldGroup[] {
  const byDevice = new Map<string, HeldTx[]>();
  for (const tx of list) byDevice.set(tx.deviceName, [...(byDevice.get(tx.deviceName) ?? []), tx]);
  return [...byDevice.entries()].map(([device, all]) => {
    const txs = [...all].sort((a, b) => at(a) - at(b));
    const tables: Record<string, number> = {};
    for (const tx of txs) for (const [name, n] of Object.entries(tx.tables)) tables[name] = (tables[name] ?? 0) + n;
    const times = txs.flatMap((tx) => (tx.receivedAt ? [tx.receivedAt] : []));
    return {
      device,
      txs,
      records: txs.reduce((sum, tx) => sum + tx.ops, 0),
      total: txs.reduce((sum, tx) => sum + tx.paymentTotal, 0),
      tables,
      first: times[0] ?? null,
      last: times[times.length - 1] ?? null,
    };
  });
}

function errorKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'owa.errForbidden';
    case 'offline':
      return 'owa.errOffline';
    default:
      return 'owa.errServer';
  }
}

const stamp = (lang: Lang, at: Date): string =>
  new Intl.DateTimeFormat(numberLocale(lang), { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }).format(at);

export function AlertsPage({ gym, desk, online, push = null }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean; /** Web Push (W7); null hides the "Alerts on this phone" panel. */ readonly push?: PushService | null }) {
  const { t, lang } = useI18n();
  const owner = gym.role === 'owner';
  const [data, setData] = useState<Data>({ state: 'loading' });
  const [held, setHeld] = useState<readonly HeldTx[]>([]);
  const [filter, setFilter] = useState<Filter>('unseen');
  const [notice, setNotice] = useState<Notice | null>(null);
  const [busyIds, setBusyIds] = useState<ReadonlySet<number>>(new Set());
  const [markingAll, setMarkingAll] = useState(false);
  const [loadingMore, setLoadingMore] = useState(false);
  const [confirm, setConfirm] = useState<{ readonly group: HeldGroup; readonly accept: boolean } | null>(null);
  const [running, setRunning] = useState<{ readonly device: string; readonly done: number; readonly total: number } | null>(null);
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);
  const tRef = useRef(t);
  tRef.current = t;
  const heldRef = useRef<HTMLElement>(null);
  // "Show more" pages are not thrown away by a background refresh.
  const pagedMore = useRef(false);
  const dataRef = useRef(data);
  dataRef.current = data;
  const busyRef = useRef(false);

  const load = useCallback(
    async (quiet: boolean, silent = false) => {
      const mine = ++token.current;
      if (!quiet) {
        setData({ state: 'loading' });
        pagedMore.current = false;
      }
      const [page, heldResult] = await Promise.all([desk.alerts(gym.id), owner ? desk.heldTxs(gym.id) : Promise.resolve(null)]);
      if (mine !== token.current) return;
      setNow(new Date());
      if (page.ok) {
        setData({ state: 'ready', items: page.value.alerts, next: page.value.next, unseen: page.value.unseen });
        pagedMore.current = false;
      } else if (silent) return; // a background refresh keeps the old data and says nothing
      else if (!quiet) setData({ state: 'failed', failure: page.failure });
      else setNotice({ tone: 'err', text: tRef.current(errorKey(page.failure)) });
      if (heldResult) {
        if (heldResult.ok) setHeld(heldResult.value);
        else if (page.ok && !silent) setNotice({ tone: 'err', text: tRef.current(errorKey(heldResult.failure)) });
      }
    },
    [desk, gym.id, owner],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 30_000);
    return () => {
      clearInterval(timer);
    };
  }, []);

  busyRef.current = running !== null || markingAll || loadingMore || busyIds.size > 0 || confirm !== null;
  useAutoRefresh(() => (dataRef.current.state === 'ready' && !pagedMore.current && !busyRef.current ? load(true, true) : undefined), { gymId: gym.id, kinds: ['alerts'] });

  const groups = useMemo(() => groupHeld(held), [held]);
  const ready = data.state === 'ready' ? data : null;

  const patchSeen = (ids: readonly number[]) => {
    setData((current) => {
      if (current.state !== 'ready') return current;
      const wanted = new Set(ids);
      const flipped = current.items.filter((a) => wanted.has(a.id) && !a.seen).length;
      return { ...current, items: current.items.map((a) => (wanted.has(a.id) ? { ...a, seen: true } : a)), unseen: Math.max(0, current.unseen - flipped) };
    });
  };

  const markOne = async (alert: GymAlert) => {
    if (busyIds.has(alert.id)) return;
    setNotice(null);
    setBusyIds((s) => new Set(s).add(alert.id));
    const result = await desk.markSeen(gym.id, [alert.id]);
    setBusyIds((s) => {
      const next = new Set(s);
      next.delete(alert.id);
      return next;
    });
    if (result.ok) patchSeen([alert.id]);
    else setNotice({ tone: 'err', text: t('owa.seenFailed') });
  };

  const markAll = async () => {
    if (!ready || markingAll) return;
    const ids = ready.items.filter((a) => !a.seen).map((a) => a.id);
    if (ids.length === 0) return;
    setNotice(null);
    setMarkingAll(true);
    for (let i = 0; i < ids.length; i += MAX_SEEN_IDS) {
      const chunk = ids.slice(i, i + MAX_SEEN_IDS);
      const result = await desk.markSeen(gym.id, chunk);
      if (!result.ok) {
        setNotice({ tone: 'err', text: t('owa.markAllFailed') });
        break;
      }
      patchSeen(chunk);
    }
    setMarkingAll(false);
  };

  const loadMore = async () => {
    if (!ready || ready.next === null || loadingMore) return;
    setNotice(null);
    setLoadingMore(true);
    const result = await desk.alerts(gym.id, ready.next);
    setLoadingMore(false);
    if (result.ok) pagedMore.current = true;
    if (!result.ok) {
      setNotice({ tone: 'err', text: tRef.current(errorKey(result.failure)) });
      return;
    }
    const page: AlertsData = result.value;
    setData((current) => {
      if (current.state !== 'ready') return current;
      const known = new Set(current.items.map((a) => a.id));
      return { ...current, items: [...current.items, ...page.alerts.filter((a) => !known.has(a.id))], next: page.next };
    });
  };

  // Accept or reject every record of one PC, oldest first, one at a time. The first failure stops it.
  const decide = async (group: HeldGroup, accept: boolean) => {
    setConfirm(null);
    setNotice(null);
    let done = 0;
    setRunning({ device: group.device, done, total: group.txs.length });
    for (const tx of group.txs) {
      const result = await desk.decideHeld(tx.txId, accept);
      if (!result.ok) {
        setRunning(null);
        setNotice({ tone: 'err', text: `${tRef.current(errorKey(result.failure))} ${t('owa.heldPartial', { done, total: group.txs.length })}` });
        void load(true);
        return;
      }
      done++;
      setRunning({ device: group.device, done, total: group.txs.length });
    }
    setRunning(null);
    setNotice({ tone: 'ok', text: t(accept ? 'owa.addedOk' : 'owa.rejectedOk', { n: group.records }) });
    void load(true);
  };

  const review = () => {
    const card = heldRef.current;
    if (!card) return;
    card.scrollIntoView({ block: 'start' });
    card.focus();
  };

  const busy = running !== null;
  const needs = (ready?.unseen ?? 0) + (groups.length > 0 ? 1 : 0);

  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('owa.title')}</h1>
        {ready ? <p class="sub" data-testid="alerts-needs">{t('owa.needs', { n: needs })}</p> : null}
      </div>
      {ready ? (
        <button type="button" class="btn" data-testid="alerts-mark-all" disabled={!online || markingAll || !ready.items.some((a) => !a.seen)} onClick={() => void markAll()}>
          {t('owa.markAll')}
        </button>
      ) : null}
    </div>
  );

  if (data.state === 'loading') {
    return (
      <section class="stack rep rep-narrow" data-gym={gym.id}>
        {head}
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    if (data.failure.reason === 'not_deployed') {
      return (
        <section class="stack rep rep-narrow" data-gym={gym.id}>
          {head}
          <div class="panel" data-testid="alerts-not-deployed">
            <StateBlock icon="bell" title={t('owa.notDeployedTitle')}>
              <p class="sub">{t('owa.notDeployedBody')}</p>
            </StateBlock>
          </div>
        </section>
      );
    }
    return (
      <section class="stack rep rep-narrow" data-gym={gym.id}>
        {head}
        <ErrorView failure={data.failure} onRetry={() => void load(false)} />
      </section>
    );
  }

  const shown = filter === 'unseen' ? data.items.filter((a) => !a.seen) : data.items;

  return (
    <section class="stack rep rep-narrow" data-gym={gym.id} data-testid="alerts">
      {head}

      <div class="live" role="status">
        {notice ? (
          <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            <span>{notice.text}</span>
          </div>
        ) : null}
      </div>

      {push ? <PushPanel service={push} gymId={gym.id} online={online} /> : null}

      <div class="chips" role="group" aria-label={t('owa.filters')}>
        <button type="button" class={`chip${filter === 'unseen' ? ' on' : ''}`} aria-pressed={filter === 'unseen'} data-testid="filter-unseen" onClick={() => { setFilter('unseen'); }}>
          {t('owa.unseen')}
        </button>
        <button type="button" class={`chip${filter === 'all' ? ' on' : ''}`} aria-pressed={filter === 'all'} data-testid="filter-all" onClick={() => { setFilter('all'); }}>
          {t('owa.all')}
        </button>
      </div>

      {owner && groups.length > 0 ? (
        <section class="rep-held" aria-labelledby="owa-held" tabIndex={-1} ref={heldRef} data-testid="held">
          <h2 class="h2" id="owa-held">{t('owa.heldTitle')}</h2>
          {groups.map((group) => {
            const mine = running?.device === group.device;
            const known = KNOWN_TABLES.filter((name) => (group.tables[name] ?? 0) > 0);
            const other = Object.entries(group.tables).filter(([name]) => !(KNOWN_TABLES as readonly string[]).includes(name)).reduce((sum, [, n]) => sum + n, 0);
            const counts = [...known.map((name) => t(`owa.t.${name}`, { n: group.tables[name] ?? 0 })), ...(other > 0 ? [t('owa.t.other', { n: other })] : [])];
            return (
              <article class="panel rep-held-card" key={group.device} data-testid="held-group">
                <div class="rep-alert">
                  <span class="rep-ic err" aria-hidden="true"><Icon name="swap" /></span>
                  <div class="grow">
                    <div class="rep-alert-title" data-testid="held-summary">{t('owa.heldSummary', { n: group.records, amount: egp(lang, group.total) })}</div>
                    <div class="rep-chipbox cap" data-testid="held-tables">
                      {counts.join(' · ')}
                      {counts.length > 0 ? ' — ' : ''}
                      {withSlot(t('owa.heldFrom'), 'device', <bdi>{clip(group.device)}</bdi>)}
                      {group.first && group.last
                        ? ` ${t('owa.heldBetween', { from: stamp(lang, group.first), to: stamp(lang, group.last) })}`
                        : ''}
                    </div>
                  </div>
                </div>
                <div class="acts-row">
                  <button type="button" class="btn pri" data-testid="held-add" disabled={!online || busy} onClick={() => { setConfirm({ group, accept: true }); }}>
                    {t('owa.heldAdd')}
                  </button>
                  <button type="button" class="btn" data-testid="held-reject" disabled={!online || busy} onClick={() => { setConfirm({ group, accept: false }); }}>
                    {t('owa.heldReject')}
                  </button>
                  {mine ? <span class="cap num" data-testid="held-progress">{t('owa.progress', { done: running.done, total: running.total })}</span> : null}
                </div>
              </article>
            );
          })}
        </section>
      ) : null}

      {shown.length === 0 ? (
        <div class="panel" data-testid="alerts-empty">
          <StateBlock icon={filter === 'unseen' ? 'check' : 'bell'} title={filter === 'unseen' ? t('owa.emptyUnseenTitle') : t('owa.emptyAllTitle')}>
            <p class="sub">{filter === 'unseen' ? t('owa.emptyUnseenBody') : t('owa.emptyAllBody')}</p>
          </StateBlock>
        </div>
      ) : (
        <ul class="rep-list" data-testid="alerts-list">
          {shown.map((alert) => (
            <li key={alert.id} class={`panel rep-alert-card${alert.seen ? '' : ' unseen'}`} data-testid="alert-card" data-kind={alert.kind}>
              <div class="rep-alert">
                <span class="rep-ic" aria-hidden="true"><Icon name={alertIcon(alert.kind)} /></span>
                <div class="grow">
                  <div class="rep-alert-title">{alertTitle(t, alert.kind, alert.amount)}</div>
                  <div class="cap">
                    <AlertDetail lang={lang} alert={alert} />
                    {alert.staffName || alert.amount !== null || alert.reason ? ' · ' : ''}
                    <time dateTime={alert.at.toISOString()} title={stamp(lang, alert.at)}>{relativeAgo(lang, alert.at, now)}</time>
                  </div>
                </div>
              </div>
              {!alert.seen || (alert.kind === 'late_ops' && owner && groups.length > 0) ? (
                <div class="acts-row">
                  {alert.kind === 'late_ops' && owner && groups.length > 0 ? (
                    <button type="button" class="btn sm" data-testid="alert-review" onClick={review}>{t('owa.review')}</button>
                  ) : null}
                  {!alert.seen ? (
                    <button type="button" class="btn sm" data-testid="alert-seen" disabled={!online || busyIds.has(alert.id)} onClick={() => void markOne(alert)}>
                      {t('owa.seen')}
                    </button>
                  ) : null}
                </div>
              ) : null}
            </li>
          ))}
        </ul>
      )}

      {data.next !== null ? (
        <button type="button" class="btn" data-testid="alerts-more" disabled={!online || loadingMore} onClick={() => void loadMore()}>
          {t('owa.more')}
        </button>
      ) : null}

      {confirm ? (
        <Dialog
          titleId="owa-confirm-title"
          onClose={() => {
            setConfirm(null);
          }}
        >
          <h2 class="h2" id="owa-confirm-title">{confirm.accept ? t('owa.addTitle') : t('owa.rejectTitle')}</h2>
          <p data-testid="held-confirm-body">
            {t(confirm.accept ? 'owa.addBody' : 'owa.rejectBody', { n: confirm.group.records, amount: egp(lang, confirm.group.total) })}
          </p>
          <p class="cap"><bdi>{clip(confirm.group.device)}</bdi></p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setConfirm(null); }}>{t('owa.cancel')}</button>
            <button
              type="button"
              class={`btn ${confirm.accept ? 'pri' : 'danger'}`}
              data-testid="held-confirm"
              disabled={!online || busy}
              onClick={() => void decide(confirm.group, confirm.accept)}
            >
              {t(confirm.accept ? 'owa.confirmAdd' : 'owa.confirmReject', { n: confirm.group.records })}
            </button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
