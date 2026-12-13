import type { ComponentChildren } from 'preact';
import { useI18n, type MessageKey } from '../i18n';
import { EXPENSE_CATEGORIES, type ExpenseList, type ExpensePeriod } from '../desksync/expenses';
import { StateBlock } from '../ui/states';
import { dayWhen, formatMoney } from './format';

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

export interface ExpensesViewProps {
  period: ExpensePeriod;
  list: ExpenseList;
  now: number;
  form: ExpenseForm;
  readOnly: boolean;
  onPeriod: (period: ExpensePeriod) => void;
  onCategory: (category: string) => void;
  onAmount: (value: string) => void;
  onDrawer: (value: boolean) => void;
  onNote: (value: string) => void;
  onSubmit: () => void;
  onVoid: (id: string) => void;
}

/** Board Expenses: the period, three numbers, the table and the new-expense form. */
export function ExpensesView({ period, list, now, form, readOnly, onPeriod, onCategory, onAmount, onDrawer, onNote, onSubmit, onVoid }: ExpensesViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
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
            <div class="v num">{formatMoney(lang, list.totals.expenses)}</div>
          </div>
          <div class="dk-kpi">
            <div class="k">{t('dk.exp.purchases')}</div>
            <div class="v num">{formatMoney(lang, list.totals.purchases)}</div>
          </div>
          <div class="dk-kpi ink">
            <div class="k">{t('dk.exp.biggest')}</div>
            <div class="v dk-kpi-text">{list.totals.biggest === null ? '—' : t(categoryLabel(list.totals.biggest))}</div>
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
                  <th scope="col" class="end">
                    {t('dk.exp.col.amount')}
                  </th>
                  <th scope="col">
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
                      <td class={`end num${row.voided ? ' struck' : ''}`}>{formatMoney(lang, row.amount)}</td>
                      <td class="end">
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
      </aside>
    </div>
  );
}
