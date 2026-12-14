// The generic Access mapper: guesses the tables and columns by their names
// (Arabic and English), and the owner can change every guess. Used until the
// pilot's own file is known (docs/designs/gym_desk.md, "W5 decisions").
import { searchKey } from '../desksync/text';
import type { Mapper, Mapping, MappingChange, MembersMap, PaymentsMap, SubscriptionsMap } from './mapping';
import type { SourceDb } from './source';

/** Case, digits, hamza/teh marbuta forms and diacritics folded; "al" dropped; only letters and digits kept. */
export function normName(name: string): string {
  const key = searchKey(name)
    .replace(/[^\p{L}\p{N}\s]/gu, ' ')
    .replace(/_/g, ' ')
    .split(/\s+/)
    .filter((w) => w !== '')
    .map((w) => (w.length > 3 && w.startsWith('ال') ? w.slice(2) : w))
    .join('');
  return key;
}

const words = (list: string): string[] => list.split('|').map((w) => normName(w));

// Synonyms, normalized with `normName` at start-up. Arabic ones are written as escapes.
const SYN = {
  key: words('id|key|member id|client id|customer id|no|number|serial|autonumber|رقم|كود|م|مسلسل|رقم العضو|كود العضو'),
  name: words('name|member name|client name|customer name|member|client|customer|full name|الاسم|اسم|اسم العضو|اسم العميل|الاسم بالكامل'),
  phone: words('phone|mobile|tel|telephone|cell|موبايل|تليفون|هاتف|محمول|رقم الموبايل|رقم التليفون|التليفون'),
  barcode: words('barcode|bar code|card|card no|card number|code|membership|كارت|باركود|رقم العضوية|رقم الكارت|كود الكارت'),
  gender: words('gender|sex|النوع|الجنس|جنس'),
  notes: words('notes|note|remarks|comment|comments|ملاحظات|ملاحظة|تعليق'),
  memberRef: words('member|member id|memberid|client|client id|customer|customer id|عضو|رقم العضو|كود العضو|عميل|مشترك|كود العميل|رقم العميل'),
  package: words('package|plan|type|subscription type|باقة|نوع|نوع الاشتراك|الاشتراك'),
  start: words('start|from|start date|begin|بداية|من|تاريخ البداية|تاريخ الاشتراك|بدا'),
  end: words('end|to|expiry|expire|expires|end date|نهاية|ينتهي|إلى|الى|تاريخ الانتهاء|انتهاء'),
  days: words('days|duration|period|مدة|عدد الايام|ايام'),
  price: words('price|amount|total|cost|fee|سعر|المبلغ|قيمة|القيمة|اجمالي|الاجمالي'),
  paid: words('paid|payment|مدفوع|المدفوع|مسدد'),
  remaining: words('remaining|balance|due|rest|باقي|الباقي|متبقي|المتبقي|متبقى|مديونية'),
  sessionsLeft: words('sessions|sessions left|visits|حصص|حصه|عدد الحصص|الحصص المتبقيه'),
  amount: words('amount|paid|payment|value|sum|المبلغ|مبلغ|مدفوع|المدفوع|قيمة|دفعة'),
  date: words('date|day|time|paid on|التاريخ|تاريخ|يوم|تاريخ الدفع'),
  subRef: words('subscription|subscription id|sub id|subid|اشتراك|رقم الاشتراك|كود الاشتراك'),
} as const;

const EXACT = 100;
const PART = 40;
const MIN_PART = 3;
const WEAK = 90;

/** How well a column name fits a synonym list: exact beats "the name contains the synonym"; very short synonyms must match exactly. */
export function scoreName(column: string, synonyms: readonly string[]): number {
  const n = normName(column);
  if (n === '') return 0;
  let best = 0;
  for (const s of synonyms) {
    if (s === '') continue;
    if (n === s) return EXACT;
    if (s.length >= MIN_PART && n.length >= MIN_PART && n.includes(s)) best = Math.max(best, PART - Math.min(30, Math.abs(n.length - s.length)));
  }
  return best;
}

/** Assigns each field its best free column (every column serves one field at most). */
function assign<F extends string>(columns: readonly string[], fields: readonly { field: F; synonyms: readonly string[]; weak?: string | null }[]): Record<F, string | null> {
  const pairs: { field: F; column: string; score: number; order: number }[] = [];
  fields.forEach(({ field, synonyms, weak }, order) => {
    for (const column of columns) {
      // `weak`: a name that fits a little less than a synonym (the members table's key column, in a table that refers to it).
      const score = Math.max(scoreName(column, synonyms), weak !== undefined && weak !== null && normName(column) === normName(weak) ? WEAK : 0);
      if (score > 0) pairs.push({ field, column, score, order });
    }
  });
  pairs.sort((a, b) => b.score - a.score || a.order - b.order || columns.indexOf(a.column) - columns.indexOf(b.column));
  const out = Object.fromEntries(fields.map(({ field }) => [field, null])) as Record<F, string | null>;
  const used = new Set<string>();
  for (const p of pairs) {
    if (out[p.field] !== null || used.has(p.column)) continue;
    out[p.field] = p.column;
    used.add(p.column);
  }
  return out;
}

