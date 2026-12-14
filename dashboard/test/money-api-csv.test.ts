import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { DeskOwnerRepository, toReportRange } from '../src/desk-owner/api';
import { amount, csvFileName, csvRows, safeText, toCsv, CSV_TABLES } from '../src/desk-owner/reportCsv';
import { translate, type MessageKey } from '../src/i18n';
import { range, rawRange } from './moneyFixtures';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const t = (key: MessageKey) => translate('en', key);
const ta = (key: MessageKey) => translate('ar', key);

function fake(answer: { data?: unknown; error?: unknown } = {}) {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>]) => Promise.resolve({ data: answer.data ?? null, error: answer.error ?? null }));
  return { rpc, repo: new DeskOwnerRepository({ rpc } as unknown as SupabaseClient) };
}

describe('report_range parsing', () => {
  it('parses an owner reply', () => {
    const r = toReportRange(rawRange());
    expect(r).toMatchObject({ from: '2026-11-01', to: '2026-11-30', timeZone: 'Africa/Cairo', net: -100_800, cashSessionsTruncated: false });
    expect(r.moneyIn.byMethod).toEqual({ cash: 87_000, card: 15_000, wallet: 1_000, transfer: 2_700 });
    expect(r.moneyOut.byCategory).toHaveLength(4);
    expect(r.days).toHaveLength(30);
    expect(r.cashSessions[0]).toMatchObject({ staffName: 'Sara', difference: 2_000, flagged: true, note: 'forgot to close' });
    expect(r.cashSessions[0]?.openedAt).toEqual(new Date('2026-11-20T07:00:00Z'));
    expect(r.previous).toMatchObject({ moneyIn: 65_700, net: -35_300 });
  });
  it('parses a captain reply: no categories, no notes (the keys are absent)', () => {
    const r = toReportRange(rawRange({}, false));
    expect(r.moneyOut.byCategory).toBeNull();
    expect(r.cashSessions.every((s) => s.note === undefined)).toBe(true);
  });
  it('accepts a null previous range and a null as_of', () => {
    const r = toReportRange(rawRange({ previous: null, as_of: null }));
    expect(r.previous).toBeNull();
    expect(r.asOf).toBeNull();
  });
  it('turns a reply of the wrong shape into bad_reply, never a crash', () => {
    const wrong: Record<string, unknown>[] = [
      { days: [] },
      { days: 'x' },
      { net: '5' },
      { net: 1.5 },
      { from: '2026-13-45' },
      { from: 5 },
      { time_zone: '' },
      { money_in: null },
      { money_in: { total: -1, subscriptions: 0, sales: 0, collections: 0, by_method: {} } },
      { subscriptions: { count: 1 } },
      { products: [{ name: 5, qty: 1, revenue: 1 }] },
      { cash_sessions: [{ opened_at: 'yesterday' }] },
      { cash_sessions: [{ ...(rawRange().cash_sessions as object[])[0], flagged: 'yes' }] },
      { previous: { from: '2026-10-01' } },
      { money_out: { total: 1, stock_purchases: 0, by_category: [{ category: 3, amount: 1 }] } },
    ];
    for (const over of wrong) expect(() => toReportRange(rawRange(over)), JSON.stringify(over).slice(0, 60)).toThrow();
    for (const raw of [null, 'x', 5, [], undefined]) expect(() => toReportRange(raw)).toThrow();
  });
  it('cuts long text and caps the lists', () => {
    const long = 'x'.repeat(500);
    const r = toReportRange(
      rawRange({
        products: Array.from({ length: 30 }, () => ({ name: long, qty: 1, revenue: 1 })),
        cash_sessions: [{ ...(rawRange().cash_sessions as object[])[0], staff_name: long, note: long }],
      }),
    );
    expect(r.products).toHaveLength(10);
    expect(r.products[0]?.name).toHaveLength(80);
    expect(r.cashSessions[0]?.staffName).toHaveLength(80);
    expect(r.cashSessions[0]?.note).toHaveLength(500);
  });
});

