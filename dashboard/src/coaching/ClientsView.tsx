import type { ComponentChildren } from 'preact';
import { useState } from 'preact/hooks';
import { linkHandler, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { cleanName } from '../core/text';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { formatDate } from '../ui/memberText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { CoachClient, JoinRequest, LinkStatus } from './coaching';
import { whenText } from './coachingText';
import type { FeeClient } from './fees';
import type { ThreadSummary } from './messages';

/** A load in the page's hands: loading, failed (with why), or ready. */
export type Load<T> = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'ready'; readonly value: T };

export interface Notice {
  readonly tone: 'ok' | 'err';
  readonly text: string;
}

/** The link just made: shown once, while the page is open. `canvas` is null when the QR could not be drawn and read back. */
export interface ShownLink {
  readonly url: string;
  readonly canvas: HTMLCanvasElement | null;
}

export interface ClientsViewProps {
  readonly gymId: string;
  readonly online: boolean;
  readonly now: Date;
  readonly clients: Load<readonly CoachClient[]>;
  readonly requests: Load<readonly JoinRequest[]>;
  readonly link: Load<LinkStatus>;
  /** Unread and muted per client (C3b); null when unknown: no badges. */
  readonly threads?: ReadonlyMap<string, ThreadSummary> | null | undefined;
  /** The fee state per client (C4a2): a "Due" or "Due soon" chip; null when unknown: no chips. */
  readonly fees?: { readonly clients: ReadonlyMap<string, FeeClient> } | null | undefined;
  readonly shown: ShownLink | null;
  /** The request being answered, or 'link' while a link call runs. */
  readonly busy: string | null;
  readonly notice: Notice | null;
  readonly onAnswer: (request: JoinRequest, accept: boolean) => void;
  readonly onMakeLink: () => void;
  readonly onPause: (paused: boolean) => void;
  readonly onCopy: () => void;
  readonly onShare: () => void;
  readonly onDismissCode: () => void;
  readonly onRetryClients: () => void;
  readonly onRetryRequests: () => void;
  readonly onRetryLink: () => void;
}

function Link({ route, class: cls, label, children }: { readonly route: Route; readonly class: string; readonly label?: string; readonly children: ComponentChildren }) {
  return (
    <a class={cls} href={pathOf(route)} aria-label={label} onClick={linkHandler(route)}>
      {children}
    </a>
  );
}

function QrCanvas({ canvas, label }: { readonly canvas: HTMLCanvasElement; readonly label: string }) {
  return (
    <div
      class="qr coach-qr"
      role="img"
      aria-label={label}
      ref={(el) => {
        if (el && canvas.parentNode !== el) el.replaceChildren(canvas);
      }}
    />
  );
}

