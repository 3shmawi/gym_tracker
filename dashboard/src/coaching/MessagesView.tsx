import { useLayoutEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { Load } from './ClientsView';
import { MESSAGE_MAX, messageProblem, type Message } from './messages';
import { formatDateTime, problemText } from './messagesText';

const DAY_MS = 86_400_000;
/** The counter shows from here. */
const COUNTER_FROM = 1900;

/** What the view shows of a thread: oldest message first. */
export interface ThreadView {
  readonly canSend: boolean;
  readonly muted: boolean;
  readonly otherReadAt: Date | null;
  readonly more: boolean;
  readonly messages: readonly Message[];
}

/** A message of mine that is not on the server yet (or failed). Its text stays here for a retry. */
export interface PendingMessage {
  readonly clientId: string;
  readonly body: string;
  readonly createdAt: Date;
  readonly status: 'sending' | 'failed';
  /** The reason text of a refusal (muted, rate limited...), when there is one. */
  readonly error: string | null;
}

export interface MessagesViewProps {
  readonly online: boolean;
  readonly clientName: string;
  readonly thread: Load<ThreadView>;
  readonly pending: readonly PendingMessage[];
  readonly now: Date;
  readonly earlier: 'idle' | 'loading' | 'failed';
  /** "New message from <name>" for the screen reader, or ''. Never the text. */
  readonly announcement: string;
  readonly onRetry: () => void;
  readonly onEarlier: () => void;
  /** Queues a message (trimmed, valid): it shows as pending at once. */
  readonly onSend: (text: string) => void;
  readonly onRetrySend: (clientId: string) => void;
  /** Resolves with the message to show when it did not work, or null. */
  readonly onDelete: (message: Message) => Promise<string | null>;
  readonly onMute: (muted: boolean) => Promise<string | null>;
}

function Item({ message, name, props, seen, onAskDelete }: { readonly message: Message; readonly name: string; readonly props: MessagesViewProps; readonly seen: boolean; readonly onAskDelete: (m: Message) => void }) {
  const { t, lang } = useI18n();
  const time = formatDateTime(lang, message.createdAt);
  const canDelete = message.mine && !message.deleted && props.now.getTime() - message.createdAt.getTime() < DAY_MS;
  return (
    <li class={`msg ${message.mine ? 'mine' : 'theirs'}`} data-testid="msg" data-id={message.id}>
      <div class="msg-head">
        <b class="msg-from">{message.mine ? t('coach.msg.you') : name}</b>
        <time class="cap" dateTime={message.createdAt.toISOString()}>{time}</time>
      </div>
      {message.deleted || message.body === null ? <p class="msg-text msg-gone" data-testid="msg-deleted">{t('coach.msg.deleted')}</p> : <p class="msg-text" dir="auto" data-testid="msg-text">{message.body}</p>}
      {seen || canDelete ? (
        <div class="msg-foot">
          {seen ? <span class="cap" data-testid="msg-seen"><Icon name="check" /> {t('coach.msg.seen')}</span> : null}
          {canDelete ? (
            <button type="button" class="btn sm ghost" data-testid="msg-delete" aria-label={t('coach.msg.deleteAt', { time })} disabled={!props.online} onClick={() => { onAskDelete(message); }}>
              {t('coach.msg.delete')}
            </button>
          ) : null}
        </div>
      ) : null}
    </li>
  );
}

function PendingItem({ item, props }: { readonly item: PendingMessage; readonly props: MessagesViewProps }) {
  const { t, lang } = useI18n();
  return (
    <li class="msg mine pending" data-testid="msg-pending" data-client-id={item.clientId} data-status={item.status}>
      <div class="msg-head">
        <b class="msg-from">{t('coach.msg.you')}</b>
        <time class="cap" dateTime={item.createdAt.toISOString()}>{formatDateTime(lang, item.createdAt)}</time>
      </div>
      <p class="msg-text" dir="auto" data-testid="msg-text">{item.body}</p>
      <div class="msg-foot">
        {item.status === 'sending' ? (
          <span class="cap" data-testid="msg-sending"><Icon name="clock" /> {t('coach.msg.sending')}</span>
        ) : (
          <>
            {item.error !== null ? <span class="errt" role="alert" data-testid="msg-error"><Icon name="alert" />{item.error}</span> : null}
            <button type="button" class="btn sm" data-testid="msg-retry" disabled={!props.online} onClick={() => { props.onRetrySend(item.clientId); }}>
              <Icon name="alert" />
              {t('coach.msg.notSent')}
            </button>
          </>
        )}
      </div>
    </li>
  );
}

function Composer({ props }: { readonly props: MessagesViewProps }) {
  const { t } = useI18n();
  const [draft, setDraft] = useState('');
  const [error, setError] = useState('');
  const length = Array.from(draft).length;
  const tooLong = length > MESSAGE_MAX;

  const submit = () => {
    if (!props.online) return;
    const problem = messageProblem(draft);
    if (problem !== null) {
      setError(problemText(t, problem));
      return;
    }
    props.onSend(draft.trim());
    setDraft('');
    setError('');
  };

  return (
    <form class="msg-compose stack-xs" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }} data-testid="msg-composer">
      <div class="field">
        <label for="msg-input">{t('coach.msg.composeLabel', { name: props.clientName })}</label>
        <textarea
          id="msg-input"
          class={`in${error !== '' || tooLong ? ' bad' : ''}`}
          rows={3}
          dir="auto"
          value={draft}
          aria-invalid={error !== '' || tooLong}
          aria-describedby="msg-hint msg-count"
          data-testid="msg-input"
          onInput={(event) => { setDraft(event.currentTarget.value); setError(''); }}
          onKeyDown={(event) => {
            if (event.key === 'Enter' && (event.ctrlKey || event.metaKey)) {
              event.preventDefault();
              submit();
            }
          }}
        />
        <span id="msg-hint" class="hint">{t('coach.msg.hint')}</span>
        <span id="msg-count" class={`cap${tooLong ? ' errt' : ''}`} data-testid="msg-count">{length >= COUNTER_FROM ? t('coach.msg.counter', { n: length }) : ''}</span>
      </div>
      <div class="live" role="alert">{error !== '' ? <span class="errt" data-testid="msg-compose-error"><Icon name="alert" />{error}</span> : null}</div>
      {!props.online ? <p class="cap" role="status" data-testid="msg-offline">{t('coach.msg.offline')}</p> : null}
      <div class="acts-row">
        <button type="submit" class="btn pri" data-testid="msg-send" disabled={!props.online || tooLong}>{t('coach.msg.send')}</button>
      </div>
    </form>
  );
}