describe('DeskOwnerRepository.reportRange', () => {
  it('sends the range and the previous one', async () => {
    const { rpc, repo } = fake({ data: rawRange() });
    const result = await repo.reportRange(GYM, '2026-11-01', '2026-11-30', { from: '2026-10-01', to: '2026-10-31' });
    expect(result.ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('report_range', { p_gym_id: GYM, p_from: '2026-11-01', p_to: '2026-11-30', p_prev_from: '2026-10-01', p_prev_to: '2026-10-31' });
  });
  it('sends nulls when there is no previous range', async () => {
    const { rpc, repo } = fake({ data: rawRange() });
    await repo.reportRange(GYM, '2026-11-01', '2026-11-30', null);
    expect(rpc.mock.calls[0]?.[1]).toMatchObject({ p_prev_from: null, p_prev_to: null });
  });
  it('refuses hostile input before sending it', async () => {
    const { rpc, repo } = fake({ data: rawRange() });
    const calls = [
      repo.reportRange('x', '2026-11-01', '2026-11-30'),
      repo.reportRange(GYM, "2026-11-01'; drop table x;--", '2026-11-30'),
      repo.reportRange(GYM, '2026-11-30', '2026-11-01'),
      repo.reportRange(GYM, '2019-12-31', '2020-01-02'),
      repo.reportRange(GYM, '2026-11-01', '2026-11-30', { from: '2026-11-01', to: '2026-11-30' }),
      repo.reportRange(GYM, '2026-11-01', '2026-11-30', { from: '2026-10-31', to: '2026-10-01' }),
      repo.reportRange(GYM, '2026-11-01', 'not a date'),
    ];
    for (const call of calls) expect((await call).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
  it('classifies the server\'s answers', async () => {
    expect(await fake({ error: { code: '42501', message: 'forbidden' } }).repo.reportRange(GYM, '2026-11-01', '2026-11-30')).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
    expect(await fake({ error: { code: '22023', message: 'invalid_range' } }).repo.reportRange(GYM, '2026-11-01', '2026-11-30')).toMatchObject({ ok: false, failure: { kind: 'invalid' } });
    expect(await fake({ error: { code: 'PGRST202', message: 'x', status: 404 } }).repo.reportRange(GYM, '2026-11-01', '2026-11-30')).toMatchObject({ ok: false, failure: { reason: 'not_deployed' } });
    expect(await fake({ data: { nope: 1 } }).repo.reportRange(GYM, '2026-11-01', '2026-11-30')).toMatchObject({ ok: false, failure: { kind: 'server' } });
  });
});

describe('CSV', () => {
  it('formats amounts as plain EGP numbers with 2 decimals', () => {
    expect(amount(0)).toBe('0.00');
    expect(amount(5)).toBe('0.05');
    expect(amount(125_050)).toBe('1250.50');
    expect(amount(-100_800)).toBe('-1008.00');
  });
  it('prefixes every risky text start with a quote, invisible ones too', () => {
    for (const bad of ['=1+1', '+1', '-1', '@SUM(A1)', '\tx', '\rx', '\nx', '=HYPERLINK("http://x")']) expect(safeText(bad), bad).toBe(`'${bad}`);
    for (const bad of ['\u202e=cmd', '\u200b+1', ' =1', '\ufeff@x', '\u2066-2']) expect(safeText(bad), bad).toBe(`'${bad}`);
    for (const fine of ['Rent', 'شهري', 'a=b', '5 - 3', '']) expect(safeText(fine), fine).toBe(fine);
  });
  it('starts with a BOM and uses CRLF', () => {
    const csv = toCsv('days', range(), t);
    expect(csv.charCodeAt(0)).toBe(0xfeff);
    expect(csv.split('\r\n').length).toBe(1 + 30 + 1 + 1);
    expect(csv.split('\r\n')[0]).toBe('\ufeffDate,Money in,Refunds,Money out,Net');
  });
  it('writes the per-day table with a totals row', () => {
    const rows = csvRows('days', range(), t);
    expect(rows[3]).toEqual(['2026-11-03', '300.00', '0.00', '0.00', '300.00']);
    expect(rows[rows.length - 1]).toEqual(['Total', '400.00', '100.00', '1000.00', '-700.00']);
  });
  it('makes every text cell safe: categories, packages, products and staff names', () => {
    const r = range({
      money_out: { total: 1, stock_purchases: 0, by_category: [{ category: '=HYPERLINK("http://evil")', amount: 100 }, { category: '+cmd|calc', amount: 100 }] },
      subscriptions: { count: 1, new: 1, renewals: 0, value: 1, by_package: [{ package: '@evil', count: 1, value: 1 }] },
      products: [{ name: '-2+3', qty: 1, revenue: 1 }, { name: 'a,"b"', qty: 1, revenue: 1 }],
      cash_sessions: [{ opened_at: '2026-11-05T06:00:00+00:00', closed_at: '2026-11-05T18:00:00+00:00', business_date: '2026-11-05', staff_name: '=SUM(1)', expected: 1, counted: 1, difference: 0, flagged: false, note: '=secret note' }],
    });
    expect(toCsv('categories', r, t)).toContain(`"'=HYPERLINK(""http://evil"")"`);
    expect(toCsv('categories', r, t)).toContain("'+cmd|calc,1.00");
    expect(toCsv('packages', r, t)).toContain("'@evil,1,0.01");
    expect(toCsv('products', r, t)).toContain("'-2+3,1,0.01");
    expect(toCsv('products', r, t)).toContain('"a,""b""",1,0.01');
    const sessions = toCsv('sessions', r, t);
    expect(sessions).toContain("'=SUM(1)");
    expect(sessions).not.toContain('secret note'); // notes are never exported
  });
  it('keeps Arabic text and headers', () => {
    const r = range({ products: [{ name: 'مياه معدنية', qty: 2, revenue: 400 }] });
    const csv = toCsv('products', r, ta);
    expect(csv).toContain('مياه معدنية,2,4.00');
    expect(csv).toContain(ta('rng.colProduct'));
  });
  it('has no customer data and one well-named file per table', () => {
    for (const table of CSV_TABLES) {
      const csv = toCsv(table, range(), t);
      expect(csv).not.toMatch(/phone|customer/i);
      expect(csvFileName(table, range())).toBe(`azm-money-${table}-2026-11-01-2026-11-30.csv`);
    }
  });
});

describe('the shared fixture (supabase/tests/fixtures/money_cases.json)', () => {
  const root = resolve(import.meta.dirname, '../..');
  interface November {
    from: string;
    to: string;
    net: number;
    money_in: { total: number; subscriptions: number; sales: number; collections: number; by_method: Record<string, number> };
    refunds: { total: number };
    money_out: { total: number; by_category: { amount: number }[] };
    previous: { net: number; money_in: number; refunds: number; money_out: number };
    days: Record<string, unknown>;
    cash_sessions: unknown[];
  }
  const json = JSON.parse(readFileSync(resolve(root, 'supabase/tests/fixtures/money_cases.json'), 'utf8')) as { cases: { november: November } };
  const sql = readFileSync(resolve(root, 'supabase/tests/report_range.test.sql'), 'utf8');

  it('is the same data the pgTAP file embeds', () => {
    const match = /\$fixture\$\s*([\s\S]*?)\s*\$fixture\$/.exec(sql);
    expect(match).not.toBeNull();
    expect(JSON.parse(match?.[1] ?? '{}')).toEqual(json);
  });
  it('adds up: net = in - refunds - out, and the sample days are inside the range', () => {
    const c = json.cases.november;
    expect(c.money_in.total).toBe(c.money_in.subscriptions + c.money_in.sales + c.money_in.collections);
    expect(c.money_in.total).toBe(Object.values(c.money_in.by_method).reduce((a, b) => a + b, 0));
    expect(c.net).toBe(c.money_in.total - c.refunds.total - c.money_out.total);
    expect(c.previous.net).toBe(c.previous.money_in - c.previous.refunds - c.previous.money_out);
    expect(c.money_out.by_category.reduce((a, x) => a + x.amount, 0)).toBe(c.money_out.total);
    for (const day of Object.keys(c.days)) expect(day >= c.from && day <= c.to).toBe(true);
    expect(c.cash_sessions).toHaveLength(4);
  });
});