function Requests({ props, list }: { readonly props: ClientsViewProps; readonly list: readonly JoinRequest[] }) {
  const { t, lang } = useI18n();
  const [declining, setDeclining] = useState<JoinRequest | null>(null);
  if (list.length === 0) return null;
  const off = !props.online || props.busy !== null;
  return (
    <section class="panel" aria-labelledby="coach-req" data-testid="coach-requests">
      <h2 class="h2" id="coach-req">{t('coach.req.title')}</h2>
      <ul class="stack-sm plain-list" aria-label={t('coach.req.list')}>
        {list.map((request) => (
          <li key={request.id} class="who" data-testid={`coach-req-${request.id}`}>
            <span class="meta grow stack-xs">
              <b class="plain">{request.name}</b>
              <span class="cap">{t('coach.req.asked', { when: whenText(t, lang, request.createdAt, props.now) })}</span>
            </span>
            <span class="acts-row">
              <button type="button" class="btn pri" data-testid="coach-req-accept" aria-label={t('coach.req.acceptName', { name: request.name })} disabled={off} onClick={() => { props.onAnswer(request, true); }}>
                {t('coach.req.accept')}
              </button>
              <button type="button" class="btn" data-testid="coach-req-decline" aria-label={t('coach.req.declineName', { name: request.name })} disabled={off} onClick={() => { setDeclining(request); }}>
                {t('coach.req.decline')}
              </button>
            </span>
          </li>
        ))}
      </ul>
      {declining ? (
        <Dialog titleId="coach-decline-title" onClose={() => { setDeclining(null); }}>
          <h2 class="h2 plain" id="coach-decline-title">{t('coach.req.declineTitle', { name: declining.name })}</h2>
          <p class="sub">{t('coach.req.declineBody')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setDeclining(null); }}>{t('member.cancel')}</button>
            <button
              type="button"
              class="btn danger"
              data-testid="coach-decline-confirm"
              onClick={() => {
                const request = declining;
                setDeclining(null);
                props.onAnswer(request, false);
              }}
            >
              {t('coach.req.decline')}
            </button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}

function LinkCard({ props }: { readonly props: ClientsViewProps }) {
  const { t, lang } = useI18n();
  const [confirmNew, setConfirmNew] = useState(false);
  const off = !props.online || props.busy !== null;
  const { link, shown } = props;

  let body: ComponentChildren;
  if (shown) {
    body = (
      <>
        <div class="banner info" role="status">
          <Icon name="info" />
          {t('coach.link.once')}
        </div>
        <div class="field">
          <label for="coach-link-url">{t('coach.link.linkLabel')}</label>
          <input id="coach-link-url" class="in" dir="ltr" readOnly value={shown.url} data-testid="coach-link-url" onFocus={(event) => { event.currentTarget.select(); }} />
        </div>
        {shown.canvas ? <QrCanvas canvas={shown.canvas} label={t('coach.link.qrLabel')} /> : <p class="errt" role="alert"><Icon name="alert" />{t('coach.link.qrFailed')}</p>}
        <div class="acts-row">
          <button type="button" class="btn pri" data-testid="coach-link-copy" onClick={props.onCopy}>{t('coach.link.copy')}</button>
          <button type="button" class="btn" data-testid="coach-link-share" onClick={props.onShare}>{t('coach.link.share')}</button>
          <button type="button" class="btn ghost" data-testid="coach-link-done" onClick={props.onDismissCode}>{t('coach.link.done')}</button>
        </div>
      </>
    );
  } else if (link.state === 'loading') {
    body = <div class="skel h16" aria-busy="true"><span class="sr-only">{t('state.loading')}</span></div>;
  } else if (link.state === 'failed') {
    body = (
      <div class="stack-sm">
        <p class="errt" role="alert"><Icon name="alert" />{t(link.failure.kind === 'offline' ? 'state.offline' : 'state.errorBody')}</p>
        <button type="button" class="btn self-start" onClick={props.onRetryLink}>{t('state.retry')}</button>
      </div>
    );
  } else if (!link.value.hasLink) {
    body = (
      <>
        <p class="sub">{t('coach.link.none')}</p>
        <button type="button" class="btn pri self-start" data-testid="coach-link-make" disabled={off} onClick={props.onMakeLink}>
          {props.busy === 'link' ? t('coach.link.making') : t('coach.link.make')}
        </button>
      </>
    );
  } else {
    body = (
      <>
        <p class="sub">{link.value.createdAt ? t('coach.link.on', { date: formatDate(lang, link.value.createdAt) }) : t('coach.link.title')}</p>
        {link.value.paused ? <p class="cap" data-testid="coach-link-paused">{t('coach.link.paused')}</p> : null}
        <div class="acts-row">
          <button type="button" class="btn" data-testid="coach-link-new" disabled={off} onClick={() => { setConfirmNew(true); }}>{t('coach.link.new')}</button>
          <button type="button" class="btn" data-testid="coach-link-pause" disabled={off} onClick={() => { props.onPause(!link.value.paused); }}>
            {link.value.paused ? t('coach.link.resume') : t('coach.link.pause')}
          </button>
        </div>
      </>
    );
  }

  return (
    <section class="panel" aria-labelledby="coach-link" data-testid="coach-link-card">
      <h2 class="h2" id="coach-link">{t('coach.link.title')}</h2>
      {body}
      {confirmNew ? (
        <Dialog titleId="coach-new-title" onClose={() => { setConfirmNew(false); }}>
          <h2 class="h2" id="coach-new-title">{t('coach.link.newTitle')}</h2>
          <p class="sub">{t('coach.link.newBody')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setConfirmNew(false); }}>{t('member.cancel')}</button>
            <button
              type="button"
              class="btn pri"
              data-testid="coach-new-confirm"
              onClick={() => {
                setConfirmNew(false);
                props.onMakeLink();
              }}
            >
              {t('coach.link.new')}
            </button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}

function ClientRow({ client, gymId, thread, fee }: { readonly client: CoachClient; readonly gymId: string; readonly thread: ThreadSummary | undefined; readonly fee: FeeClient | undefined }) {
  const { t, lang } = useI18n();
  const unread = client.status === 'active' ? (thread?.unread ?? 0) : 0;
  // New messages: the row opens the Messages tab.
  const route: Route = unread > 0 ? { name: 'member', gymId, memberId: client.membershipId, tab: 'messages' } : { name: 'member', gymId, memberId: client.membershipId };
  const last = client.lastWorkoutAt ? t('coach.list.last', { date: formatDate(lang, client.lastWorkoutAt) }) : t('coach.list.never');
  return (
    <li>
      <Link route={route} class="panel mcard">
        <span class="meta">
          <b class="plain">{cleanName(client.name)}</b>
          <span class="cap">{last}</span>
          <span class="badges">
            {client.status === 'pending' ? <span class="badge warn">{t('coach.chip.pending')}</span> : null}
            {client.sharesSolo ? <span class="badge">{t('coach.chip.solo')}</span> : null}
            {!client.hasPlan ? <span class="badge">{t('coach.chip.noPlan')}</span> : null}
            {unread > 0 ? <span class="badge new" data-testid="client-unread">{t('coach.msg.newCount', { n: unread })}</span> : null}
            {client.status === 'active' && fee?.state === 'due' ? <span class="badge err" data-testid="client-fee-due">{t('fees.chip.due')}</span> : null}
            {client.status === 'active' && fee?.state === 'due_soon' ? <span class="badge warn" data-testid="client-fee-soon">{t('fees.chip.dueSoon')}</span> : null}
            {thread?.muted ? <span class="badge" data-testid="client-muted">{t('coach.msg.muted')}</span> : null}
          </span>
        </span>
      </Link>
    </li>
  );
}

export function ClientsView(props: ClientsViewProps) {
  const { t } = useI18n();
  const addRoute: Route = { name: 'add_members', gymId: props.gymId, role: 'trainee' };

  let list: ComponentChildren;
  if (props.clients.state === 'loading') list = <LoadingView />;
  else if (props.clients.state === 'failed') list = <ErrorView failure={props.clients.failure} onRetry={props.onRetryClients} />;
  else if (props.clients.value.length === 0) {
    list = (
      <div class="panel" data-testid="coach-clients-empty">
        <StateBlock icon="members" title={t('coach.list.empty')}>
          <Link route={addRoute} class="btn">{t('coach.list.add')}</Link>
        </StateBlock>
      </div>
    );
  } else {
    list = (
      <ul class="mcards" aria-label={t('coach.list.title')} data-testid="coach-clients">
        {props.clients.value.map((client) => (
          <ClientRow key={client.membershipId} client={client} gymId={props.gymId} thread={props.threads?.get(client.membershipId)} fee={props.fees?.clients.get(client.membershipId)} />
        ))}
      </ul>
    );
  }

  return (
    <>
      <div class="live" role="status" data-testid="coach-live">
        {props.notice ? (
          <div class={`banner ${props.notice.tone}`} data-testid={props.notice.tone === 'ok' ? 'coach-ok' : 'coach-error'}>
            <Icon name={props.notice.tone === 'ok' ? 'check' : 'alert'} />
            {props.notice.text}
          </div>
        ) : null}
      </div>
      {!props.online ? <p class="cap">{t('plan.offlineHint')}</p> : null}
      {props.requests.state === 'failed' ? (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{t('state.errorBody')}</span>
          <button type="button" class="btn sm" onClick={props.onRetryRequests}>{t('state.retry')}</button>
        </div>
      ) : null}
      {props.requests.state === 'ready' ? <Requests props={props} list={props.requests.value} /> : null}
      <LinkCard props={props} />
      <section class="stack-sm" aria-labelledby="coach-list">
        <div class="page-head">
          <h2 class="h2 grow" id="coach-list">{t('coach.list.title')}</h2>
          {props.clients.state === 'ready' && props.clients.value.length > 0 ? (
            <Link route={addRoute} class="btn">
              <Icon name="plus" />
              {t('coach.list.add')}
            </Link>
          ) : null}
        </div>
        {list}
      </section>
    </>
  );
}
