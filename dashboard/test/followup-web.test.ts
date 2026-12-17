import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { DeskOwnerRepository, FOLLOWUP_CAP, toFollowupReply, type FollowupItem } from '../src/desk-owner/api';
import { followupCsv, followupCsvName } from '../src/desk-owner/followupCsv';
import { waLink } from '../src/desk-owner/followupLink';
import { makeI18n } from '../src/i18n';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const AT = '2026-12-13T10:15:00.123456+00:00';
const BOM = '\uFEFF';

const rowOf = (over: Record<string, unknown> = {}) => ({
  customer_id: 'c1', name: 'Mona', phone: '01012345678', package: 'Monthly', end_date: '2026-12-16', days: 2, debt: 0, last_visit: '2026-12-10',
  archived: false, deleted: false, contacted: null, ...over,
});
const reply = (over: Record<string, unknown> = {}) => ({
  date: '2026-12-14', as_of: AT, list: 'expiring', counts: { expiring: 1, expired: 2, debt: 3, inactive: 4 }, contacted: { expiring: 0, expired: 1, debt: 0, inactive: 2 },
  rows: [rowOf()], total: 1, truncated: false, templates: { expiring: 'Hi {name}' }, ...over,
});
const captainReply = () => ({ date: '2026-12-14', as_of: AT, list: 'debt', counts: { expiring: 1, expired: 2, debt: 3, inactive: 4 }, contacted: { expiring: 0, expired: 1, debt: 0, inactive: 2 } });

function fake(answer: { data?: unknown; error?: unknown } = {}) {
  const rpc = vi.fn((...[,]: [string, Record<string, unknown>]) => Promise.resolve({ data: answer.data ?? null, error: answer.error ?? null }));
  return { rpc, repo: new DeskOwnerRepository({ rpc } as unknown as SupabaseClient) };
}

describe('parsing followup_list', () => {
  it('parses an owner reply with rows and templates', () => {
    const r = toFollowupReply(reply({ rows: [rowOf({ contacted: { at: AT, staff_name: 'Sara', channel: 'whatsapp' } })] }));
    expect(r.counts).toEqual({ expiring: 1, expired: 2, debt: 3, inactive: 4 });
    expect(r.detail?.rows[0]).toMatchObject({ customerId: 'c1', name: 'Mona', packageName: 'Monthly', endDate: '2026-12-16', days: 2, contacted: { staffName: 'Sara', channel: 'whatsapp', at: new Date(AT) } });
    expect(r.detail?.templates).toEqual({ expiring: 'Hi {name}' });
    expect(r.detail?.truncated).toBe(false);
  });
  it('parses a captain reply: counts only, no detail', () => {
    const r = toFollowupReply(captainReply());
    expect(r.detail).toBeNull();
    expect(r.contacted.expired).toBe(1);
  });
  it('keeps truncated and total', () => {
    const r = toFollowupReply(reply({ total: 742, truncated: true }));
    expect(r.detail).toMatchObject({ total: 742, truncated: true });
  });
  it('drops the name and phone of a deleted member, whatever the reply says; cuts long text', () => {
    const r = toFollowupReply(reply({ rows: [rowOf({ deleted: true, name: 'Leak', phone: '01012345678' }), rowOf({ customer_id: 'c2', name: 'x'.repeat(500), package: 'p'.repeat(500) })] }));
    expect(r.detail?.rows[0]).toMatchObject({ name: '', phone: null, deleted: true });
    expect(r.detail?.rows[1]?.name).toHaveLength(80);
    expect(r.detail?.rows[1]?.packageName).toHaveLength(80);
  });
  it('keeps only the four template keys that are strings', () => {
    const r = toFollowupReply(reply({ templates: { expiring: 'a', expired: 5, debt: 'd', inactive: 'i', other: 'x' } }));
    expect(r.detail?.templates).toEqual({ expiring: 'a', debt: 'd', inactive: 'i' });
  });
  it('parses the inactive list: days since the last visit, counts and contacted', () => {
    const r = toFollowupReply(reply({ list: 'inactive', rows: [rowOf({ days: 12, end_date: '2026-12-30', last_visit: '2026-12-02' })] }));
    expect(r.list).toBe('inactive');
    expect(r.counts.inactive).toBe(4);
    expect(r.contacted.inactive).toBe(2);
    expect(r.detail?.rows[0]).toMatchObject({ days: 12, endDate: '2026-12-30', lastVisit: '2026-12-02' });
  });
  it('refuses a reply without the inactive count', () => {
    expect(() => toFollowupReply(reply({ counts: { expiring: 1, expired: 2, debt: 3 } }))).toThrow();
  });
  it.each([
    ['not an object', 'x'],
    ['no date', reply({ date: undefined })],
    ['a bad date', reply({ date: 'today' })],
    ['an unknown list', reply({ list: 'all' })],
    ['counts as text', reply({ counts: { expiring: '1', expired: 2, debt: 3, inactive: 4 } })],
    ['a negative count', reply({ counts: { expiring: -1, expired: 2, debt: 3, inactive: 4 } })],
    ['rows that are not a list', reply({ rows: {} })],
    ['rows without truncated', reply({ truncated: undefined })],
    ['more than 500 rows', reply({ rows: Array.from({ length: FOLLOWUP_CAP + 1 }, (_, i) => rowOf({ customer_id: `c${i}` })) })],
    ['a row without an id', reply({ rows: [rowOf({ customer_id: undefined })] })],
    ['a row with a text debt', reply({ rows: [rowOf({ debt: '5' })] })],
    ['a row with a bad end date', reply({ rows: [rowOf({ end_date: 'soon' })] })],
    ['an unknown channel', reply({ rows: [rowOf({ contacted: { at: AT, staff_name: null, channel: 'sms' } })] })],
    ['a bad contacted time', reply({ rows: [rowOf({ contacted: { at: 'yesterday', staff_name: null, channel: 'other' } })] })],
    ['templates that are not an object', reply({ templates: 'x' })],
  ])('refuses a reply with %s', (_name, raw) => {
    expect(() => toFollowupReply(raw)).toThrow();
  });
});

