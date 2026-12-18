import type { ComponentChildren } from 'preact';
import type { Failure } from '../core/failure';
import { useI18n, type MessageKey } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { codePoints } from './announceText';
import type { MemberRequest, RequestFilter, RequestStatus } from './api';
import { REQUEST_TEXT_MAX } from './api';
import { DATE_TIME, type Notice } from './AnnouncementsView';
import { cleanRequestText } from './requestText';
import { Money } from '../desk/Money';

// The owner's Requests page, the part that only draws (docs/designs/member_requests.md 6.3): the
// members' renewal and freeze requests, open or closed, with Accept / Decline / Checking and a
// manual Close. The page (RequestsPage) owns the state and the calls. The payer and the reference
// are what the member typed: shown as text inside <bdi>, never as markup, never logged.

export type ListState =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly items: readonly MemberRequest[]; readonly more: boolean; readonly moreState: 'idle' | 'loading' | 'failed' };

export type DialogKind = 'accept' | 'decline' | 'checking' | 'close';
export interface AskState {
  readonly kind: DialogKind;
  readonly item: MemberRequest;
}

export interface RequestsViewProps {
  readonly online: boolean;
  readonly filter: RequestFilter;
  readonly list: ListState;
  readonly notice: Notice | null;
  readonly ask: AskState | null;
  readonly text: string;
  readonly busy: boolean;
  readonly dialogError: string | null;
  readonly onFilter: (filter: RequestFilter) => void;
  readonly onAsk: (kind: DialogKind, item: MemberRequest) => void;
  readonly onText: (value: string) => void;
  readonly onSubmit: () => void;
  readonly onCancel: () => void;
  readonly onMore: () => void;
  readonly onRetry: () => void;
  readonly onWhatsapp: (item: MemberRequest) => void;
  /** The phone digits of a request when it can be messaged, else null. */
  readonly digitsOf: (item: MemberRequest) => string | null;
}

const TONE: Readonly<Record<RequestStatus, string>> = {
  pending: 'warn',
  checking: 'keep',
  accepted: 'ok',
  declined: '',
  cancelled: '',
  expired: '',
  done: 'ok',
  failed: 'err',
  closed: '',
};

/** Answerable while nobody has decided it: new or on "checking". */
export const canDecide = (item: MemberRequest): boolean => item.status === 'pending' || item.status === 'checking';
/** Closable by hand: accepted (the desk has not applied it) or failed. */
export const canClose = (item: MemberRequest): boolean => item.status === 'accepted' || item.status === 'failed';

const ASK_KEYS: Readonly<Record<DialogKind, { readonly title: MessageKey; readonly label: MessageKey | null; readonly confirm: MessageKey }>> = {
  accept: { title: 'owr.accept.title', label: null, confirm: 'owr.accept.confirm' },
  decline: { title: 'owr.decline.title', label: 'owr.decline.label', confirm: 'owr.decline.confirm' },
  checking: { title: 'owr.checking.title', label: 'owr.checking.label', confirm: 'owr.checking.confirm' },
  close: { title: 'owr.close.title', label: 'owr.close.label', confirm: 'owr.close.confirm' },
};

