import type { ComponentChildren } from 'preact';
import { useI18n, type MessageKey } from '../i18n';
import { StateBlock } from '../ui/states';
import { Icon } from '../ui/icons';
import type { RequestFilter, RequestItem, RequestStatus } from '../desksync/requests';
import { waNumber } from '../desksync/whatsapp';
import { ago, formatMoney, shortDay } from './format';
import { LoadingBlock, PageError } from './StateViews';

export type RequestsState = { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; items: RequestItem[]; openCount: number };

export interface RequestsViewProps {
  state: RequestsState;
  filter: RequestFilter;
  /** The request shown in the panel. */
  selectedId: string | null;
  now: number;
  online: boolean;
  /** Trial over or locked: nothing can be decided. */
  readOnly: boolean;
  /** An answer is on its way. */
  busy: boolean;
  onFilter: (filter: RequestFilter) => void;
  onSelect: (id: string) => void;
  onAccept: (item: RequestItem) => void;
  onDecline: (item: RequestItem) => void;
  onChecking: (item: RequestItem) => void;
  onWhatsapp: (item: RequestItem) => void;
  onOpenMember: (customerId: string) => void;
  onRetry: () => void;
}

const STATUS_TONE: Record<RequestStatus, string> = {
  pending: 'warn',
  checking: 'warn',
  accepted: 'ok',
  declined: 'err',
  cancelled: '',
  expired: '',
  done: 'ok',
  failed: 'err',
  closed: '',
};

const statusKey = (status: RequestStatus): MessageKey => `dk.req.status.${status}`;

/** A request can be answered while nobody has decided it: new or on "checking". */
export const canDecide = (item: RequestItem): boolean => item.status === 'pending' || item.status === 'checking';

function Fact({ label, children }: { readonly label: string; readonly children: ComponentChildren }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}

/** The panel of one request: who, what, the transfer details, the answer buttons, WhatsApp and Call. */
function Panel({ item, props }: { readonly item: RequestItem; readonly props: RequestsViewProps }) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const { online, readOnly, busy, now } = props;
  const name = item.anonymized ? t('dk.deletedMember') : item.name;
  const digits = item.anonymized ? null : waNumber(item.phone);
  const can = canDecide(item);
  const off = !online || readOnly || busy;
  const failed = item.status === 'failed' || (item.status === 'accepted' && item.failCode !== null);
  return (
    <section class="dk-panel" aria-labelledby="dk-req-panel-h" data-testid="dk-req-panel">
      <div class="dk-panel-head">
        <div class="dk-panel-who">
          <h2 id="dk-req-panel-h" class="h2">
            <bdi>{name}</bdi>
          </h2>
          <div class="badges">
            <span class="badge">{t(item.kind === 'renew' ? 'dk.req.kind.renew' : 'dk.req.kind.freeze')}</span>{' '}
            <span class={`badge ${STATUS_TONE[item.status]}`}>{t(statusKey(item.status))}</span>
          </div>
        </div>
      </div>
      <dl class="dk-facts">
        <Fact label={t('dk.req.f.sent')}>{ago(i18n, now, item.createdAt)}</Fact>
        <Fact label={t('dk.req.f.phone')}>
          {digits === null ? (
            <span class="dk-quiet">{t('dk.req.noPhone')}</span>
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
            <Fact label={t('dk.req.f.price')}>{item.price === null ? '—' : formatMoney(lang, item.price)}</Fact>
            <Fact label={t('dk.req.f.method')}>{item.method === null ? '—' : t(item.method === 'wallet' ? 'dk.req.method.wallet' : 'dk.req.method.transfer')}</Fact>
            {item.payer === null ? null : (
              <Fact label={t('dk.req.f.payer')}>
                <bdi>{item.payer}</bdi>
              </Fact>
            )}
            {item.reference === null ? null : (
              <Fact label={t('dk.req.f.reference')}>
                <span dir="ltr" class="num">
                  {item.reference}
                </span>
              </Fact>
            )}
          </>
        ) : item.reason === null ? null : (
          <Fact label={t('dk.req.f.reason')}>
            <bdi>{item.reason}</bdi>
          </Fact>
        )}
        {item.declineReason === null ? null : (
          <Fact label={t('dk.req.f.decline')}>
            <bdi>{item.declineReason}</bdi>
          </Fact>
        )}
        {item.checkingNote === null || item.status !== 'checking' ? null : (
          <Fact label={t('dk.req.f.checking')}>
            <bdi>{item.checkingNote}</bdi>
          </Fact>
        )}
        {item.closeNote === null ? null : (
          <Fact label={t('dk.req.f.close')}>
            <bdi>{item.closeNote}</bdi>
          </Fact>
        )}
        {item.decidedBy === null ? null : <Fact label={t('dk.req.f.decidedBy')}>{t(item.decidedBy === 'owner' ? 'dk.req.by.owner' : 'dk.req.by.desk')}</Fact>}
      </dl>
      {item.referenceSeenOn === null ? null : (
        <p class="errt" role="status">
          <Icon name="alert" /> {t('dk.req.refSeen', { date: shortDay(lang, item.referenceSeenOn) })}
        </p>
      )}
      {item.status === 'accepted' && !failed ? <p class="sub">{t('dk.req.applying')}</p> : null}
      {failed ? <p class="errt">{t('dk.req.failed', { why: t(`dk.req.fail.${item.failCode ?? 'not_active'}` as MessageKey) })}</p> : null}
      {can ? (
        <div class="dk-panel-acts">
          <button type="button" class="btn pri" disabled={off} onClick={() => { props.onAccept(item); }}>
            {t('dk.req.act.accept')}
          </button>
          <button type="button" class="btn danger" disabled={off} onClick={() => { props.onDecline(item); }}>
            {t('dk.req.act.decline')}
          </button>
          <button type="button" class="btn" disabled={off} onClick={() => { props.onChecking(item); }}>
            {t('dk.req.act.checking')}
          </button>
          {online ? null : <span class="cap">{t('dk.req.needsInternet')}</span>}
        </div>
      ) : null}
      <div class="dk-panel-acts">
        {digits === null ? null : (
          <button type="button" class="btn" onClick={() => { props.onWhatsapp(item); }}>
            {t('dk.req.act.wa')}
          </button>
        )}
        {item.anonymized ? null : (
          <button type="button" class="btn" onClick={() => { props.onOpenMember(item.customerId); }}>
            {t('dk.req.act.member')}
          </button>
        )}
      </div>
    </section>
  );
}

