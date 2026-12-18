import type { ComponentChildren } from 'preact';
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { useAutoRefresh } from './useAutoRefresh';
import { BODY_MAX, TITLE_MAX } from './announceText';
import { AnnouncementsView, TIME, whenIn, type ListState, type Notice } from './AnnouncementsView';
import type { AnnounceReach, AnnouncementItem, AnnounceResult, Audience, DeskOwnerRepository } from './api';

// The owner's Announcements page (docs/designs/gym_announcements.md 6.2, board 9): write a
// title and a message, pick who gets it, see how it will look, confirm, send. Below, the
// announcements already sent. Owner only (the route and the server both say so). Sending
// needs internet; the text is sent exactly as written (the server cleans it the same way
// announceText.ts does).

const HOUR_MS = 3_600_000;
/** Announcements a gym may send in a rolling 24 hours (public.gym_announce). */
const DAILY_LIMIT = 5;

type Reach = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'ready'; readonly reach: AnnounceReach };

function errorKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'ann.errForbidden';
    case 'offline':
      return 'ann.errOffline';
    default:
      return 'ann.errServer';
  }
}

/** The reason a send was refused without being an error, as a message. */
function refusalKey(result: Exclude<AnnounceResult, { ok: true } | { error: 'too_many' }>): MessageKey {
  switch (result.error) {
    case 'invalid_text':
      return result.field === 'title' ? 'ann.errTitle' : 'ann.errBody';
    case 'invalid_audience':
      return 'ann.errAudience';
    case 'no_recipients':
      return 'ann.errNoRecipients';
    case 'too_many_recipients':
      return 'ann.errTooManyRecipients';
  }
}

