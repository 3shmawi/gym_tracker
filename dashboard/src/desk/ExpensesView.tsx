import type { ComponentChildren } from 'preact';
import { useI18n, type MessageKey } from '../i18n';
import { EXPENSE_CATEGORIES, type ExpenseList, type ExpensePeriod } from '../desksync/expenses';
import type { ProductStock } from '../desksync/products';
import { StateBlock } from '../ui/states';
import { dayWhen, formatMoney, parseMoney } from './format';
import { Money } from './Money';

export const CATEGORY_LABEL: Record<string, MessageKey> = {
  cleaning: 'dk.exp.cat.cleaning',
  maintenance: 'dk.exp.cat.maintenance',
  salaries: 'dk.exp.cat.salaries',
  utilities: 'dk.exp.cat.utilities',
  rent: 'dk.exp.cat.rent',
  other: 'dk.exp.cat.other',
  stock_purchase: 'dk.exp.cat.stock_purchase',
};
export const categoryLabel = (category: string): MessageKey => CATEGORY_LABEL[category] ?? 'dk.exp.cat.other';

const PERIODS: { period: ExpensePeriod; label: MessageKey; sum: MessageKey }[] = [
  { period: 'today', label: 'dk.exp.tab.today', sum: 'dk.exp.sum.today' },
  { period: 'week', label: 'dk.exp.tab.week', sum: 'dk.exp.sum.week' },
  { period: 'month', label: 'dk.exp.tab.month', sum: 'dk.exp.sum.month' },
];

export interface ExpenseForm {
  category: string;
  amountText: string;
  fromDrawer: boolean;
  note: string;
  /** The message and the field it belongs to (`amount`, `note`, or none). */
  error: { key: MessageKey; field: 'amount' | 'note' | null } | null;
  busy: boolean;
}

/** The "buy stock" card: what is typed, and what went wrong. */
export interface PurchaseForm {
  productId: string;
  qtyText: string;
  /** Pounds per unit, as typed. */
  unitText: string;
  fromDrawer: boolean;
  error: { key: MessageKey; field: 'product' | 'qty' | 'unit' | null } | null;
  busy: boolean;
  /** Piastres: quantity times unit price, or null while a field is wrong. */
  total: number | null;
}

export interface ExpensesViewProps {
  period: ExpensePeriod;
  list: ExpenseList;
  now: number;
  form: ExpenseForm;
  /** Piastres the open shift's drawer holds now (never below 0); null with no shift open. */
  drawerHave?: number | null;
  purchase: PurchaseForm;
  products: ProductStock[];
  readOnly: boolean;
  onPeriod: (period: ExpensePeriod) => void;
  onCategory: (category: string) => void;
  onAmount: (value: string) => void;
  onDrawer: (value: boolean) => void;
  onNote: (value: string) => void;
  onSubmit: () => void;
  onVoid: (id: string) => void;
  onPurchase: (patch: Partial<Pick<PurchaseForm, 'productId' | 'qtyText' | 'unitText' | 'fromDrawer'>>) => void;
  onBuy: () => void;
}

