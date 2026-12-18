import { useI18n, type MessageKey } from '../i18n';
import type { CustomerCheckIn } from '../desksync/checkin';
import { type CustomerOverview } from '../desksync/customers';
import { latest, pickForCheckIn } from '../desksync/derive';
import type { PaymentLine } from '../desksync/payments';
import type { CustomerSale } from '../desksync/sales';
import { dayOfMoment, dayWhen, formatMoney, shortDay, timeOf } from './format';
import { Money } from './Money';
import { resultChip, statusChip, subLine } from './memberText';
import { PhotoAvatar } from './PhotoAvatar';

export type PanelTab = 'subs' | 'payments' | 'visits' | 'notes';

export interface PanelData {
  overview: CustomerOverview;
  visits: CustomerCheckIn[];
  /** Payments and refunds, newest first. */
  payments: PaymentLine[];
  /** Credit product sales (an owed item each; a voided one is flagged). */
  creditSales?: CustomerSale[];
  today: string;
  /** When the customer's Azm account was linked (UTC ms), or null. */
  linkedAt?: number | null;
}

export interface MemberPanelProps {
  data: PanelData;
  tab: PanelTab;
  readOnly: boolean;
  onTab: (tab: PanelTab) => void;
  onSell: () => void;
  onCollect: () => void;
  onRefund: (payment: PaymentLine) => void;
  onEdit: () => void;
  onPrintCard: () => void;
  onLink?: () => void;
  onPhoto: () => void;
  onRemovePhoto: () => void;
  onArchive: () => void;
  onUnarchive: () => void;
  onDelete: () => void;
}

const TABS: { tab: PanelTab; label: MessageKey }[] = [
  { tab: 'subs', label: 'dk.mp.tab.subs' },
  { tab: 'payments', label: 'dk.mp.tab.payments' },
  { tab: 'visits', label: 'dk.mp.tab.visits' },
  { tab: 'notes', label: 'dk.mp.tab.notes' },
];

const WHAT: Record<PaymentLine['what'], MessageKey> = {
  subscription: 'dk.mp.pay.subscription',
  collection: 'dk.mp.pay.collection',
  sale: 'dk.mp.pay.sale',
};

const METHOD: Record<string, MessageKey> = {
  cash: 'dk.pay.cash',
  card: 'dk.pay.card',
  wallet: 'dk.pay.wallet',
  transfer: 'dk.pay.transfer',
};

