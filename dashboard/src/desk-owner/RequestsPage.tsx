import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { waNumber, waText } from '../desksync/whatsapp';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import type { Notice } from './AnnouncementsView';
import type { DeskOwnerRepository, MemberRequest, RequestAnswer, RequestFilter } from './api';
import { openLink } from './followupLink';
import { useAutoRefresh } from './useAutoRefresh';
import { RequestsView, type AskState, type DialogKind, type ListState } from './RequestsView';

// The owner's Requests page (docs/designs/member_requests.md 6.3): the members' renewal and
// freeze requests. Answering needs internet; the database decides who won a race. Payer and
// reference are never logged and never put in a link.

function failureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'owr.err.forbidden';
    case 'offline':
      return 'owr.err.offline';
    default:
      return 'owr.err.server';
  }
}

const REFUSALS: Readonly<Record<Extract<RequestAnswer, { ok: false }>['error'], MessageKey>> = {
  already_decided: 'owr.err.already_decided',
  not_open: 'owr.err.not_open',
  not_found: 'owr.err.not_found',
  bad_text: 'owr.err.bad_text',
};

/** The https://wa.me link of a request, from the desk's phone only; null when there is no number we can message. */
export function requestWaLink(item: MemberRequest, gymName: string, hello: (name: string, gym: string) => string): string | null {
  const digits = waNumber(item.phone);
  if (digits === null) return null;
  const url = `https://wa.me/${digits}?text=${waText(hello(item.name ?? '', gymName)).encoded}`;
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:' && parsed.host === 'wa.me' ? url : null;
  } catch {
    return null;
  }
}

export function RequestsPage({ gym, desk, online, onCount }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean; readonly onCount?: (n: number | null) => void }) {
  const { t } = useI18n();
  const [filter, setFilter] = useState<RequestFilter>('open');
  const [list, setList] = useState<ListState>({ state: 'loading' });
  const [notice, setNotice] = useState<Notice | null>(null);
  const [ask, setAsk] = useState<AskState | null>(null);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [dialogError, setDialogError] = useState<string | null>(null);
  const token = useRef(0);
  const askToken = useRef(0);
  const tRef = useRef(t);
  tRef.current = t;
  const countRef = useRef(onCount);
  countRef.current = onCount;

  const pagedMore = useRef(false);
  const idleRef = useRef(true);
  const listRef = useRef(list);
  listRef.current = list;
  idleRef.current = !busy && ask === null;

  const refreshCount = useCallback(async () => {
    const result = await desk.requestsOpenCount(gym.id);
    if (result.ok) countRef.current?.(result.value);
  }, [desk, gym.id]);

  const load = useCallback(
    async (which: RequestFilter, silent = false) => {
      const mine = ++token.current;
      if (!silent) {
        setList({ state: 'loading' });
        pagedMore.current = false;
      }
      const result = await desk.requests(gym.id, which);
      if (mine !== token.current) return;
      if (silent) {
        // A background refresh keeps the old list when it fails.
        if (result.ok) {
          pagedMore.current = false;
          setList({ state: 'ready', items: result.value.items, more: result.value.more, moreState: 'idle' });
        }
        return;
      }
      setList(result.ok ? { state: 'ready', items: result.value.items, more: result.value.more, moreState: 'idle' } : { state: 'failed', failure: result.failure });
    },
    [desk, gym.id],
  );

  useEffect(() => {
    void load(filter);
    void refreshCount();
    return () => {
      token.current++;
      askToken.current++;
    };
  }, [load, refreshCount, filter]);

  const more = async () => {
    if (list.state !== 'ready' || !list.more || list.moreState === 'loading') return;
    const last = list.items[list.items.length - 1];
    if (!last) return;
    const mine = token.current;
    pagedMore.current = true;
    setList({ ...list, moreState: 'loading' });
    const result = await desk.requests(gym.id, filter, last.cursor);
    if (mine !== token.current) return;
    setList((now) => {
      if (now.state !== 'ready') return now;
      if (!result.ok) return { ...now, moreState: 'failed' };
      const seen = new Set(now.items.map((i) => i.id));
      return { state: 'ready', items: [...now.items, ...result.value.items.filter((i) => !seen.has(i.id))], more: result.value.more, moreState: 'idle' };
    });
  };

  useAutoRefresh(() => {
    if (listRef.current.state !== 'ready' || listRef.current.moreState === 'loading' || pagedMore.current || !idleRef.current) return undefined;
    return Promise.all([load(filter, true), refreshCount()]).then(() => undefined);
  }, { gymId: gym.id, kinds: ['requests'] });

  const close = () => {
    if (busy) return;
    askToken.current++;
    setAsk(null);
    setText('');
    setDialogError(null);
  };

  const submit = async () => {
    if (!ask || busy) return;
    const mine = ++askToken.current;
    setBusy(true);
    setDialogError(null);
    const { kind, item } = ask;
    const result = kind === 'close' ? await desk.closeRequest(item.id, text) : await desk.decideRequest(item.id, kind, kind === 'accept' ? undefined : text);
    if (mine !== askToken.current) return;
    setBusy(false);
    if (!result.ok) {
      setDialogError(tRef.current(failureKey(result.failure)));
      return;
    }
    if (!result.value.ok) {
      // A lost race or a closed request is not an error of the page: say so, and show what is true now.
      setAsk(null);
      setText('');
      setNotice({ tone: 'err', text: tRef.current(REFUSALS[result.value.error]) });
      void load(filter);
      void refreshCount();
      return;
    }
    setAsk(null);
    setText('');
    setNotice({ tone: 'ok', text: tRef.current(`owr.done.${kind}` as MessageKey) });
    void load(filter);
    void refreshCount();
  };

  const whatsapp = (item: MemberRequest) => {
    const url = requestWaLink(item, gym.name, (name, gymName) => tRef.current('owr.wa.text', { name, gym: gymName }));
    if (url === null) {
      setNotice({ tone: 'err', text: tRef.current('owr.wa.fail') });
      return;
    }
    openLink(url);
  };

  return (
    <section class="stack rep rep-narrow" data-gym={gym.id} data-testid="requests">
      <div class="page-head">
        <div class="stack-sm">
          <h1 class="h1">{t('owr.title')}</h1>
          <p class="sub" data-testid="req-sub">
            <bdi>{gym.name}</bdi>
          </p>
          <p class="cap">{t('owr.intro')}</p>
        </div>
      </div>
      <RequestsView
        online={online}
        filter={filter}
        list={list}
        notice={notice}
        ask={ask}
        text={text}
        busy={busy}
        dialogError={dialogError}
        onFilter={(f) => {
          setNotice(null);
          setFilter(f);
        }}
        onAsk={(kind: DialogKind, item) => {
          setNotice(null);
          setText('');
          setDialogError(null);
          setAsk({ kind, item });
        }}
        onText={(v) => {
          setText(v);
          setDialogError(null);
        }}
        onSubmit={() => void submit()}
        onCancel={close}
        onMore={() => void more()}
        onRetry={() => void load(filter)}
        onWhatsapp={whatsapp}
        digitsOf={(item) => waNumber(item.phone)}
      />
    </section>
  );
}