export function AnnouncementsPage({ gym, desk, online }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const [reach, setReach] = useState<Reach>({ state: 'loading' });
  const [list, setList] = useState<ListState>({ state: 'loading' });
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [audience, setAudience] = useState<Audience>('all');
  const [confirming, setConfirming] = useState(false);
  const [sending, setSending] = useState(false);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [testing, setTesting] = useState(false);
  const [testNotice, setTestNotice] = useState<Notice | null>(null);
  // The server said "too many": no send before this time.
  const [serverBlock, setServerBlock] = useState<Date | null>(null);
  const token = useRef(0);
  const sendToken = useRef(0);
  const testToken = useRef(0);
  const tRef = useRef(t);
  tRef.current = t;

  const loadReach = useCallback(async () => {
    const result = await desk.announceReach(gym.id);
    setReach(result.ok ? { state: 'ready', reach: result.value } : { state: 'failed', failure: result.failure });
  }, [desk, gym.id]);

  const loadList = useCallback(async () => {
    const mine = ++token.current;
    pagedMore.current = false;
    const result = await desk.announcementsList(gym.id);
    if (mine !== token.current) return;
    setList(result.ok ? { state: 'ready', items: result.value.items, more: result.value.more, moreState: 'idle' } : { state: 'failed', failure: result.failure });
  }, [desk, gym.id]);

  const loadAll = useCallback(() => {
    setReach({ state: 'loading' });
    setList({ state: 'loading' });
    void loadReach();
    void loadList();
  }, [loadReach, loadList]);

  useEffect(() => {
    loadAll();
    return () => {
      token.current++;
      sendToken.current++;
      testToken.current++;
    };
  }, [loadAll]);

  // Background refresh (30 s, focus, `news` signal): swap the reach and the newest announcements
  // quietly; a failure keeps what is on screen. Not while sending or confirming, nor after "more".
  const pagedMore = useRef(false);
  const busyRef = useRef(false);
  busyRef.current = sending || confirming || testing;
  const readyRef = useRef(false);
  readyRef.current = reach.state === 'ready' && list.state === 'ready';
  useAutoRefresh(
    async () => {
      const quiet = () => readyRef.current && !busyRef.current && !pagedMore.current;
      if (!quiet()) return;
      const mine = ++token.current;
      const [r, l] = await Promise.all([desk.announceReach(gym.id), desk.announcementsList(gym.id)]);
      if (mine !== token.current || !quiet()) return;
      if (r.ok) setReach({ state: 'ready', reach: r.value });
      if (l.ok) setList({ state: 'ready', items: l.value.items, more: l.value.more, moreState: 'idle' });
    },
    { gymId: gym.id, kinds: ['news'] },
  );

  const more = async () => {
    if (list.state !== 'ready' || !list.more || list.moreState === 'loading') return;
    const last = list.items[list.items.length - 1];
    if (!last) return;
    const mine = token.current;
    pagedMore.current = true;
    setList({ ...list, moreState: 'loading' });
    const result = await desk.announcementsList(gym.id, { cursor: last.cursor, id: last.id });
    if (mine !== token.current) return;
    setList((now) => {
      if (now.state !== 'ready') return now;
      if (!result.ok) return { ...now, moreState: 'failed' };
      const seen = new Set(now.items.map((i) => i.id));
      const next: readonly AnnouncementItem[] = [...now.items, ...result.value.items.filter((i) => !seen.has(i.id))];
      return { state: 'ready', items: next, more: result.value.more, moreState: 'idle' };
    });
  };

  const send = async () => {
    if (reach.state !== 'ready' || sending) return;
    const mine = ++sendToken.current;
    setSending(true);
    setNotice(null);
    const count = reach.reach[audience];
    const result = await desk.announce(gym.id, title, body, audience);
    if (mine !== sendToken.current) return;
    setSending(false);
    setConfirming(false);
    if (!result.ok) {
      setNotice({ tone: 'err', text: tRef.current(errorKey(result.failure)) });
      return;
    }
    const answer = result.value;
    if (answer.ok) {
      setNotice({ tone: 'ok', text: tRef.current('ann.sent', { n: answer.recipients || count }) });
      setTitle('');
      setBody('');
      setServerBlock(null);
      void loadList();
      void loadReach();
      return;
    }
    if (answer.error === 'too_many') {
      setServerBlock(answer.retryAt);
      setNotice({ tone: 'err', text: tRef.current('ann.tooMany', { time: whenIn(lang, answer.retryAt, reach.reach.timeZone, TIME) }) });
      return;
    }
    setNotice({ tone: 'err', text: tRef.current(refusalKey(answer), { max: answer.error === 'invalid_text' && answer.field === 'body' ? BODY_MAX : TITLE_MAX }) });
  };

  // The test send: the same title and message, to the owner's own phones only. It is not an
  // announcement (nothing is stored, no daily limit used), so it never touches `notice`.
  const sendTest = async () => {
    if (reach.state !== 'ready' || testing || sending) return;
    const mine = ++testToken.current;
    setTesting(true);
    setTestNotice(null);
    const result = await desk.testAnnouncement(gym.id, title, body);
    if (mine !== testToken.current) return;
    setTesting(false);
    if (!result.ok) {
      setTestNotice({ tone: 'err', text: tRef.current('ann.testError') });
      return;
    }
    const answer = result.value;
    if (answer.ok) {
      setTestNotice({ tone: 'ok', text: tRef.current('ann.testOk', { n: answer.devices }) });
      return;
    }
    switch (answer.error) {
      case 'no_devices':
        setTestNotice({ tone: 'err', text: tRef.current('ann.testNoDevices') });
        return;
      case 'throttled':
        setTestNotice({ tone: 'err', text: tRef.current('ann.testThrottled', { time: whenIn(lang, answer.retryAt, reach.reach.timeZone, TIME) }) });
        return;
      case 'forbidden':
        setTestNotice({ tone: 'err', text: tRef.current('ann.errForbidden') });
        return;
      default:
        setTestNotice({ tone: 'err', text: tRef.current('ann.testError') });
    }
  };

  const head = (
    <div class="page-head">
      <div class="stack-sm">
        <h1 class="h1">{t('ann.title')}</h1>
        <p class="sub" data-testid="ann-sub">
          <bdi>{gym.name}</bdi>
        </p>
        <p class="cap">{t('ann.intro')}</p>
      </div>
    </div>
  );
  const shell = (content: ComponentChildren) => (
    <section class="stack rep rep-narrow" data-gym={gym.id} data-testid="announcements">
      {head}
      {content}
    </section>
  );

  if (reach.state === 'loading') return shell(<LoadingView />);
  if (reach.state === 'failed') {
    if (reach.failure.reason === 'not_deployed') {
      return shell(
        <div class="panel" data-testid="ann-not-deployed">
          <StateBlock icon="alert" title={t('ann.notDeployedTitle')}>
            <p class="sub">{t('ann.notDeployedBody')}</p>
          </StateBlock>
        </div>,
      );
    }
    return shell(<ErrorView failure={reach.failure} onRetry={loadAll} />);
  }

  // Five in a day, seen from the list: when the fifth newest is less than 24 hours old, wait until it is.
  const now = new Date();
  const items = list.state === 'ready' ? list.items : [];
  const fifth = items[DAILY_LIMIT - 1];
  const fromList = fifth ? new Date(fifth.createdAt.getTime() + 24 * HOUR_MS) : null;
  const candidates = [serverBlock, fromList].filter((d): d is Date => d !== null && d.getTime() > now.getTime());
  const blockedUntil = candidates.length > 0 ? new Date(Math.max(...candidates.map((d) => d.getTime()))) : null;

  return shell(
    <AnnouncementsView
      gymName={gym.name}
      online={online}
      reach={reach.reach}
      title={title}
      body={body}
      audience={audience}
      list={list}
      sending={sending}
      confirming={confirming}
      notice={notice}
      blockedUntil={blockedUntil}
      testing={testing}
      testNotice={testNotice}
      onTest={() => void sendTest()}
      onTitle={(v) => {
        setTitle(v);
        setNotice(null);
        setTestNotice(null);
      }}
      onBody={(v) => {
        setBody(v);
        setNotice(null);
        setTestNotice(null);
      }}
      onAudience={(v) => {
        setAudience(v);
        setNotice(null);
      }}
      onAsk={() => {
        setNotice(null);
        setConfirming(true);
      }}
      onConfirm={() => void send()}
      onCancel={() => {
        if (!sending) setConfirming(false);
      }}
      onMore={() => void more()}
      onRetryList={() => {
        setList({ state: 'loading' });
        void loadList();
      }}
    />,
  );
}
