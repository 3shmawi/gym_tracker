import { StateBlock } from '../ui/states';
import { Icon } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { Package } from '../desksync/packages';
import { formatMoney, shortDay } from './format';
import type { Sale } from './sale';
import { LoadingBlock, PageError } from './StateViews';

export type PayMethod = 'cash' | 'card' | 'wallet';
export type SellFieldName = 'start' | 'coach' | 'discount' | 'paid';

const METHODS: { method: PayMethod; label: MessageKey }[] = [
  { method: 'cash', label: 'dk.pay.cash' },
  { method: 'card', label: 'dk.pay.card' },
  { method: 'wallet', label: 'dk.pay.wallet' },
];

/** The freeze / extend / void cards: only for a member with a current (active or frozen) subscription. */
export interface CurrentSubView {
  frozen: boolean;
  used: number;
  max: number;
  /** The Freeze button asks for the owner PIN first (the free days are used up). */
  freezeNeedsOwner: boolean;
}

export interface SellFormProps {
  customer: { name: string; barcode: string };
  renew: boolean;
  packages: Package[];
  packageId: string;
  startDate: string;
  coach: string;
  discountText: string;
  method: PayMethod;
  paidText: string;
  sale: Sale;
  /** The package picked (for the summary). */
  pkg: Package;
  limitPct: number;
  /** The person at the counter may give a discount above the limit. */
  canApproveDiscount: boolean;
  /** The owner approved the discount on this page. */
  approved: boolean;
  /** Errors from the write that belong to a field, and one that belongs to none. */
  fieldErrors: Partial<Record<SellFieldName, MessageKey>>;
  error: MessageKey | null;
  busy: boolean;
  readOnly: boolean;
  current: CurrentSubView | null;
  voidReason: string;
  voidError: MessageKey | null;
  onPackage: (id: string) => void;
  onStart: (value: string) => void;
  onCoach: (value: string) => void;
  onDiscount: (value: string) => void;
  onMethod: (method: PayMethod) => void;
  onPaid: (value: string) => void;
  onConfirm: () => void;
  onOwnerPin: () => void;
  onFreeze: () => void;
  onUnfreeze: () => void;
  onExtend: () => void;
  onVoidReason: (value: string) => void;
  onVoid: () => void;
}

export type SellState =
  | { kind: 'loading' }
  | { kind: 'error' }
  | { kind: 'missing' }
  | { kind: 'noPackages'; owner: boolean }
  | { kind: 'ready'; form: SellFormProps };

export interface SubscriptionViewProps {
  state: SellState;
  onBack: () => void;
  onRetry: () => void;
  onAddPackage: () => void;
}

/** Board 5: sell or renew a subscription (package, start, coach, discount, payment) beside the summary. */
export function SubscriptionView({ state, onBack, onRetry, onAddPackage }: SubscriptionViewProps) {
  const { t } = useI18n();
  let body;
  if (state.kind === 'loading') body = <LoadingBlock />;
  else if (state.kind === 'error') body = <PageError onRetry={onRetry} />;
  else if (state.kind === 'missing') {
    body = (
      <StateBlock icon="alert" tone="err" title={t('dk.sub.missing.title')}>
        <p class="sub">{t('dk.sub.missing.body')}</p>
      </StateBlock>
    );
  } else if (state.kind === 'noPackages') {
    body = (
      <StateBlock icon="plus" title={t('dk.sub.noPackages.title')}>
        {state.owner ? (
          <>
            <p class="sub">{t('dk.sub.noPackages.owner')}</p>
            <button type="button" class="btn pri" onClick={onAddPackage}>
              {t('dk.sub.noPackages.add')}
            </button>
          </>
        ) : (
          <p class="sub">{t('dk.sub.noPackages.staff')}</p>
        )}
      </StateBlock>
    );
  } else body = <SellForm {...state.form} />;
  return (
    <div class="dk-sell">
      <div>
        <button type="button" class="dk-link dk-back" onClick={onBack}>
          <Icon name="chevronLeft" />
          {t('dk.back')} <kbd>Esc</kbd>
        </button>
      </div>
      {body}
    </div>
  );
}