/** The Requests page: the list (open or closed) and the panel of the picked one. */
export function RequestsView(props: RequestsViewProps) {
  const { t, lang } = useI18n();
  const { state, filter, online } = props;
  const items = state.kind === 'ready' ? state.items : [];
  const selected = items.find((r) => r.id === props.selectedId) ?? null;

  let body;
  if (state.kind === 'loading') body = <LoadingBlock />;
  else if (state.kind === 'error') body = <PageError onRetry={props.onRetry} />;
  else if (items.length === 0) {
    body = (
      <StateBlock icon="check" title={t(filter === 'open' ? 'dk.req.empty.open.title' : 'dk.req.empty.closed.title')}>
        <p class="sub">{t(filter === 'open' ? 'dk.req.empty.open.body' : 'dk.req.empty.closed.body')}</p>
      </StateBlock>
    );
  } else {
    body = (
      <div class="dk-split">
        <section class="dk-card-s dk-grow2" aria-label={t('dk.req.list')}>
          <ul class="dk-rows">
            {items.map((item) => {
              const name = item.anonymized ? t('dk.deletedMember') : item.name;
              const on = item.id === (selected?.id ?? null);
              return (
                <li key={item.id}>
                  <button type="button" class={`dk-row${on ? ' on' : ''}`} aria-pressed={on} data-row={item.id} onClick={() => { props.onSelect(item.id); }}>
                    <span class="dk-row-main">
                      <b class="dk-ell" dir="auto" title={name}>
                        <bdi>{name}</bdi>
                      </b>
                      <span class="cap">
                        {t(item.kind === 'renew' ? 'dk.req.kind.renew' : 'dk.req.kind.freeze')}
                        {item.kind === 'renew' && item.price !== null ? ` · ${formatMoney(lang, item.price)}` : ''}
                      </span>
                    </span>
                    <span class={`badge ${STATUS_TONE[item.status]}`}>{t(statusKey(item.status))}</span>
                  </button>
                </li>
              );
            })}
          </ul>
        </section>
        {selected === null ? <p class="sub">{t('dk.req.pick')}</p> : <Panel item={selected} props={props} />}
      </div>
    );
  }

  return (
    <div class="dk-fu dk-req">
      <div class="dk-pagehead">
        <div>
          <h1 class="dk-title">{t('dk.req.title')}</h1>
          {state.kind === 'ready' ? <p class="dk-lead">{t('dk.req.lead', { n: state.openCount })}</p> : null}
        </div>
      </div>
      <div class="dk-tabs-s" role="group" aria-label={t('dk.req.tabs')}>
        {(['open', 'closed'] as const).map((item) => (
          <button key={item} type="button" aria-pressed={filter === item} class={filter === item ? 'on' : ''} onClick={() => { props.onFilter(item); }}>
            {t(item === 'open' ? 'dk.req.tab.open' : 'dk.req.tab.closed')}
          </button>
        ))}
      </div>
      {online ? null : (
        <p class="cap dk-fu-note" role="status">
          <Icon name="offline" /> {t('dk.req.offline')}
        </p>
      )}
      {body}
    </div>
  );
}