/** Board Expenses: the period, three numbers, the table and the new-expense form. */
export function ExpensesView({ period, list, now, form, drawerHave = null, purchase, products, readOnly, onPeriod, onCategory, onAmount, onDrawer, onNote, onSubmit, onVoid, onPurchase, onBuy }: ExpensesViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const typed = form.fromDrawer && drawerHave !== null ? parseMoney(form.amountText) : null;
  const drawerShort = typed !== null && drawerHave !== null && typed > drawerHave ? { have: drawerHave, short: typed - drawerHave } : null;
  const current = PERIODS.find((p) => p.period === period) ?? PERIODS[0];
  const [first = '', ...rest] = t('dk.exp.title').split(' ');
  const fieldError = (field: 'amount' | 'note', id: string): ComponentChildren =>
    form.error?.field === field ? (
      <p id={id} class="errt" role="alert">
        {t(form.error.key)}
      </p>
    ) : null;

  return (
    <div class="dk-exp">
      <section class="dk-exp-main" aria-label={t('dk.exp.list')}>
        <div class="dk-pagehead">
          <h1 class="dk-title">
            {first} <span class="acc">{rest.join(' ')}</span>
          </h1>
          <div class="seg" role="group" aria-label={t('dk.exp.period')}>
            {PERIODS.map((p) => (
              <button key={p.period} type="button" class={period === p.period ? 'on' : ''} aria-pressed={period === p.period} onClick={() => { onPeriod(p.period); }}>
                {t(p.label)}
              </button>
            ))}
          </div>
        </div>

        <section class="dk-kpis" aria-label={t('dk.exp.numbers')}>
          <div class="dk-kpi">
            <div class="k">{t(current?.sum ?? 'dk.exp.sum.month')}</div>
            <div class="v"><Money lang={lang} piastres={list.totals.expenses} /></div>
          </div>
          <div class="dk-kpi">
            <div class="k">{t('dk.exp.purchases')}</div>
            <div class="v"><Money lang={lang} piastres={list.totals.purchases} /></div>
          </div>
          <div class="dk-kpi ink">
            <div class="k">{t('dk.exp.biggest')}</div>
            <div class="v dk-kpi-text">{list.totals.biggest === null ? <span class="dk-quiet">{t('dk.none')}</span> : t(categoryLabel(list.totals.biggest))}</div>
          </div>
        </section>

        {list.rows.length === 0 ? (
          <section class="dk-card-s">
            <StateBlock icon="info" title={t('dk.exp.none.title')}>
              <p class="sub">{t('dk.exp.none.body')}</p>
            </StateBlock>
          </section>
        ) : (
          <div class="dk-tablebox">
            <table class="dk-table exp">
              <thead>
                <tr>
                  <th scope="col">{t('dk.exp.col.item')}</th>
                  <th scope="col">{t('dk.exp.col.type')}</th>
                  <th scope="col">{t('dk.exp.col.who')}</th>
                  <th scope="col">{t('dk.exp.col.drawer')}</th>
                  <th scope="col">{t('dk.exp.col.amount')}</th>
                  <th scope="col" class="act">
                    <span class="sr-only">{t('dk.exp.col.actions')}</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                {list.rows.map((row) => {
                  const item = row.note ?? t(categoryLabel(row.category));
                  return (
                    <tr key={row.id} class={row.voided ? 'voided' : ''}>
                      <th scope="row" dir="auto" class={row.voided ? 'struck' : ''}>
                        {item}
                      </th>
                      <td>
                        <span class={`badge ${row.voided ? 'err' : row.category === 'stock_purchase' ? 'keep' : ''}`}>{t(row.voided ? 'dk.exp.voided' : categoryLabel(row.category))}</span>
                      </td>
                      <td class="dk-quiet">
                        <bdi>{row.staffName}</bdi> · {dayWhen(i18n, lang, now, row.at)}
                      </td>
                      <td>{t(row.fromDrawer ? 'dk.exp.yes' : 'dk.exp.no')}</td>
                      <td class={row.voided ? 'struck' : ''}>
                        <Money lang={lang} piastres={row.amount} />
                      </td>
                      <td class="act">
                        {row.voided ? null : (
                          <button type="button" class="btn sm danger" disabled={readOnly} aria-label={`${t('dk.exp.void')}: ${item}`} onClick={() => { onVoid(row.id); }}>
                            {t('dk.exp.void')}
                          </button>
                        )}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <aside class="dk-exp-side">
        <form
          class="dk-card-s dk-exp-form"
          aria-labelledby="dk-exp-new-h"
          onSubmit={(event) => {
            event.preventDefault();
            onSubmit();
          }}
        >
          <h2 id="dk-exp-new-h" class="h2">
            {t('dk.exp.new')}
          </h2>
          <fieldset class="dk-fieldset" disabled={readOnly}>
            <div class="field">
              <label for="dk-exp-category">{t('dk.exp.f.category')}</label>
              <select id="dk-exp-category" class="in" value={form.category} onChange={(e) => { onCategory(e.currentTarget.value); }}>
                {EXPENSE_CATEGORIES.map((c) => (
                  <option key={c} value={c} selected={form.category === c}>
                    {t(categoryLabel(c))}
                  </option>
                ))}
              </select>
            </div>
            <div class="field">
              <label for="dk-exp-amount">{t('dk.exp.f.amount')}</label>
              <input id="dk-exp-amount" class={`in dk-money-in${form.error?.field === 'amount' ? ' bad' : ''}`} dir="ltr" inputMode="decimal" autoComplete="off" value={form.amountText} aria-invalid={form.error?.field === 'amount'} aria-describedby={form.error?.field === 'amount' ? 'dk-exp-amount-err' : undefined} onInput={(e) => { onAmount(e.currentTarget.value); }} />
              {fieldError('amount', 'dk-exp-amount-err')}
              {drawerShort === null ? null : (
                <p class="errt dk-exp-short" role="status">
                  {t('dk.exp.drawerShort', { have: formatMoney(lang, drawerShort.have), short: formatMoney(lang, drawerShort.short) })}
                </p>
              )}
            </div>
            <label class="dk-check" for="dk-exp-drawer">
              <input id="dk-exp-drawer" type="checkbox" checked={form.fromDrawer} onChange={(e) => { onDrawer(e.currentTarget.checked); }} />
              <span>{t('dk.exp.f.drawer')}</span>
            </label>
            <div class="field">
              <label for="dk-exp-note">{t('dk.exp.f.note')}</label>
              <input id="dk-exp-note" class={`in${form.error?.field === 'note' ? ' bad' : ''}`} autoComplete="off" value={form.note} aria-invalid={form.error?.field === 'note'} aria-describedby={form.error?.field === 'note' ? 'dk-exp-note-err' : undefined} onInput={(e) => { onNote(e.currentTarget.value); }} />
              {fieldError('note', 'dk-exp-note-err')}
            </div>
            {form.error !== null && form.error.field === null ? (
              <p class="errt" role="alert">
                {t(form.error.key)}
              </p>
            ) : null}
            <button type="submit" class="btn pri dk-exp-submit" disabled={form.busy}>
              {t('dk.exp.f.submit')}
            </button>
          </fieldset>
        </form>
        <form
          class="dk-pur ink"
          aria-labelledby="dk-pur-h"
          onSubmit={(event) => {
            event.preventDefault();
            onBuy();
          }}
        >
          <h2 id="dk-pur-h">{t('dk.pur.title')}</h2>
          <p class="sub">{t('dk.pur.note')}</p>
          {products.length === 0 ? (
            <p class="sub">{t('dk.pur.none')}</p>
          ) : (
            <fieldset class="dk-fieldset" disabled={readOnly}>
              <div class="dk-pur-row">
                <div class="field">
                  <label for="dk-pur-product">{t('dk.pur.product')}</label>
                  <select id="dk-pur-product" class={`in${purchase.error?.field === 'product' ? ' bad' : ''}`} value={purchase.productId} onChange={(e) => { onPurchase({ productId: e.currentTarget.value }); }}>
                    <option value="" selected={purchase.productId === ''}>
                      {t('dk.pur.choose')}
                    </option>
                    {products.map((p) => (
                      <option key={p.id} value={p.id} selected={purchase.productId === p.id}>
                        {p.name}
                      </option>
                    ))}
                  </select>
                </div>
                <div class="field">
                  <label for="dk-pur-qty">{t('dk.pur.qty')}</label>
                  <input id="dk-pur-qty" class={`in dk-money-in${purchase.error?.field === 'qty' ? ' bad' : ''}`} dir="ltr" inputMode="numeric" autoComplete="off" value={purchase.qtyText} onInput={(e) => { onPurchase({ qtyText: e.currentTarget.value }); }} />
                </div>
                <div class="field">
                  <label for="dk-pur-unit">{t('dk.pur.unit')}</label>
                  <input id="dk-pur-unit" class={`in dk-money-in${purchase.error?.field === 'unit' ? ' bad' : ''}`} dir="ltr" inputMode="decimal" autoComplete="off" value={purchase.unitText} onInput={(e) => { onPurchase({ unitText: e.currentTarget.value }); }} />
                </div>
              </div>
              <label class="dk-check" for="dk-pur-drawer">
                <input id="dk-pur-drawer" type="checkbox" checked={purchase.fromDrawer} onChange={(e) => { onPurchase({ fromDrawer: e.currentTarget.checked }); }} />
                <span>{t('dk.exp.f.drawer')}</span>
              </label>
              {purchase.error === null ? null : (
                <p class="errt" role="alert">
                  {t(purchase.error.key)}
                </p>
              )}
              <div class="dk-pur-foot">
                <span>
                  {t('dk.pur.total')} <b>{purchase.total === null ? '—' : <Money lang={lang} piastres={purchase.total} />}</b>
                </span>
                <button type="submit" class="btn pri" disabled={purchase.busy}>
                  {t('dk.pur.submit')}
                </button>
              </div>
            </fieldset>
          )}
        </form>
      </aside>
    </div>
  );
}