/** Board 4, the member panel: who, status, the three stats, the actions, the four tabs. */
export function MemberPanelView({ data, tab, readOnly, onTab, onSell, onCollect, onRefund, onEdit, onPrintCard, onLink, onPhoto, onRemovePhoto, onArchive, onUnarchive, onDelete }: MemberPanelProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const { overview, visits, payments, today } = data;
  const creditSales = data.creditSales ?? [];
  const now = Date.now();
  const { customer } = overview;
  const deleted = customer.anonymized_at !== null;
  const name = deleted ? t('dk.deletedMember') : customer.name;
  const live = overview.subscriptions.filter((s) => s.view.status !== 'voided');
  const views = live.map((s) => s.view);
  const current = pickForCheckIn(views) ?? latest(views);
  const currentSub = current === null ? undefined : live.find((s) => s.id === current.id);
  const chip = statusChip(current);
  const paid = (subscriptionId: string): number =>
    overview.payments.filter((p) => p.subscription_id === subscriptionId).reduce((sum, p) => sum + (p.kind === 'payment' ? p.amount : -p.amount), 0);

  return (
    <aside class="dk-panel" aria-labelledby="dk-mp-name">
      <div class="dk-panel-head">
        <PhotoAvatar photoId={deleted ? null : customer.photo_id} name={name} className="dk-ini huge" />
        <div class="dk-panel-who">
          <h2 id="dk-mp-name" class="dk-pname" title={name}>
            <bdi>{name}</bdi>
          </h2>
          <div class="dk-cmeta">
            <bdi dir="ltr">{customer.barcode}</bdi>
            {customer.phone === null ? null : <> · <bdi dir="ltr">{customer.phone}</bdi></>}
          </div>
          <div class="badges">
            {deleted ? null : (
              <span class={`badge ${chip.tone}`}>
                {t(chip.key)}
                {current === null ? '' : ` · ${subLine(i18n, lang, current, today, currentSub?.pkgSessions ?? null)}`}
              </span>
            )}
            {customer.archived_at === null ? null : <span class="badge">{t('dk.mp.archived')}</span>}
            {deleted || data.linkedAt === undefined || data.linkedAt === null ? null : <span class="badge ok">{t('dk.link.badge', { date: dayOfMoment(lang, data.linkedAt) })}</span>}
          </div>
        </div>
      </div>

      <dl class="dk-stats">
        <div>
          <dt>{t('dk.mp.stat.package')}</dt>
          <dd><bdi>{currentSub?.name ?? '—'}</bdi></dd>
        </div>
        <div>
          <dt>{t('dk.mp.stat.month')}</dt>
          <dd class="num">{overview.checkInsThisMonth}</dd>
        </div>
        <div class={overview.debt > 0 ? 'debt' : ''}>
          <dt>{t('dk.mp.stat.debt')}</dt>
          <dd>{overview.debt > 0 ? formatMoney(lang, overview.debt) : '—'}</dd>
        </div>
      </dl>

      {deleted ? (
        <p class="dk-note">{t('dk.mp.deleted')}</p>
      ) : (
        <div class="dk-panel-acts">
          <button type="button" class="btn sm pri" disabled={readOnly || customer.archived_at !== null} onClick={onSell}>
            {t(live.length > 0 ? 'dk.mp.sell.renew' : 'dk.mp.sell.new')} <kbd>F5</kbd>
          </button>
          <button type="button" class="btn sm" disabled={readOnly} onClick={onEdit}>
            {t('dk.mp.edit')}
          </button>
          <button type="button" class="btn sm" disabled={readOnly} onClick={onPhoto}>
            {t('dk.ph.open')}
          </button>
          {customer.photo_id === null ? null : (
            <button type="button" class="btn sm" disabled={readOnly} onClick={onRemovePhoto}>
              {t('dk.ph.remove')}
            </button>
          )}
          <button type="button" class="btn sm" onClick={onPrintCard}>
            {t('dk.card.open')}
          </button>
          {onLink === undefined || customer.archived_at !== null || (data.linkedAt !== undefined && data.linkedAt !== null) ? null : (
            <button type="button" class="btn sm" disabled={readOnly} onClick={onLink}>
              {t('dk.link.open')}
            </button>
          )}
          {customer.archived_at === null ? (
            <button type="button" class="btn sm" disabled={readOnly} onClick={onArchive}>
              {t('dk.mp.archive')}
            </button>
          ) : (
            <button type="button" class="btn sm" disabled={readOnly} onClick={onUnarchive}>
              {t('dk.mp.unarchive')}
            </button>
          )}
          <button type="button" class="btn sm danger" disabled={readOnly} onClick={onDelete}>
            {t('dk.mp.delete')}
          </button>
        </div>
      )}

      <div class="dk-tabs-u" role="tablist" aria-label={name}>
        {TABS.map((item) => (
          <button key={item.tab} type="button" role="tab" id={`dk-mp-tab-${item.tab}`} aria-selected={tab === item.tab} aria-controls="dk-mp-body" class={tab === item.tab ? 'on' : ''} onClick={() => { onTab(item.tab); }}>
            {t(item.label)}
          </button>
        ))}
      </div>
      <div id="dk-mp-body" role="tabpanel" aria-labelledby={`dk-mp-tab-${tab}`} class="dk-panel-body">
        {tab === 'subs' ? (
          overview.subscriptions.length === 0 ? (
            <p class="sub">{t('dk.mp.subs.none')}</p>
          ) : (
            <ul class="dk-subs">
              {overview.subscriptions.map((s) => {
                const sc = statusChip(s.view);
                const voided = s.view.status === 'voided';
                return (
                  <li key={s.id} class={voided || s.view.status === 'expired' ? 'past' : ''}>
                    <span class={`dot ${voided ? 'quiet' : sc.tone}`} aria-hidden="true" />
                    <div class="dk-sub-main">
                      <b>
                        <bdi>{s.name}</bdi> · <Money lang={lang} piastres={s.agreedPrice} />
                      </b>
                      <span class="dk-note-s">
                        {shortDay(lang, s.view.startDate)} → {s.view.endDate === null ? '…' : shortDay(lang, s.view.endDate)} · {voided ? t('dk.mp.voided') : subLine(i18n, lang, s.view, today, s.pkgSessions)} · {t('dk.mp.paid', { amount: formatMoney(lang, paid(s.id)) })}
                      </span>
                    </div>
                  </li>
                );
              })}
            </ul>
          )
        ) : null}
        {tab === 'payments' ? (
          <>
            {overview.debt > 0 && !deleted ? (
              <div class="dk-debt-bar" role="status">
                <span class="dk-grow">{t('dk.mp.debtLine', { amount: formatMoney(lang, overview.debt) })}</span>
                <button type="button" class="btn sm pri" disabled={readOnly || customer.archived_at !== null} onClick={onCollect}>
                  {t('dk.mp.collect')}
                </button>
              </div>
            ) : null}
            {creditSales.length === 0 ? null : (
              <ul class="dk-subs" aria-label={t('dk.mp.creditSale')}>
                {creditSales.map((sale) => (
                  <li key={sale.id} class={sale.voided ? 'past' : ''}>
                    <span class={`dot ${sale.voided ? 'warn' : 'err'}`} aria-hidden="true" />
                    <div class="dk-sub-main">
                      <b class={sale.voided ? 'struck' : ''}>{formatMoney(lang, sale.total)}</b>
                      <span class="dk-note-s">
                        {t('dk.mp.creditSale')}
                        {sale.voided ? ` · ${t('dk.mp.creditSale.voided')}` : ''} · {dayWhen(i18n, lang, now, sale.at)}
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
            )}
            {payments.length === 0 && creditSales.length === 0 ? (
              <p class="sub">{t('dk.mp.payments.none')}</p>
            ) : payments.length === 0 ? null : (
              <ul class="dk-subs">
                {payments.map((p) => {
                  const original = p.refundOf === null ? undefined : payments.find((x) => x.id === p.refundOf);
                  return (
                    <li key={p.id}>
                      <span class={`dot ${p.kind === 'payment' ? 'ok' : 'warn'}`} aria-hidden="true" />
                      <div class="dk-sub-main">
                        <b>
                          {p.kind === 'refund' ? '− ' : ''}
                          {formatMoney(lang, p.amount)}
                        </b>
                        <span class="dk-note-s">
                          {p.kind === 'refund' ? t('dk.mp.refund') : t(WHAT[p.what])} · {t(METHOD[p.method] ?? 'dk.pay.cash')} · {dayWhen(i18n, lang, now, p.at)}
                          {p.staffName === '' ? '' : ` · ${p.staffName}`}
                          {original === undefined ? '' : ` · ${t('dk.mp.refundOf', { when: shortDay(lang, original.businessDate) })}`}
                        </span>
                      </div>
                      {p.kind === 'payment' && p.refundable > 0 && !deleted ? (
                        <button type="button" class="btn sm" disabled={readOnly} aria-label={`${t('dk.mp.refund.action')}: ${formatMoney(lang, p.amount)} · ${shortDay(lang, p.businessDate)}`} onClick={() => { onRefund(p); }}>
                          {t('dk.mp.refund.action')}
                        </button>
                      ) : null}
                    </li>
                  );
                })}
              </ul>
            )}
          </>
        ) : null}
        {tab === 'visits' ? (
          visits.length === 0 ? (
            <p class="sub">{t('dk.mp.visits.none')}</p>
          ) : (
            <ul class="dk-subs">
              {visits.map((v) => {
                const rc = resultChip(v.result, v.voided);
                return (
                  <li key={v.id} class={v.voided ? 'past' : ''}>
                    <span class={`dot ${rc.tone}`} aria-hidden="true" />
                    <div class="dk-sub-main">
                      <b>{shortDay(lang, v.business_date)}</b>
                      <span class="dk-note-s">
                        <bdi>{t(rc.key)}
                        {v.overrideReason === null ? '' : ` · «${v.overrideReason}»`} · {timeOf(lang, v.at)}</bdi>
                      </span>
                    </div>
                  </li>
                );
              })}
            </ul>
          )
        ) : null}
        {tab === 'notes' ? (
          <div class="stack-sm">
            {customer.notes === null ? <p class="sub">{t('dk.mp.notes.none')}</p> : <p class="dk-notes-text" dir="auto">{customer.notes}</p>}
            {customer.birth_year === null ? null : <p class="cap">{t('dk.mp.birthYear', { year: String(customer.birth_year) })}</p>}
            {customer.gender === null ? null : <p class="cap">{t(customer.gender === 'm' ? 'dk.mf.gender.m' : 'dk.mf.gender.f')}</p>}
          </div>
        ) : null}
      </div>
      {deleted ? null : <p class="cap">{t('dk.mp.anonNote')}</p>}
    </aside>
  );
}