function SellForm(props: SellFormProps) {
  const { t, lang } = useI18n();
  const { customer, sale, pkg, readOnly, busy, current, fieldErrors } = props;
  const q = sale.quote;
  const errorOf = (field: SellFieldName): MessageKey | undefined => {
    const own = field === 'coach' ? undefined : sale.errors[field];
    return own ?? fieldErrors[field];
  };
  const aria = (field: SellFieldName) => ({ 'aria-invalid': errorOf(field) !== undefined, 'aria-describedby': errorOf(field) === undefined ? undefined : `dk-sell-${field}-err` });
  const fieldError = (field: SellFieldName) => {
    const key = errorOf(field);
    return key === undefined ? null : (
      <p id={`dk-sell-${field}-err`} class="errt">
        {t(key)}
      </p>
    );
  };
  const methodLabel = t(METHODS.find((m) => m.method === props.method)?.label ?? 'dk.pay.cash');
  const over = q?.overLimit === true;

  return (
    <>
      <header class="dk-pagehead">
        <div>
          <p class="dk-kicker">
            <span dir="auto">{customer.name}</span> · <bdi dir="ltr">{customer.barcode}</bdi>
          </p>
          <h1 class="dk-title">
            {t(props.renew ? 'dk.sub.titleRenew1' : 'dk.sub.titleNew1')} <span class="acc">{t(props.renew ? 'dk.sub.titleRenew2' : 'dk.sub.titleNew2')}</span>
          </h1>
        </div>
      </header>
      {readOnly ? <p class="dk-note">{t('dk.readOnly')}</p> : null}
      <div class="dk-sell-grid">
        <form
          id="dk-sell-form"
          class="dk-sell-main"
          noValidate
          onSubmit={(event) => {
            event.preventDefault();
            props.onConfirm();
          }}
        >
          <fieldset class="dk-fieldset" disabled={readOnly}>
            <legend>{t('dk.sub.package')}</legend>
            <div class="dk-pkgs">
              {props.packages.map((p) => (
                <button key={p.id} type="button" class="dk-pkg" aria-pressed={p.id === props.packageId} onClick={() => { props.onPackage(p.id); }}>
                  <b dir="auto">{p.name}</b>
                  <span class="dk-pkg-meta">{p.sessions === null ? t('dk.sub.pkgMetaOpen', { days: p.days }) : t('dk.sub.pkgMeta', { days: p.days, sessions: p.sessions })}</span>
                  <span class="dk-pkg-price">{formatMoney(lang, p.list_price)}</span>
                </button>
              ))}
            </div>
          </fieldset>

          <div class="dk-sell-row">
            <div class="field">
              <label for="dk-sell-start">{t('dk.sub.starts')}</label>
              <input id="dk-sell-start" class={`in${errorOf('start') === undefined ? '' : ' bad'}`} type="date" dir="ltr" required disabled={readOnly} value={props.startDate} onInput={(e) => { props.onStart(e.currentTarget.value); }} {...aria('start')} />
              {fieldError('start')}
            </div>
            <div class="field">
              <label for="dk-sell-coach">{t('dk.sub.coach')}</label>
              <input id="dk-sell-coach" class={`in${errorOf('coach') === undefined ? '' : ' bad'}`} dir="auto" autoComplete="off" disabled={readOnly} value={props.coach} onInput={(e) => { props.onCoach(e.currentTarget.value); }} {...aria('coach')} />
              {fieldError('coach')}
            </div>
            <div class="field">
              <label for="dk-sell-discount">{t('dk.sub.discount')}</label>
              <input id="dk-sell-discount" class={`in${errorOf('discount') === undefined && !over ? '' : ' bad'}`} dir="ltr" inputMode="decimal" autoComplete="off" disabled={readOnly} value={props.discountText} onInput={(e) => { props.onDiscount(e.currentTarget.value); }} {...aria('discount')} />
              {fieldError('discount')}
            </div>
          </div>

          {over ? (
            props.approved ? (
              <p class="dk-approved" role="status">
                {t('dk.sub.discount.approved')}
              </p>
            ) : props.canApproveDiscount ? (
              <p class="dk-warn-strip" role="status">
                {t('dk.sub.discount.overOk', { pct: sale.pct, limit: props.limitPct })}
              </p>
            ) : (
              <div class="dk-warn-strip" role="alert">
                <span class="dk-grow">{t('dk.sub.discount.over', { pct: sale.pct, limit: props.limitPct })}</span>
                <button type="button" class="btn sm" disabled={readOnly} onClick={props.onOwnerPin}>
                  {t('dk.sub.ownerPin')}
                </button>
              </div>
            )
          ) : null}

          <fieldset class="dk-fieldset" disabled={readOnly}>
            <legend>{t('dk.sub.payment')}</legend>
            <div class="seg dk-methods">
              {METHODS.map((m) => (
                <button key={m.method} type="button" class={props.method === m.method ? 'on' : ''} aria-pressed={props.method === m.method} onClick={() => { props.onMethod(m.method); }}>
                  {t(m.label)}
                </button>
              ))}
            </div>
            <div class="field dk-paid">
              <label for="dk-sell-paid">{t('dk.sub.paidNow')}</label>
              <input id="dk-sell-paid" class={`in${errorOf('paid') === undefined ? '' : ' bad'}`} dir="ltr" inputMode="decimal" autoComplete="off" value={props.paidText} onInput={(e) => { props.onPaid(e.currentTarget.value); }} {...aria('paid')} />
              {fieldError('paid')}
            </div>
            {sale.debt > 0 ? <p class="errt dk-debt-line">{t('dk.sub.debtLine', { amount: formatMoney(lang, sale.debt) })}</p> : null}
          </fieldset>
        </form>

        <aside class="dk-sell-side">
          <section class="dk-sum ink" aria-labelledby="dk-sum-h">
            <h2 id="dk-sum-h" class="dk-sum-h">
              {t('dk.sub.summary')}
            </h2>
            {q === null ? (
              <p class="dk-sum-foot">—</p>
            ) : (
              <>
                <dl class="dk-sum-rows">
                  <div class="dk-sum-row">
                    <dt dir="auto">{pkg.name}</dt>
                    <dd>{formatMoney(lang, q.list_price)}</dd>
                  </div>
                  {q.discount > 0 ? (
                    <div class="dk-sum-row warn">
                      <dt>
                        {t('dk.sub.sum.discount', { pct: sale.pct })}
                        {over ? ` ${t('dk.sub.sum.ownerApproval')}` : ''}
                      </dt>
                      <dd>− {formatMoney(lang, q.discount)}</dd>
                    </div>
                  ) : null}
                </dl>
                <hr class="dk-sum-line" />
                <dl class="dk-sum-rows">
                  <div class="dk-sum-row due">
                    <dt>{t('dk.sub.sum.due')}</dt>
                    <dd>{formatMoney(lang, q.agreed_price)}</dd>
                  </div>
                  <div class="dk-sum-row">
                    <dt>{t('dk.sub.sum.paid', { method: methodLabel })}</dt>
                    <dd>{sale.paid === null ? '—' : formatMoney(lang, sale.paid)}</dd>
                  </div>
                  {sale.debt > 0 ? (
                    <div class="dk-sum-row err">
                      <dt>{t('dk.sub.sum.debt')}</dt>
                      <dd>{formatMoney(lang, sale.debt)}</dd>
                    </div>
                  ) : null}
                </dl>
                <p class="dk-sum-foot">{t('dk.sub.sum.period', { start: shortDay(lang, props.startDate), end: shortDay(lang, q.endDate) })}</p>
              </>
            )}
          </section>
          {props.error === null ? null : (
            <p class="errt dk-confirm-err" role="alert">
              {t(props.error)}
            </p>
          )}
          <button type="submit" form="dk-sell-form" class="btn pri block dk-confirm" disabled={busy || readOnly || !sale.valid}>
            {t('dk.sub.confirm')} <kbd>Ctrl ↵</kbd>
          </button>

          {current === null ? null : (
            <>
              <section class="dk-aside-card" aria-labelledby="dk-fz-h">
                <h2 id="dk-fz-h" class="dk-h3">
                  {t('dk.sub.freeze.title')}
                </h2>
                <p class="cap">{t('dk.sub.freeze.used', { used: current.used, max: current.max })}</p>
                <div class="acts-row">
                  {current.frozen ? (
                    <button type="button" class="btn sm" disabled={readOnly} onClick={props.onUnfreeze}>
                      {t('dk.sub.freeze.undo')}
                    </button>
                  ) : (
                    <button type="button" class="btn sm" disabled={readOnly} onClick={props.onFreeze}>
                      {t(current.freezeNeedsOwner ? 'dk.sub.freeze.doOwner' : 'dk.sub.freeze.do')}
                    </button>
                  )}
                  <button type="button" class="btn sm" disabled={readOnly} onClick={props.onExtend}>
                    {t('dk.sub.extend')}
                  </button>
                </div>
              </section>
              <form
                class="dk-aside-card danger"
                aria-labelledby="dk-void-h"
                noValidate
                onSubmit={(event) => {
                  event.preventDefault();
                  props.onVoid();
                }}
              >
                <h2 id="dk-void-h" class="dk-h3">
                  {t('dk.sub.void.title')}
                </h2>
                <div class="field">
                  <label for="dk-void-reason">{t('dk.sub.void.reason')}</label>
                  <input id="dk-void-reason" class={`in${props.voidError === null ? '' : ' bad'}`} dir="auto" autoComplete="off" disabled={readOnly} value={props.voidReason} onInput={(e) => { props.onVoidReason(e.currentTarget.value); }} aria-invalid={props.voidError !== null} aria-describedby={props.voidError === null ? undefined : 'dk-void-err'} />
                  {props.voidError === null ? null : (
                    <p id="dk-void-err" class="errt">
                      {t(props.voidError)}
                    </p>
                  )}
                </div>
                <button type="submit" class="btn sm danger" disabled={readOnly}>
                  {t('dk.sub.void.button')}
                </button>
              </form>
            </>
          )}
        </aside>
      </div>
    </>
  );
}