export function guessMembers(db: SourceDb, table: string): MembersMap {
  const got = assign(db.columns(table), [
    { field: 'name' as const, synonyms: SYN.name },
    { field: 'phone' as const, synonyms: SYN.phone },
    { field: 'barcode' as const, synonyms: SYN.barcode },
    { field: 'key' as const, synonyms: SYN.key },
    { field: 'gender' as const, synonyms: SYN.gender },
    { field: 'notes' as const, synonyms: SYN.notes },
  ]);
  return { table, ...got };
}

const bestScore = (columns: readonly string[], synonyms: readonly string[]): number => columns.reduce((best, c) => Math.max(best, scoreName(c, synonyms)), 0);

export function guessSubscriptions(db: SourceDb, table: string, memberKey: string | null): SubscriptionsMap {
  const columns = db.columns(table);
  const got = assign(columns, [
    { field: 'member' as const, synonyms: SYN.memberRef, weak: memberKey },
    { field: 'start' as const, synonyms: SYN.start },
    { field: 'end' as const, synonyms: SYN.end },
    { field: 'package' as const, synonyms: SYN.package },
    { field: 'price' as const, synonyms: SYN.price },
    { field: 'paid' as const, synonyms: SYN.paid },
    { field: 'remaining' as const, synonyms: SYN.remaining },
    { field: 'days' as const, synonyms: SYN.days },
    { field: 'sessionsLeft' as const, synonyms: SYN.sessionsLeft },
    { field: 'key' as const, synonyms: SYN.key },
  ]);
  return { table, ...got };
}

export function guessPayments(db: SourceDb, table: string, memberKey: string | null): PaymentsMap {
  const columns = db.columns(table);
  const got = assign(columns, [
    { field: 'member' as const, synonyms: SYN.memberRef, weak: memberKey },
    { field: 'amount' as const, synonyms: SYN.amount },
    { field: 'date' as const, synonyms: SYN.date },
    { field: 'subscription' as const, synonyms: SYN.subRef },
  ]);
  return { table, ...got };
}

function pickMembersTable(db: SourceDb): string | null {
  let best: { name: string; score: number; rows: number } | null = null;
  for (const { name, rows } of db.tables()) {
    const score = bestScore(db.columns(name), SYN.name);
    const better = best === null || score > best.score || (score === best.score && rows > best.rows);
    if (better) best = { name, score, rows };
  }
  return best?.name ?? null;
}

export const generic: Mapper = {
  id: 'generic',
  detect: () => true,
  guess(db): Mapping {
    const tables = db.tables();
    const first = tables[0];
    if (first === undefined) return { members: { table: '', key: null, name: null, phone: null, barcode: null, gender: null, notes: null } };
    const membersTable = pickMembersTable(db) ?? first.name;
    const members = guessMembers(db, membersTable);

    let subscriptions: SubscriptionsMap | undefined;
    let payments: PaymentsMap | undefined;
    let subRank = 0;
    let payRank = 0;
    const ref = members.key === null ? SYN.memberRef : [...SYN.memberRef, normName(members.key)];
    for (const { name, rows } of tables) {
      if (name === membersTable) continue;
      const columns = db.columns(name);
      if (bestScore(columns, ref) === 0) continue;
      const start = bestScore(columns, SYN.start) > 0;
      const money = bestScore(columns, SYN.price) > 0 || bestScore(columns, SYN.amount) > 0;
      const date = bestScore(columns, SYN.date) > 0;
      const rank = rows + 1;
      // A subscriptions table has a start date; a payments table has an amount and a date but no start.
      if (start && rank > subRank) {
        subscriptions = guessSubscriptions(db, name, members.key);
        subRank = rank;
      } else if (!start && money && date && rank > payRank) {
        payments = guessPayments(db, name, members.key);
        payRank = rank;
      }
    }
    return { members, subscriptions, payments };
  },
};

/** The registry. The pilot's own mapper becomes a second entry; the first one that detects its file wins. */
export const MAPPERS: readonly Mapper[] = [generic];

export function guessMapping(db: SourceDb): Mapping {
  const mapper = MAPPERS.find((m) => m.detect(db.tables())) ?? generic;
  return mapper.guess(db);
}

/** The mapping after one change from the Columns section. A new table is guessed afresh; a new column replaces one field. */
export function changeMapping(db: SourceDb, mapping: Mapping, change: MappingChange): Mapping {
  if ('table' in change) {
    const { table } = change;
    if (change.group === 'members') return table === null ? mapping : { ...mapping, members: guessMembers(db, table) };
    if (change.group === 'subscriptions') return { ...mapping, subscriptions: table === null ? undefined : guessSubscriptions(db, table, mapping.members.key) };
    return { ...mapping, payments: table === null ? undefined : guessPayments(db, table, mapping.members.key) };
  }
  const { field, column } = change;
  const group = change.group === 'members' ? mapping.members : change.group === 'subscriptions' ? mapping.subscriptions : mapping.payments;
  if (group === undefined || !Object.hasOwn(group, field) || field === 'table') return mapping;
  return { ...mapping, [change.group]: { ...group, [field]: column } };
}
