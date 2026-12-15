import type { MessageKey } from '../i18n';
import type { ReportRange } from './api';

// CSV export of the Money page (owner only; docs/designs/money_reports.md §6.2).
// One file per table, UTF-8 with a BOM so Excel reads Arabic, amounts as plain
// numbers in EGP with 2 decimals, ISO dates. Every text cell is made safe against
// spreadsheet formulas (OWASP "CSV Injection"). Customer names are never in the
// report, and cash-session notes are never exported. Built in the browser.

export type CsvTable = 'days' | 'categories' | 'packages' | 'products' | 'sessions';
export const CSV_TABLES: readonly CsvTable[] = ['days', 'categories', 'packages', 'products', 'sessions'];

type T = (key: MessageKey) => string;
export type Cell = string | number;

export const BOM = '\uFEFF';
/** A leading `= + - @` or a tab, CR or LF can start a formula. */
const FORMULA = /^[=+\-@\t\r\n]/;
/** Characters that draw nothing; they may hide a formula's first character. */
const INVISIBLE_START = /^[\s\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]+/;

/** Piastres as "1250.00" (a minus kept), with integer maths only. */
export function amount(piastres: number): string {
  const abs = Math.abs(piastres);
  return `${piastres < 0 ? '-' : ''}${Math.floor(abs / 100)}.${String(abs % 100).padStart(2, '0')}`;
}

/** Text that cannot run as a formula: a `'` goes in front of a risky start. */
export function safeText(text: string): string {
  const probe = text.replace(INVISIBLE_START, '');
  return FORMULA.test(probe) || FORMULA.test(text) ? `'${text}` : text;
}

export function cell(value: Cell): string {
  // Numbers are written by the builders (never a risky start); text is made safe here.
  const text = typeof value === 'number' ? String(value) : value;
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

const money = (n: number): Cell => amount(n);
const text = (s: string | null): Cell => safeText(s ?? '');

/** A file's text from its rows: BOM, CRLF lines, every cell quoted when it needs it. */
export const joinCsv = (rows: readonly (readonly Cell[])[]): string => BOM + rows.map((row) => row.map(cell).join(',')).join('\r\n') + '\r\n';

/** The rows (header first) of a table. */
export function csvRows(table: CsvTable, report: ReportRange, t: T): Cell[][] {
  switch (table) {
    case 'days': {
      const total = report.days.reduce((a, d) => ({ in: a.in + d.in, refunds: a.refunds + d.refunds, out: a.out + d.out, net: a.net + d.net }), { in: 0, refunds: 0, out: 0, net: 0 });
      return [
        [t('rng.colDate'), t('rng.colIn'), t('rng.colRefunds'), t('rng.colOut'), t('rng.colNet')],
        ...report.days.map((d) => [d.date, money(d.in), money(d.refunds), money(d.out), money(d.net)]),
        [safeText(t('rng.total')), money(total.in), money(total.refunds), money(total.out), money(total.net)],
      ];
    }
    case 'categories':
      return [[t('rng.colCategory'), t('rng.colAmount')], ...(report.moneyOut.byCategory ?? []).map((c) => [text(c.category), money(c.amount)])];
    case 'packages':
      return [[t('rng.colPackage'), t('rng.colCount'), t('rng.colValue')], ...report.subscriptions.byPackage.map((p) => [text(p.package), p.count, money(p.value)])];
    case 'products':
      return [[t('rng.colProduct'), t('rng.colQty'), t('rng.colRevenue')], ...report.products.map((p) => [text(p.name), p.qty, money(p.revenue)])];
    case 'sessions':
      return [
        [t('rng.colBusinessDate'), t('rng.colOpened'), t('rng.colClosed'), t('rng.colStaff'), t('rng.colExpected'), t('rng.colCounted'), t('rng.colDifference'), t('rng.colFlagged')],
        ...report.cashSessions.map((s) => [s.businessDate, s.openedAt.toISOString(), s.closedAt.toISOString(), text(s.staffName), money(s.expected), money(s.counted), money(s.difference), s.flagged ? 1 : 0]),
      ];
  }
}

/** The file's text: BOM, CRLF lines. */
export function toCsv(table: CsvTable, report: ReportRange, t: T): string {
  return joinCsv(csvRows(table, report, t));
}

export const csvFileName = (table: CsvTable, report: ReportRange): string => `azm-money-${table}-${report.from}-${report.to}.csv`;

/** Hands the file to the browser. */
export function downloadCsv(name: string, content: string): void {
  const url = URL.createObjectURL(new Blob([content], { type: 'text/csv;charset=utf-8' }));
  const link = document.createElement('a');
  link.href = url;
  link.download = name;
  link.rel = 'noopener';
  document.body.appendChild(link);
  link.click();
  link.remove();
  setTimeout(() => {
    URL.revokeObjectURL(url);
  }, 1000);
}
