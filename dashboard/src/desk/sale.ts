// The numbers of the sale screen, from what the person typed: pure, so the
// screen only shows them. Money is typed in pounds and kept in piastres.
import type { Package } from '../desksync/packages';
import { quote, type Quote } from '../desksync/subscriptions';
import type { MessageKey } from '../i18n';
import { errorField, errorKey } from './errorText';
import { moneyText, parseMoney } from './format';

export type SaleField = 'start' | 'discount' | 'paid';

export interface Sale {
  /** The checked amounts (piastres), or null while the field is wrong. */
  discount: number | null;
  paid: number | null;
  /** The quote of a good package, discount and start date. */
  quote: Quote | null;
  /** What is still to pay (never negative). */
  due: number | null;
  /** The part not paid now, recorded as debt. */
  debt: number;
  /** Discount in percent of the list price, rounded. */
  pct: number;
  errors: Partial<Record<SaleField, MessageKey>>;
  /** Nothing is wrong: Confirm may run. */
  valid: boolean;
}

/** The text of the paid field when the person has not typed in it: the amount due. */
export const defaultPaidText = (due: number | null): string => (due === null ? '' : moneyText(due));

export function computeSale(pkg: Pick<Package, 'list_price' | 'days'>, limitPct: number, input: { discountText: string; paidText: string | null; startDate: string }): Sale {
  const errors: Sale['errors'] = {};
  const discount = parseMoney(input.discountText);
  if (discount === null) errors.discount = 'dk.sub.err.money';
  let made: Quote | null = null;
  try {
    made = quote(pkg, { discount_limit_pct: limitPct }, discount ?? 0, input.startDate);
  } catch (error: unknown) {
    const field = errorField(error);
    if (field === 'discount' && discount !== null) errors.discount = errorKey(error);
    else if (field === 'startDate') errors.start = errorKey(error);
    else errors.start = 'dk.err.invalid';
    if (input.startDate === '') errors.start = 'dk.err.required';
  }
  const due = made === null || errors.discount !== undefined ? null : made.agreed_price;
  const paidText = input.paidText ?? defaultPaidText(due);
  const paid = parseMoney(paidText);
  if (paid === null) errors.paid = 'dk.sub.err.money';
  else if (due !== null && paid > due) errors.paid = 'dk.err.overpaid';
  const pct = made === null || made.list_price === 0 ? 0 : Math.round((made.discount * 100) / made.list_price);
  const debt = due === null || paid === null || errors.paid !== undefined ? 0 : Math.max(0, due - paid);
  return { discount, paid, quote: made, due, debt, pct, errors, valid: made !== null && Object.keys(errors).length === 0 };
}
