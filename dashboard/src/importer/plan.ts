// The import plan: pure. The old file + the owner's column choices + what the
// desk already has go in; per-customer bundles, counts, a sample, the "needs a
// look" list and the debt check come out. Nothing is written here
// (docs/designs/gym_desk.md §6.9).
import { addDays, daysBetween } from '../desksync/days';
import { customerDebt } from '../desksync/derive';
import { allocate, type OwedItem } from '../desksync/payments';
import { normalizeBarcode, searchKey, toLatinDigits } from '../desksync/text';
import type { Mapping } from './mapping';
import type { SourceDb, SourceRow } from './source';
import { lastDay, MAX_PIASTRES, parseCount, parseDate, parseGender, parseMoney, parsePhone, tidy } from './values';

export type ProblemCode =
  | 'member_no_name'
  | 'member_no_phone'
  | 'member_bad_phone'
  | 'member_duplicate_barcode'
  | 'member_duplicate_key'
  | 'member_no_key'
  | 'sub_unknown_member'
  | 'sub_no_start'
  | 'sub_bad_end'
  | 'sub_bad_price'
  | 'sub_no_package'
  | 'sub_sessions_used'
  | 'pay_unknown_member'
  | 'pay_no_subscription'
  | 'pay_bad_amount'
  | 'pay_bad_date';

/** The order the problems are listed in. */
export const PROBLEM_ORDER: readonly ProblemCode[] = [
  'member_no_name',
  'member_duplicate_key',
  'member_no_key',
  'member_no_phone',
  'member_bad_phone',
  'member_duplicate_barcode',
  'sub_unknown_member',
  'sub_no_start',
  'sub_bad_end',
  'sub_bad_price',
  'sub_no_package',
  'sub_sessions_used',
  'pay_unknown_member',
  'pay_no_subscription',
  'pay_bad_amount',
  'pay_bad_date',
];

export interface Problem {
  code: ProblemCode;
  count: number;
}

/** What the desk already holds that the plan must respect. */
export interface Existing {
  customers: { id: string; source: string; source_id: string | null; barcode: string }[];
  packages: { id: string; name: string }[];
}

export interface PlanCustomer {
  sourceId: string;
  name: string;
  phone: string | null;
  gender: 'm' | 'f' | null;
  notes: string | null;
  /** The card number to keep, or null: a new one is generated when the customer is first written. */
  barcode: string | null;
}

export interface PlanSub {
  sourceId: string;
  packageName: string;
  startDate: string;
  endDate: string;
  days: number;
  /** null = unlimited. */
  sessions: number | null;
  /** Piastres. */
  price: number;
}

export interface PlanPayment {
  subSourceId: string;
  amount: number;
  date: string;
}

export interface Bundle {
  customer: PlanCustomer;
  subs: PlanSub[];
  payments: PlanPayment[];
  /** Of the subscriptions and payments; a change means the subscriptions are replaced. */
  hash: string;
  /** What this customer still owes, piastres. */
  debt: number;
}

export interface PlanPackage {
  name: string;
  days: number;
  listPrice: number;
  /** An existing desk package with the same name, reused. */
  existingId: string | null;
}

export interface SampleRow {
  name: string;
  packageName: string | null;
  endDate: string | null;
  remaining: number;
}

export interface Plan {
  bundles: Bundle[];
  packages: PlanPackage[];
  counts: { members: number; subscriptions: number; payments: number; debts: number };
  sample: SampleRow[];
  problems: Problem[];
  /** Why nothing can be imported (the mapping is not usable), or null. */
  blocker: 'no_members_table' | 'no_name_column' | null;
  /** Piastres: what the desk will say customers owe, and the old file's own "remaining" column (null: not mapped). */
  debt: { plan: number; file: number | null };
}

export interface PlanOptions {
  /** The package name for subscriptions that have none ("Old package"), in the desk language. */
  oldPackageName?: string;
}

