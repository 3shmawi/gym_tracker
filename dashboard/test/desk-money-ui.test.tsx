import { describe, expect, it } from 'vitest';
import { render } from 'preact';
import { Money } from '../src/desk/Money';
import { insertRange } from '../src/desk/waInsert';
import { keepTogether, shortOf, stockText } from '../src/desk/SalesView';
import { PREVIEW_NAME } from '../src/desk/SettingsView';
import { ar } from '../src/i18n/ar';

const html = (node: preact.VNode): HTMLElement => {
  const host = document.createElement('div');
  render(node, host);
  return host;
};

describe('Money', () => {
  it('puts the number first, then the unit, and isolates only the number', () => {
    const arabic = html(<Money lang="ar" piastres={85_000} />);
    expect(arabic.textContent).toBe('850 ج.م');
    expect(arabic.querySelector('.money')?.getAttribute('dir')).toBeNull();
    expect(arabic.querySelector('bdi')?.getAttribute('dir')).toBe('ltr');
    expect(html(<Money lang="en" piastres={85_000} />).textContent).toBe('850 EGP');
  });
  it('keeps the sign with the number', () => {
    const neg = html(<Money lang="ar" piastres={-6_000} />);
    expect(neg.querySelector('bdi')?.textContent.replace('\u200e', '')).toBe('-60');
    expect(html(<Money lang="en" piastres={-6_000} signed />).querySelector('bdi')?.textContent).toBe('−60');
    expect(html(<Money lang="en" piastres={1_000} signed />).querySelector('bdi')?.textContent).toBe('+10');
    expect(html(<Money lang="en" piastres={5_000} out />).querySelector('bdi')?.textContent).toBe('-50');
    expect(html(<Money lang="en" piastres={5_000} bare />).textContent).toBe('50');
  });
});

describe('stock and shortfall', () => {
  it('stockText says "short" below zero, "out" at zero', () => {
    expect(stockText({ stock: -1, low: true })).toEqual({ key: 'dk.sale.stock.short', n: 1, tone: 'short' });
    expect(stockText({ stock: 0, low: true }).tone).toBe('out');
    expect(stockText({ stock: 7, low: false }).tone).toBe('ok');
  });
  it('shortOf is the exact missing amount', () => {
    expect(shortOf({ qty: 6, stock: 5 })).toBe(1);
    expect(shortOf({ qty: 3, stock: 0 })).toBe(3);
    expect(shortOf({ qty: 3, stock: -2 })).toBe(3);
    expect(shortOf({ qty: 3, stock: 3 })).toBe(0);
  });
  it('keeps a number and a short unit together', () => {
    expect(keepTogether('Whey 300 g')).toBe('Whey 300\u00A0g');
    expect(keepTogether('Water')).toBe('Water');
  });
});

describe('chip insert position', () => {
  const v = 'Hi {name}, bye';
  it('goes to the end when the box was never focused', () => {
    expect(insertRange(v, null)).toEqual({ start: v.length, end: v.length });
  });
  it('goes at the caret', () => {
    expect(insertRange(v, { start: 2, end: 2 })).toEqual({ start: 2, end: 2 });
  });
  it('moves a caret inside a token to after its brace', () => {
    expect(insertRange(v, { start: 6, end: 6 })).toEqual({ start: 9, end: 9 });
  });
  it('grows a selection that cuts through a token', () => {
    expect(insertRange(v, { start: 5, end: 12 })).toEqual({ start: 3, end: 12 });
    expect(insertRange(v, { start: 1, end: 6 })).toEqual({ start: 1, end: 9 });
  });
});

describe('copy', () => {
  it('spells the app name with the right letters in Arabic', () => {
    expect(Object.values(ar).some((text) => text.includes('أزم'))).toBe(false);
  });
  it('the template preview name is one realistic name', () => {
    expect(PREVIEW_NAME.ar).toBe('محمد عبد الرحمن');
    expect(PREVIEW_NAME.en).toBe('Mohamed Abdelrahman');
  });
});

import { translate } from '../src/i18n';

describe('plurals', () => {
  it('Arabic operations: none, one, two, 3-10, 11 and more', () => {
    const at = (n: number): string => translate('ar', 'dk.cash.ops', { n });
    expect(at(0)).toBe('مفيش عمليات في الوردية');
    expect(at(1)).toBe('عملية واحدة في الوردية');
    expect(at(2)).toBe('عمليتين في الوردية');
    expect(at(5)).toBe('5 عمليات في الوردية');
    expect(at(11)).toBe('11 عملية في الوردية');
    expect(at(100)).toBe('100 عملية في الوردية');
  });
  it('English says 1 operation and 5 operations', () => {
    expect(translate('en', 'dk.cash.ops', { n: 1 })).toBe('1 operation in this shift');
    expect(translate('en', 'dk.cash.ops', { n: 5 })).toBe('5 operations in this shift');
    expect(translate('en', 'dk.sub.daysLeft', { n: 1 })).toBe('1 day left');
  });
  it('Arabic days', () => {
    expect(translate('ar', 'dk.sub.daysLeft', { n: 2 })).toBe('باقي يومين');
    expect(translate('ar', 'dk.sub.daysLeft', { n: 4 })).toBe('باقي 4 أيام');
    expect(translate('ar', 'dk.sub.daysLeft', { n: 20 })).toBe('باقي 20 يوم');
  });
});