function Fact({ label, children }: { readonly label: string; readonly children: ComponentChildren }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Row({ item, props }: { readonly item: MemberRequest; readonly props: RequestsViewProps }) {
  const { t, lang } = useI18n();
  const { online } = props;
  const digits = props.digitsOf(item);
  const failed = item.status === 'failed' || (item.status === 'accepted' && item.failCode !== null);
  const status = failed ? 'failed' : item.status;
  return (
    <li class="panel req-item stack-sm" data-testid={`req-item-${item.id}`} data-status={item.status}>
      <div class="req-head">
        <b class="plain-text">
          <bdi>{item.name ?? t('dk.deletedMember')}</bdi>
        </b>
        <span class="badges">
          <span class="badge">{t(item.kind === 'renew' ? 'dk.req.kind.renew' : 'dk.req.kind.freeze')}</span>
          <span class={`badge ${TONE[status]}`.trim()}>{t(`dk.req.status.${status}` as MessageKey)}</span>
        </span>
      </div>
      <dl class="req-facts">
        <Fact label={t('dk.req.f.sent')}>{new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', DATE_TIME).format(item.createdAt)}</Fact>
        <Fact label={t('dk.req.f.phone')}>
          {digits === null ? (
            <span class="cap">{t('owr.noPhone')}</span>
          ) : (
            <a href={`tel:+${digits}`} dir="ltr" class="num">
              {item.phone}
            </a>
          )}
        </Fact>
        {item.kind === 'renew' ? (
          <>
            <Fact label={t('dk.req.f.package')}>
              <bdi>{item.packageName ?? '—'}</bdi>
            </Fact>
            <Fact label={t('dk.req.f.price')}>{item.price === null ? '—' : <Money lang={lang} piastres={item.price} />}</Fact>
            <Fact label={t('dk.req.f.method')}>{item.method === null ? '—' : t(item.method === 'wallet' ? 'dk.req.method.wallet' : 'dk.req.method.transfer')}</Fact>
            {item.payer === null ? null : (
              <Fact label={t('dk.req.f.payer')}>
                <bdi class="plain-text">{item.payer}</bdi>
              </Fact>
            )}
            {item.reference === null ? null : (
              <Fact label={t('dk.req.f.reference')}>
                <bdi dir="ltr" class="num plain-text">
                  {item.reference}
                </bdi>
              </Fact>
            )}
          </>
        ) : item.reason === null ? null : (
          <Fact label={t('dk.req.f.reason')}>
            <bdi class="plain-text">{item.reason}</bdi>
          </Fact>
        )}
        {item.declineReason === null ? null : (
          <Fact label={t('dk.req.f.decline')}>
            <bdi class="plain-text">{item.declineReason}</bdi>
          </Fact>
        )}
        {item.checkingNote === null || item.status !== 'checking' ? null : (
          <Fact label={t('dk.req.f.checking')}>
            <bdi class="plain-text">{item.checkingNote}</bdi>
          </Fact>
        )}
        {item.closeNote === null ? null : (
          <Fact label={t('dk.req.f.close')}>
            <bdi class="plain-text">{item.closeNote}</bdi>
          </Fact>
        )}
        {item.decidedBy === null ? null : <Fact label={t('dk.req.f.decidedBy')}>{t(item.decidedBy === 'owner' ? 'dk.req.by.owner' : 'dk.req.by.desk')}</Fact>}
      </dl>
      {item.referenceSeenOn === null ? null : (
        <p class="errt" role="status" data-testid="req-ref-seen">
          <Icon name="alert" /> {t('dk.req.refSeen', { date: new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${item.referenceSeenOn}T00:00:00Z`)) })}
        </p>
      )}
      {item.status === 'accepted' && !failed ? <p class="cap">{t('owr.applying')}</p> : null}
      {failed ? <p class="errt">{t('owr.failed', { why: t(`dk.req.fail.${item.failCode ?? 'not_active'}` as MessageKey) })}</p> : null}
      <div class="acts-row">
        {canDecide(item) ? (
          <>
            <button type="button" class="btn pri" data-testid="req-accept" disabled={!online} onClick={() => { props.onAsk('accept', item); }}>
              {t('dk.req.act.accept')}
            </button>
            <button type="button" class="btn danger" data-testid="req-decline" disabled={!online} onClick={() => { props.onAsk('decline', item); }}>
              {t('dk.req.act.decline')}
            </button>
            <button type="button" class="btn" data-testid="req-checking" disabled={!online} onClick={() => { props.onAsk('checking', item); }}>
              {t('dk.req.act.checking')}
            </button>
          </>
        ) : null}
        {canClose(item) ? (
          <button type="button" class="btn" data-testid="req-close" disabled={!online} onClick={() => { props.onAsk('close', item); }}>
            {t('owr.act.close')}
          </button>
        ) : null}
        {digits === null ? null : (
          <button type="button" class="btn" data-testid="req-wa" onClick={() => { props.onWhatsapp(item); }}>
            {t('owr.act.wa')}
          </button>
        )}
        {!online && (canDecide(item) || canClose(item)) ? <span class="cap">{t('owr.offlineHint')}</span> : null}
      </div>
    </li>
  );
}

function AskDialog({ props, ask }: { readonly props: RequestsViewProps; readonly ask: AskState }) {
  const { t } = useI18n();
  const keys = ASK_KEYS[ask.kind];
  const needsText = keys.label !== null;
  const clean = cleanRequestText(props.text);
  const len = codePoints(props.text.trim());
  const bad = needsText && props.text.length > 0 && clean === null;
  const ready = props.online && !props.busy && (!needsText || clean !== null);
  return (
    <Dialog titleId="req-ask-title" onClose={props.busy ? () => undefined : props.onCancel} {...(needsText ? { initialFocus: '#req-text' } : {})}>
      <h2 class="h2 plain" id="req-ask-title">
        {t(keys.title)}
      </h2>
      <p class="sub">
        <bdi>{ask.item.name ?? t('dk.deletedMember')}</bdi> · {t(ask.item.kind === 'renew' ? 'dk.req.kind.renew' : 'dk.req.kind.freeze')}
      </p>
      {ask.kind === 'accept' ? <p class="sub">{t(ask.item.kind === 'renew' ? 'owr.accept.renew' : 'owr.accept.freeze')}</p> : null}
      {needsText ? (
        <div class="field">
          <label for="req-text">{t(keys.label)}</label>
          <textarea
            id="req-text"
            class={`in step-in plain-text${bad ? ' bad' : ''}`}
            rows={3}
            value={props.text}
            aria-invalid={bad}
            aria-describedby="req-text-hint"
            data-testid="req-text"
            onInput={(event) => {
              props.onText(event.currentTarget.value);
            }}
          />
          <span id="req-text-hint" class={bad ? 'errt' : 'hint'}>
            {bad ? <Icon name="alert" /> : null}
            {bad ? t('owr.errText', { max: REQUEST_TEXT_MAX }) : t('owr.counter', { n: len, max: REQUEST_TEXT_MAX })}
          </span>
        </div>
      ) : null}
      {props.dialogError ? (
        <div class="banner err" role="alert" data-testid="req-dialog-error">
          <Icon name="alert" />
          {props.dialogError}
        </div>
      ) : null}
      <div class="acts">
        <button type="button" class="btn" data-testid="req-cancel" disabled={props.busy} onClick={props.onCancel}>
          {t('owr.cancel')}
        </button>
        <button type="button" class={`btn ${ask.kind === 'decline' ? 'danger' : 'pri'}`} data-testid="req-submit" disabled={!ready} onClick={props.onSubmit}>
          {props.busy ? t('owr.working') : t(keys.confirm)}
        </button>
      </div>
    </Dialog>
  );
}

export function RequestsView(props: RequestsViewProps) {
  const { t } = useI18n();
  const { list, filter, notice } = props;

  let body: ComponentChildren;
  if (list.state === 'loading') body = <LoadingView />;
  else if (list.state === 'failed') body = <ErrorView failure={list.failure} onRetry={props.onRetry} />;
  else if (list.items.length === 0) {
    body = (
      <div class="panel" data-testid="req-empty">
        <StateBlock icon="check" title={t(filter === 'open' ? 'owr.empty.open.title' : 'owr.empty.closed.title')}>
          <p class="sub">{t(filter === 'open' ? 'owr.empty.open.body' : 'owr.empty.closed.body')}</p>
        </StateBlock>
      </div>
    );
  } else {
    body = (
      <>
        <ul class="rep-list req-items" data-testid="req-items" aria-label={t('owr.listLabel')}>
          {list.items.map((item) => (
            <Row key={item.id} item={item} props={props} />
          ))}
        </ul>
        {list.moreState === 'failed' ? (
          <p class="errt" role="status">
            <Icon name="alert" />
            {t('owr.moreFailed')}
          </p>
        ) : null}
        {list.more ? (
          <div class="acts-row">
            <button type="button" class="btn" data-testid="req-more" disabled={list.moreState === 'loading' || !props.online} onClick={props.onMore}>
              {list.moreState === 'loading' ? t('owr.loadingMore') : t('owr.more')}
            </button>
          </div>
        ) : null}
      </>
    );
  }

  return (
    <>
      <div class="seg" role="group" aria-label={t('owr.filter')} data-testid="req-filter">
        {(['open', 'closed'] as const).map((f) => (
          <button key={f} type="button" class={filter === f ? 'on' : undefined} aria-pressed={filter === f} data-testid={`req-filter-${f}`} onClick={() => { props.onFilter(f); }}>
            {t(f === 'open' ? 'owr.open' : 'owr.closed')}
          </button>
        ))}
      </div>
      <div class="live" role="status" data-testid="req-live">
        {notice ? (
          <div class={`banner ${notice.tone}`} data-testid={notice.tone === 'ok' ? 'req-ok' : 'req-error'}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>
      {body}
      {props.ask ? <AskDialog props={props} ask={props.ask} /> : null}
    </>
  );
}