function Ready({ props, thread }: { readonly props: MessagesViewProps; readonly thread: ThreadView }) {
  const { t } = useI18n();
  const { messages } = thread;
  const first = props.clientName.trim().split(/\s+/)[0] ?? props.clientName;
  const [askDelete, setAskDelete] = useState<Message | null>(null);
  const [askMute, setAskMute] = useState(false);
  const [problem, setProblem] = useState('');
  const end = useRef<HTMLDivElement>(null);
  const anchor = useRef<{ readonly height: number; readonly top: number } | null>(null);

  // The newest line (a server message or a pending one): scroll to it when it changes, on open and when I send.
  const newest = props.pending.length > 0 ? (props.pending[props.pending.length - 1]?.clientId ?? '') : (messages[messages.length - 1]?.id ?? '');
  useLayoutEffect(() => {
    if (end.current && 'scrollIntoView' in end.current) end.current.scrollIntoView({ block: 'end' });
  }, [newest]);

  // Older messages came in on top: keep what the coach was reading where it was.
  const oldest = messages[0]?.id ?? '';
  useLayoutEffect(() => {
    const kept = anchor.current;
    if (!kept) return;
    anchor.current = null;
    window.scrollTo(0, kept.top + (document.documentElement.scrollHeight - kept.height));
  }, [oldest]);

  const lastMine = [...messages].reverse().find((m) => m.mine && !m.deleted);
  const seenId = lastMine && thread.otherReadAt !== null && thread.otherReadAt.getTime() >= lastMine.createdAt.getTime() ? lastMine.id : null;

  const mute = (muted: boolean) => {
    setAskMute(false);
    setProblem('');
    void props.onMute(muted).then((message) => { if (message !== null) setProblem(message); });
  };

  return (
    <>
      <div class="msg-bar" data-testid="msg-bar">
        <h2 class="h2 grow">{t('coach.tab.messages')}</h2>
        {thread.muted ? <span class="badge warn" data-testid="msg-muted">{t('coach.msg.muted')}</span> : null}
        {thread.canSend ? (
          thread.muted ? (
            <button type="button" class="btn sm" data-testid="msg-unmute" disabled={!props.online} onClick={() => { mute(false); }}>{t('coach.msg.unmute')}</button>
          ) : (
            <button type="button" class="btn sm" data-testid="msg-mute" disabled={!props.online} onClick={() => { setAskMute(true); }}>{t('coach.msg.muteAction', { name: props.clientName })}</button>
          )
        ) : null}
      </div>
      <div class="live" role="alert">{problem !== '' ? <span class="errt" data-testid="msg-problem"><Icon name="alert" />{problem}</span> : null}</div>
      {messages.length === 0 && props.pending.length === 0 ? (
        <div class="panel" data-testid="msg-empty">
          <StateBlock icon="members" title={t('coach.msg.empty')}>{null}</StateBlock>
        </div>
      ) : (
        <div class="panel msg-panel">
          {thread.more ? (
            <div class="msg-earlier">
              <button
                type="button"
                class="btn sm"
                data-testid="msg-earlier"
                disabled={props.earlier === 'loading' || !props.online}
                onClick={() => {
                  anchor.current = { height: document.documentElement.scrollHeight, top: window.scrollY };
                  props.onEarlier();
                }}
              >
                {props.earlier === 'loading' ? t('coach.msg.earlierLoading') : t('coach.msg.earlier')}
              </button>
              {props.earlier === 'failed' ? <span class="errt" role="alert"><Icon name="alert" />{t('coach.msg.earlierFailed')}</span> : null}
            </div>
          ) : null}
          <ol class="msg-list plain-list" aria-label={t('coach.msg.listLabel', { name: props.clientName })} data-testid="msg-list">
            {messages.map((m) => (
              <Item key={m.id} message={m} name={first} props={props} seen={m.id === seenId} onAskDelete={setAskDelete} />
            ))}
            {props.pending.map((p) => (
              <PendingItem key={p.clientId} item={p} props={props} />
            ))}
          </ol>
          <div ref={end} />
        </div>
      )}
      <p class="sr-only" aria-live="polite" data-testid="msg-live">{props.announcement}</p>
      {thread.canSend ? <Composer props={props} /> : (
        <div class="banner info" data-testid="msg-readonly">
          <Icon name="info" />
          {t('coach.msg.readOnly')}
        </div>
      )}
      {askDelete ? (
        <ConfirmDialog
          title={t('coach.msg.deleteTitle')}
          body={t('coach.msg.deleteBody')}
          action={t('coach.msg.delete')}
          onClose={() => { setAskDelete(null); }}
          onConfirm={() => {
            const target = askDelete;
            setAskDelete(null);
            setProblem('');
            void props.onDelete(target).then((message) => { if (message !== null) setProblem(message); });
          }}
        />
      ) : null}
      {askMute ? (
        <ConfirmDialog
          title={t('coach.msg.muteTitle', { name: props.clientName })}
          body={t('coach.msg.muteBody', { name: props.clientName })}
          action={t('coach.msg.mute')}
          onClose={() => { setAskMute(false); }}
          onConfirm={() => { mute(true); }}
        />
      ) : null}
    </>
  );
}

/** The client page's Messages tab: the thread (oldest first), the composer, delete and mute. Plain text only. */
export function MessagesView(props: MessagesViewProps) {
  const { thread } = props;
  return (
    <div class="stack" data-testid="messages-tab">
      {thread.state === 'loading' ? <LoadingView /> : thread.state === 'failed' ? <ErrorView failure={thread.failure} onRetry={props.onRetry} /> : <Ready props={props} thread={thread.value} />}
    </div>
  );
}
