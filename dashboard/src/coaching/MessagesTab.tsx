import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { MESSAGE_SIGNAL_DEBOUNCE_MS, useAutoRefresh } from '../desk-owner/useAutoRefresh';
import { useOnline } from '../core/online';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import type { Load } from './ClientsView';
import { coachingFailureText } from './coachingText';
import { MessagesView, type PendingMessage, type ThreadView } from './MessagesView';
import type { Message, MessagesRepository, ThreadPage } from './messages';
import { messageErrorText } from './messagesText';

const byTime = (a: Message, b: Message): number => a.createdAt.getTime() - b.createdAt.getTime() || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);

/**
 * The client's Messages tab: loads the newest page and marks the thread read, reloads quietly on the space's
 * `messages` signal and every 30 s (merging by id), loads older pages with the keyset, and sends one message at a time
 * (a pending line with its own client id, kept for retries). Message text is never logged or put in an error.
 */
export function MessagesTab({ gym, membershipId, clientName, messages }: { readonly gym: ManagedGym; readonly membershipId: string; readonly clientName: string; readonly messages: MessagesRepository }) {
  const { t } = useI18n();
  const online = useOnline();
  const [thread, setThread] = useState<Load<ThreadView>>({ state: 'loading' });
  const [pending, setPending] = useState<readonly PendingMessage[]>([]);
  const [earlier, setEarlier] = useState<'idle' | 'loading' | 'failed'>('idle');
  const [announcement, setAnnouncement] = useState('');
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);
  const alive = useRef(true);
  const held = useRef<readonly Message[]>([]);
  const olderLoaded = useRef(false);
  const queue = useRef<string[]>([]);
  const pumping = useRef(false);
  const pendingRef = useRef<readonly PendingMessage[]>([]);
  const moreRef = useRef(false);
  const announceTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  // Latest text function and name: the loaders must not change (and reload the thread) when the page's language does.
  const say = useRef({ t, first: clientName.trim().split(/\s+/)[0] ?? clientName });
  say.current = { t, first: clientName.trim().split(/\s+/)[0] ?? clientName };

  const setPendingList = (next: readonly PendingMessage[]) => {
    pendingRef.current = next;
    setPending(next);
  };

  /** Puts a page into the held list (by id, oldest first) and shows it; pending lines the server now has are dropped. */
  const show = (page: ThreadPage, more: boolean) => {
    const byId = new Map(held.current.map((m) => [m.id, m]));
    for (const m of page.messages) byId.set(m.id, m);
    const merged = [...byId.values()].sort(byTime);
    held.current = merged;
    const known = new Set(merged.flatMap((m) => (m.clientId ? [m.clientId] : [])));
    if (pendingRef.current.some((p) => known.has(p.clientId))) setPendingList(pendingRef.current.filter((p) => !known.has(p.clientId)));
    setThread({ state: 'ready', value: { canSend: page.canSend, muted: page.muted, otherReadAt: page.otherReadAt, more, messages: merged } });
    setNow(new Date());
  };

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setThread({ state: 'loading' });
      const result = await messages.page(membershipId);
      if (!alive.current || mine !== token.current) return;
      if (!result.ok) {
        if (!quiet) setThread({ state: 'failed', failure: result.failure });
        return;
      }
      if (!quiet) {
        held.current = [];
        olderLoaded.current = false;
      }
      const before = new Set(held.current.map((m) => m.id));
      const fresh = !quiet || before.size === 0 ? [] : result.value.messages.filter((m) => !before.has(m.id) && !m.mine && !m.deleted);
      // Pages loaded earlier stay: their "more" is not the newest page's.
      if (!(olderLoaded.current && quiet)) moreRef.current = result.value.more;
      show(result.value, moreRef.current);
      // Open the tab, or new lines from the client while it is open and visible: they are read now.
      if (!quiet || (fresh.length > 0 && document.visibilityState === 'visible')) messages.markRead(membershipId);
      if (fresh.length > 0) {
        setAnnouncement(say.current.t('coach.msg.newFrom', { name: say.current.first }));
        // Cleared again so the next new message is announced even though the words are the same.
        clearTimeout(announceTimer.current);
        announceTimer.current = setTimeout(() => { setAnnouncement(''); }, 4000);
      }
    },
    [messages, membershipId],
  );

  useEffect(() => {
    alive.current = true;
    setPendingList([]);
    queue.current = [];
    void load(false);
    return () => {
      alive.current = false;
      token.current++;
      clearTimeout(announceTimer.current);
    };
  }, [load]);

  useAutoRefresh(() => load(true), { gymId: gym.id, kinds: ['messages'], signalDebounceMs: MESSAGE_SIGNAL_DEBOUNCE_MS });

  const loadEarlier = async () => {
    const oldest = held.current[0];
    if (!oldest || earlier === 'loading') return;
    setEarlier('loading');
    const result = await messages.page(membershipId, { at: oldest.cursorAt, id: oldest.id });
    if (!alive.current) return;
    if (!result.ok) {
      setEarlier('failed');
      return;
    }
    setEarlier('idle');
    olderLoaded.current = true;
    moreRef.current = result.value.more;
    show(result.value, result.value.more);
  };

  // A function: the flag may change between two awaits, which a narrowed property read would not show.
  const live = () => alive.current;

  const patch = (clientId: string, change: Partial<PendingMessage>) => {
    setPendingList(pendingRef.current.map((p) => (p.clientId === clientId ? { ...p, ...change } : p)));
  };

  /** Sends the queued lines in order, one at a time. A line that fails stays as "Not sent" and the next one still goes. */
  const pump = async () => {
    if (pumping.current) return;
    pumping.current = true;
    try {
      for (let id = queue.current.shift(); id !== undefined && live(); id = queue.current.shift()) {
        const item = pendingRef.current.find((p) => p.clientId === id);
        if (!item) continue;
        const result = await messages.send(membershipId, item.clientId, item.body);
        if (!live()) return;
        if (!result.ok) patch(item.clientId, { status: 'failed', error: null });
        else if (!result.value.ok) patch(item.clientId, { status: 'failed', error: messageErrorText(say.current.t, result.value.error) });
        else {
          // Accepted (a duplicate is the same line): the server row replaces the pending one.
          const sent = result.value.value;
          const own: Message = { id: sent.id, sender: 'coach', body: item.body, deleted: false, createdAt: sent.createdAt, cursorAt: sent.createdAt.toISOString(), mine: true, clientId: item.clientId };
          held.current = [...held.current.filter((m) => m.id !== own.id), own].sort(byTime);
          setPendingList(pendingRef.current.filter((p) => p.clientId !== item.clientId));
          setThread((cur) => (cur.state === 'ready' ? { state: 'ready', value: { ...cur.value, messages: held.current } } : cur));
          void load(true);
        }
      }
    } finally {
      pumping.current = false;
    }
  };

  const onSend = (text: string) => {
    const clientId = crypto.randomUUID();
    setPendingList([...pendingRef.current, { clientId, body: text, createdAt: new Date(), status: 'sending', error: null }]);
    queue.current.push(clientId);
    void pump();
  };

  const onRetrySend = (clientId: string) => {
    if (!pendingRef.current.some((p) => p.clientId === clientId && p.status === 'failed')) return;
    patch(clientId, { status: 'sending', error: null });
    queue.current.push(clientId);
    void pump();
  };

  const onDelete = async (message: Message): Promise<string | null> => {
    const result = await messages.deleteMine(message.id);
    if (!result.ok) return coachingFailureText(say.current.t, result.failure);
    if (!result.value.ok) return messageErrorText(say.current.t, result.value.error);
    held.current = held.current.map((m) => (m.id === message.id ? { ...m, body: null, deleted: true } : m));
    setThread((cur) => (cur.state === 'ready' ? { state: 'ready', value: { ...cur.value, messages: held.current } } : cur));
    void load(true);
    return null;
  };

  const onMute = async (muted: boolean): Promise<string | null> => {
    const result = await messages.setMuted(membershipId, muted);
    if (!result.ok) return coachingFailureText(say.current.t, result.failure);
    if (!result.value.ok) return messageErrorText(say.current.t, result.value.error);
    setThread((cur) => (cur.state === 'ready' ? { state: 'ready', value: { ...cur.value, muted } } : cur));
    return null;
  };

  return (
    <MessagesView
      online={online}
      clientName={clientName}
      thread={thread}
      pending={pending}
      now={now}
      earlier={earlier}
      announcement={announcement}
      onRetry={() => void load(false)}
      onEarlier={() => void loadEarlier()}
      onSend={onSend}
      onRetrySend={onRetrySend}
      onDelete={onDelete}
      onMute={onMute}
    />
  );
}