export const SAMPLE_SIZE = 20;
const NAME_MAX = 80;
const PACKAGE_MAX = 80;
const NOTES_MAX = 500;
const KEY_MAX = 60;
const MAX_DAYS = 3650;
const MAX_SESSIONS = 100_000;
const DEFAULT_DAYS = 30;

/** A small non-cryptographic hash (cyrb53) as hex: change detection, not security. */
export function hash53(text: string): string {
  let h1 = 0xdeadbeef;
  let h2 = 0x41c6ce57;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text.charCodeAt(i);
    h1 = Math.imul(h1 ^ ch, 2654435761);
    h2 = Math.imul(h2 ^ ch, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  return (4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(16).padStart(14, '0');
}

/** A key cell as comparable text: numbers without ".0", Arabic digits as Latin, trimmed. */
export function keyOf(cell: unknown): string | null {
  if (typeof cell === 'number' && Number.isFinite(cell)) return String(cell);
  if (typeof cell === 'bigint') return String(cell);
  const text = tidy(cell, KEY_MAX);
  return text === null ? null : toLatinDigits(text);
}

const get = (row: SourceRow, column: string | null): unknown => (column === null ? null : (row[column] ?? null));

const modeOf = <T>(values: readonly T[]): T | null => {
  const counts = new Map<T, number>();
  let best: T | null = null;
  let bestCount = 0;
  for (const v of values) {
    const n = (counts.get(v) ?? 0) + 1;
    counts.set(v, n);
    if (n > bestCount) {
      best = v;
      bestCount = n;
    }
  }
  return best;
};

const clampDays = (n: number): number => Math.min(MAX_DAYS, Math.max(1, n));

interface RawSub {
  index: number;
  memberKey: string;
  packageName: string | null;
  start: string;
  end: string | null;
  daysCol: number | null;
  price: number;
  paid: number | null;
  remaining: number | null;
  sessionsLeft: number | null;
  key: string | null;
}

export function buildPlan(db: SourceDb, mapping: Mapping, existing: Existing, today: string, options: PlanOptions = {}): Plan {
  const problems = new Map<ProblemCode, number>();
  const note = (code: ProblemCode, n = 1): void => {
    problems.set(code, (problems.get(code) ?? 0) + n);
  };
  const empty = (blocker: Plan['blocker']): Plan => ({
    bundles: [],
    packages: [],
    counts: { members: 0, subscriptions: 0, payments: 0, debts: 0 },
    sample: [],
    problems: [],
    blocker,
    debt: { plan: 0, file: null },
  });

  const tableNames = new Set(db.tables().map((t) => t.name));
  const m = mapping.members;
  if (!tableNames.has(m.table)) return empty('no_members_table');
  if (m.name === null) return empty('no_name_column');

  // ---- members ----
  const importedByKey = new Map(existing.customers.filter((c) => c.source === 'import' && c.source_id !== null).map((c) => [c.source_id ?? '', c]));
  // Cards held by other customers (desk-made, or imported ones this file does not replace).
  const heldBy = new Map<string, string | null>();
  for (const c of existing.customers) heldBy.set(c.barcode, c.source === 'import' ? c.source_id : `desk:${c.id}`);
  const usedInFile = new Set<string>();

  const customers: PlanCustomer[] = [];
  const memberIndex = new Map<string, PlanCustomer>();
  const memberRows = db.rows(m.table);
  if (m.key === null && memberRows.length > 0) note('member_no_key');
  memberRows.forEach((row, i) => {
    const name = tidy(get(row, m.name), NAME_MAX);
    if (name === null) {
      note('member_no_name');
      return;
    }
    const key = m.key === null ? String(i + 1) : keyOf(get(row, m.key));
    if (key === null) {
      note('member_no_key');
      return;
    }
    if (memberIndex.has(key)) {
      note('member_duplicate_key');
      return;
    }
    const sourceId = `m:${key}`;
    const phone = parsePhone(get(row, m.phone));
    if (phone.bad) note('member_bad_phone');
    else if (phone.value === null) note('member_no_phone');

    let barcode: string | null = null;
    const raw = tidy(get(row, m.barcode), 64);
    const code = raw === null ? '' : normalizeBarcode(raw);
    const mine = importedByKey.get(sourceId);
    if (code !== '') {
      const owner = heldBy.get(code);
      const clash = usedInFile.has(code) || (owner !== undefined && owner !== sourceId);
      if (clash) note('member_duplicate_barcode');
      else barcode = code;
    }
    // A customer written before keeps their card when the file's one cannot be used.
    if (barcode === null && mine !== undefined && !usedInFile.has(mine.barcode)) barcode = mine.barcode;
    if (barcode !== null) usedInFile.add(barcode);

    const customer: PlanCustomer = {
      sourceId,
      name,
      phone: phone.value,
      gender: parseGender(get(row, m.gender)),
      notes: tidy(get(row, m.notes), NOTES_MAX),
      barcode,
    };
    customers.push(customer);
    memberIndex.set(key, customer);
  });

  // ---- subscriptions ----
  const s = mapping.subscriptions;
  const raws: RawSub[] = [];
  if (s !== undefined && tableNames.has(s.table)) {
    db.rows(s.table).forEach((row, index) => {
      const memberKey = keyOf(get(row, s.member));
      if (memberKey === null || !memberIndex.has(memberKey)) {
        note('sub_unknown_member');
        return;
      }
      const start = parseDate(get(row, s.start));
      if (start.value === null) {
        note('sub_no_start');
        return;
      }
      let end = parseDate(get(row, s.end));
      if (end.bad || (end.value !== null && end.value < start.value)) {
        note('sub_bad_end');
        end = { value: null, bad: true };
      }
      const price = parseMoney(get(row, s.price));
      if (price.bad) note('sub_bad_price');
      const paid = parseMoney(get(row, s.paid));
      const remaining = parseMoney(get(row, s.remaining));
      const left = parseCount(get(row, s.sessionsLeft), 0, MAX_SESSIONS);
      raws.push({
        index,
        memberKey,
        packageName: tidy(get(row, s.package), PACKAGE_MAX),
        start: start.value,
        end: end.value,
        daysCol: parseCount(get(row, s.days), 1, MAX_DAYS).value,
        price: price.value ?? 0,
        paid: paid.value,
        remaining: remaining.value,
        sessionsLeft: left.value,
        key: s.key === null ? null : keyOf(get(row, s.key)),
      });
    });
  }

  const oldName = options.oldPackageName ?? 'Old package';
  // Per package name: the usual length and price (the first spelling seen is the name).
  const names = new Map<string, string>();
  const stats = new Map<string, { spans: number[]; cols: number[]; prices: number[] }>();
  for (const r of raws) {
    if (r.packageName === null) note('sub_no_package');
    const name = r.packageName ?? oldName;
    const id = searchKey(name);
    if (!names.has(id)) names.set(id, name);
    const st = stats.get(id) ?? { spans: [], cols: [], prices: [] };
    stats.set(id, st);
    if (r.end !== null) st.spans.push(daysBetween(r.start, r.end) + 1);
    if (r.daysCol !== null) st.cols.push(r.daysCol);
    st.prices.push(r.price);
  }
  const packages: PlanPackage[] = [];
  const packageDays = new Map<string, number>();
  const existingByName = new Map(existing.packages.map((p) => [searchKey(p.name), p.id]));
  for (const [id, name] of names) {
    const st = stats.get(id);
    const days = clampDays(modeOf(st?.spans.filter((d) => d >= 1) ?? []) ?? modeOf(st?.cols ?? []) ?? DEFAULT_DAYS);
    packageDays.set(id, days);
    packages.push({ name, days, listPrice: Math.min(MAX_PIASTRES, modeOf(st?.prices ?? []) ?? 0), existingId: existingByName.get(id) ?? null });
  }

  const subsOf = new Map<string, PlanSub[]>();
  const subByKey = new Map<string, PlanSub>();
  const usedSourceIds = new Set<string>();
  const sessionsKnown = s !== undefined && s.sessionsLeft !== null;
  const rawOf = new Map<PlanSub, RawSub>();
  for (const r of raws) {
    const name = r.packageName ?? oldName;
    const id = searchKey(name);
    let days = r.end !== null ? daysBetween(r.start, r.end) + 1 : (r.daysCol ?? packageDays.get(id) ?? DEFAULT_DAYS);
    let sessions: number | null = null;
    if (sessionsKnown && r.sessionsLeft !== null) {
      if (r.sessionsLeft > 0) sessions = r.sessionsLeft;
      else {
        // Used up: the subscription ends yesterday, so it reads as finished.
        note('sub_sessions_used');
        days = Math.max(1, daysBetween(r.start, addDays(today, -1)) + 1);
      }
    }
    days = clampDays(days);
    let sourceId = r.key !== null ? `s:${r.key}` : `s:${r.memberKey}|${r.start}|${id}`;
    if (sourceId.length > 64) sourceId = `s:${hash53(sourceId)}`;
    for (let n = 2; usedSourceIds.has(sourceId); n += 1) sourceId = `s:${hash53(`${sourceId}#${n}`)}`;
    usedSourceIds.add(sourceId);
    const sub: PlanSub = { sourceId, packageName: name, startDate: r.start, endDate: lastDay(r.start, days), days, sessions, price: r.price };
    rawOf.set(sub, r);
    const list = subsOf.get(r.memberKey) ?? [];
    list.push(sub);
    subsOf.set(r.memberKey, list);
    if (r.key !== null) subByKey.set(r.key, sub);
  }
  for (const list of subsOf.values()) list.sort((a, b) => a.startDate.localeCompare(b.startDate) || a.sourceId.localeCompare(b.sourceId));

  // ---- payments ----
  const paymentsOf = new Map<string, PlanPayment[]>();
  const addPayment = (memberKey: string, payment: PlanPayment): void => {
    const list = paymentsOf.get(memberKey) ?? [];
    list.push(payment);
    paymentsOf.set(memberKey, list);
  };
  const p = mapping.payments;
  if (p !== undefined && tableNames.has(p.table)) {
    const byMember = new Map<string, { index: number; amount: number; date: string | null; sub: PlanSub | null }[]>();
    db.rows(p.table).forEach((row, index) => {
      const memberKey = keyOf(get(row, p.member));
      if (memberKey === null || !memberIndex.has(memberKey)) {
        note('pay_unknown_member');
        return;
      }
      const amount = parseMoney(get(row, p.amount));
      if (amount.bad) {
        note('pay_bad_amount');
        return;
      }
      if (amount.value === null || amount.value === 0) return;
      const date = parseDate(get(row, p.date));
      if (date.bad) note('pay_bad_date');
      const linkKey = keyOf(get(row, p.subscription));
      const sub = linkKey === null ? null : (subByKey.get(linkKey) ?? null);
      const list = byMember.get(memberKey) ?? [];
      list.push({ index, amount: amount.value, date: date.value, sub: sub !== null && rawOf.get(sub)?.memberKey === memberKey ? sub : null });
      byMember.set(memberKey, list);
    });
    for (const [memberKey, list] of byMember) {
      const subs = subsOf.get(memberKey) ?? [];
      if (subs.length === 0) {
        note('pay_no_subscription', list.length);
        continue;
      }
      const owed = new Map(subs.map((sub) => [sub.sourceId, sub.price]));
      const dated = (d: string | null, sub: PlanSub): string => d ?? sub.startDate;
      // Payments the old program tied to a subscription go there first.
      for (const pay of list.filter((x) => x.sub !== null)) {
        const sub = pay.sub;
        if (sub === null) continue;
        owed.set(sub.sourceId, (owed.get(sub.sourceId) ?? 0) - pay.amount);
        addPayment(memberKey, { subSourceId: sub.sourceId, amount: pay.amount, date: dated(pay.date, sub) });
      }
      const loose = list.filter((x) => x.sub === null).sort((a, b) => (a.date ?? '').localeCompare(b.date ?? '') || a.index - b.index);
      const newest = subs[subs.length - 1];
      for (const pay of loose) {
        const items: OwedItem[] = subs.map((sub) => ({ kind: 'subscription', id: sub.sourceId, owed: owed.get(sub.sourceId) ?? 0 }));
        const { parts, left } = allocate(items, pay.amount);
        const first = subs[0];
        for (const part of parts) {
          const sub = subs.find((x) => x.sourceId === part.item.id) ?? first;
          if (sub === undefined) continue;
          owed.set(sub.sourceId, (owed.get(sub.sourceId) ?? 0) - part.amount);
          addPayment(memberKey, { subSourceId: sub.sourceId, amount: part.amount, date: dated(pay.date, sub) });
        }
        // What is left over is credit, on the newest subscription.
        if (left > 0 && newest !== undefined) {
          owed.set(newest.sourceId, (owed.get(newest.sourceId) ?? 0) - left);
          addPayment(memberKey, { subSourceId: newest.sourceId, amount: left, date: dated(pay.date, newest) });
        }
      }
    }
  } else if (s !== undefined && (s.paid !== null || s.remaining !== null)) {
    for (const [memberKey, subs] of subsOf) {
      for (const sub of subs) {
        const r = rawOf.get(sub);
        if (r === undefined) continue;
        const paid = r.paid ?? (r.remaining === null ? null : sub.price - r.remaining);
        if (paid === null) continue;
        const amount = Math.min(sub.price, Math.max(0, paid));
        if (amount > 0) addPayment(memberKey, { subSourceId: sub.sourceId, amount, date: sub.startDate });
      }
    }
  }

  // ---- bundles, counts, debt ----
  const bundles: Bundle[] = [];
  let planDebt = 0;
  let debts = 0;
  let subCount = 0;
  let payCount = 0;
  let fileDebt: number | null = s === undefined || s.remaining === null ? null : 0;
  const keys = [...memberIndex.keys()];
  for (const key of keys) {
    const customer = memberIndex.get(key);
    if (customer === undefined) continue;
    const subs = subsOf.get(key) ?? [];
    const payments = paymentsOf.get(key) ?? [];
    const { debtShown } = customerDebt({
      subscriptions: subs.map((sub) => ({ id: sub.sourceId, agreed_price: sub.price, voided: false })),
      creditSales: [],
      payments: payments.map((pay) => ({ kind: 'payment', amount: pay.amount, subscription_id: pay.subSourceId, sale_id: null })),
    });
    planDebt += debtShown;
    if (debtShown > 0) debts += 1;
    subCount += subs.length;
    payCount += payments.length;
    if (fileDebt !== null) for (const sub of subs) fileDebt += rawOf.get(sub)?.remaining ?? 0;
    bundles.push({ customer, subs, payments, hash: hash53(JSON.stringify([subs, payments])), debt: debtShown });
  }

  const sample: SampleRow[] = bundles.slice(0, SAMPLE_SIZE).map((b) => {
    const latest = b.subs[b.subs.length - 1];
    return { name: b.customer.name, packageName: latest?.packageName ?? null, endDate: latest?.endDate ?? null, remaining: b.debt };
  });

  return {
    bundles,
    packages,
    counts: { members: bundles.length, subscriptions: subCount, payments: payCount, debts },
    sample,
    problems: PROBLEM_ORDER.flatMap((code) => {
      const count = problems.get(code) ?? 0;
      return count > 0 ? [{ code, count }] : [];
    }),
    blocker: null,
    debt: { plan: planDebt, file: fileDebt },
  };
}