describe('DeskOwnerRepository.followupList', () => {
  it('calls followup_list with the gym and the list', async () => {
    const { rpc, repo } = fake({ data: reply() });
    const result = await repo.followupList(GYM, 'expiring');
    expect(result.ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('followup_list', { p_gym_id: GYM, p_list: 'expiring' });
  });
  it('is a server failure (never a throw) for a reply of the wrong shape', async () => {
    const { repo } = fake({ data: { nope: 1 } });
    const result = await repo.followupList(GYM, 'debt');
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.failure.kind).toBe('server');
  });
  it('is not_deployed when the function is missing', async () => {
    const { repo } = fake({ error: { code: 'PGRST202', message: 'Could not find the function' } });
    const result = await repo.followupList(GYM, 'debt');
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.failure.reason).toBe('not_deployed');
  });
  it('is forbidden for the database saying so', async () => {
    const { repo } = fake({ error: { code: '42501', message: 'forbidden' } });
    const result = await repo.followupList(GYM, 'debt');
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.failure.kind).toBe('forbidden');
  });
  it('sends nothing for a bad gym id or a bad list', async () => {
    const { rpc, repo } = fake();
    for (const call of [repo.followupList('x', 'debt'), repo.followupList("'; drop table x;--", 'debt'), repo.followupList(GYM, 'all' as 'debt'), repo.followupList(GYM, '' as 'debt')]) expect((await call).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
});

const item = (over: Partial<FollowupItem> = {}): FollowupItem => ({
  customerId: 'c1', name: 'Mona', phone: '01012345678', packageName: 'Monthly', endDate: '2026-12-16', days: 2, debt: 0, lastVisit: '2026-12-10', archived: false, deleted: false, contacted: null, ...over,
});

describe('the WhatsApp link', () => {
  it('is https://wa.me/<digits>?text=<encoded> from the gym template', () => {
    const url = waLink(item(), 'expiring', { expiring: 'Hi {name} & {package}' }, 'en');
    expect(url).toBe('https://wa.me/201012345678?text=Hi%20Mona%20%26%20Monthly');
  });
  it('uses the inactive template of the gym, and falls back to the default of the language', () => {
    expect(waLink(item(), 'inactive', { inactive: 'Miss you {name}' }, 'en')).toBe('https://wa.me/201012345678?text=Miss%20you%20Mona');
    expect(waLink(item(), 'inactive', {}, 'en')).toMatch(/^https:\/\/wa\.me\/201012345678\?text=Hi%20Mona%2C%20we%20miss%20you/);
    expect(waLink(item(), 'inactive', {}, 'ar')).toMatch(/^https:\/\/wa\.me\/201012345678\?text=/);
  });
  it('falls back to the default template of the language', () => {
    expect(waLink(item(), 'expiring', {}, 'en')).toMatch(/^https:\/\/wa\.me\/201012345678\?text=Hi%20Mona/);
  });
  it('is null with no mobile number, a landline, letters, or a deleted member', () => {
    expect(waLink(item({ phone: null }), 'debt', {}, 'en')).toBeNull();
    expect(waLink(item({ phone: '0223456789' }), 'debt', {}, 'en')).toBeNull();
    expect(waLink(item({ phone: 'abc' }), 'debt', {}, 'en')).toBeNull();
    expect(waLink(item({ deleted: true, name: '', phone: null }), 'debt', {}, 'en')).toBeNull();
  });
  it('keeps hostile text in the message, encoded: a name that tries to change the link', () => {
    const url = waLink(item({ name: '{amount}?x=1&text=evil#', phone: '01012345678' }), 'debt', { debt: 'Hi {name}' }, 'en') ?? '';
    expect(new URL(url).host).toBe('wa.me');
    expect(new URL(url).searchParams.get('text')).toBe('Hi {amount}?x=1&text=evil#');
    expect([...new URL(url).searchParams.keys()]).toEqual(['text']);
  });
  it('is never longer than 1,800 encoded characters of text', () => {
    const url = waLink(item(), 'expiring', { expiring: 'ع'.repeat(500) }, 'ar') ?? '';
    expect(url.split('?text=')[1]?.length).toBeLessThanOrEqual(1800);
  });
});

describe('the CSV', () => {
  const t = makeI18n('en').t;
  const lines = (csv: string) => csv.slice(1).split('\r\n');
  it('has a BOM, CRLF lines, the columns and a wa.me link without text', () => {
    const csv = followupCsv([item({ debt: 12_345, contacted: { at: new Date(AT), staffName: 'Sara', channel: 'whatsapp' } })], null, t);
    expect(csv.startsWith(BOM)).toBe(true);
    expect(csv.endsWith('\r\n')).toBe(true);
    const rows = lines(csv);
    expect(rows[0]).toBe('Name,WhatsApp link,Package,End date,Days,Debt (EGP),Last visit,Contacted at,Contacted by');
    expect(rows[1]).toBe('Mona,https://wa.me/201012345678,Monthly,2026-12-16,2,123.45,2026-12-10,2026-12-13T10:15:00.123Z,Sara');
  });
  it('puts a quote in front of every text cell that could be a formula', () => {
    const csv = followupCsv([item({ name: '=1+1', packageName: '+SUM(A1)', contacted: { at: new Date(AT), staffName: '@cmd', channel: 'other' } }), item({ customerId: 'c2', name: '-2', packageName: '\tx' }), item({ customerId: 'c3', name: '\u200F=HYPERLINK("x")' })], null, t);
    const rows = lines(csv);
    expect(rows[1]?.startsWith("'=1+1,")).toBe(true);
    expect(rows[1]).toContain(",'+SUM(A1),");
    expect(rows[1]?.endsWith(",'@cmd")).toBe(true);
    expect(rows[2]?.startsWith("'-2,")).toBe(true);
    expect(rows[2]).toContain("'\tx");
    expect(rows[3]?.startsWith('"\'\u200F=HYPERLINK(""x"")"')).toBe(true);
  });
  it('quotes commas, quotes and line breaks, and writes Arabic as it is', () => {
    const csv = followupCsv([item({ name: 'سارة, "س"\nx', packageName: 'شهري' })], null, makeI18n('ar').t);
    expect(csv).toContain('"سارة, ""س""\nx"');
    expect(csv).toContain('شهري');
  });
  it('says so on the first line when the list was cut', () => {
    const csv = followupCsv([item()], { shown: 500, total: 742 }, t);
    expect(lines(csv)[0]).toBe('# First 500 of 742 rows');
    expect(lines(csv)[1]?.startsWith('Name,')).toBe(true);
  });
  it('has no link for a member without a mobile number, and a deleted member has a label and no link', () => {
    const rows = lines(followupCsv([item({ phone: '022' }), item({ customerId: 'c2', deleted: true, name: '', phone: null })], null, t));
    expect(rows[1]?.split(',')[1]).toBe('');
    expect(rows[2]?.startsWith('Deleted member,,')).toBe(true);
  });
  it('exports the inactive list with the days since the last visit', () => {
    const rows = lines(followupCsv([item({ days: 12, endDate: '2026-12-30', lastVisit: '2026-12-02' })], null, makeI18n('en').t));
    expect(rows[1]).toContain('12');
    expect(rows[1]).toContain('2026-12-02');
    expect(rows[1]).toContain('2026-12-30');
    expect(followupCsvName('inactive', '2026-12-14')).toBe('azm-followup-inactive-2026-12-14.csv');
  });
  it('names the file by list and date', () => {
    expect(followupCsvName('expired', '2026-12-14')).toBe('azm-followup-expired-2026-12-14.csv');
  });
});

describe('the shared fixtures (supabase/tests/fixtures)', () => {
  const root = resolve(import.meta.dirname, '../..');
  const sql = readFileSync(resolve(root, 'supabase/tests/followup_list.test.sql'), 'utf8');
  const embedded = [...sql.matchAll(/\$fixture\$\s*([\s\S]*?)\s*\$fixture\$/g)].map((m) => JSON.parse(m[1] ?? '{}') as unknown);
  it('followup_list.test.sql embeds the two JSON files unchanged', () => {
    expect(embedded).toHaveLength(2);
    expect(embedded[0]).toEqual(JSON.parse(readFileSync(resolve(root, 'supabase/tests/fixtures/followup_cases.json'), 'utf8')));
    expect(embedded[1]).toEqual(JSON.parse(readFileSync(resolve(root, 'supabase/tests/fixtures/debt_cases.json'), 'utf8')));
  });
});
