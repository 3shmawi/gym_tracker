// Writes the plan: packages first (one tx), then ONE tx per customer (the
// customer, their new subscriptions and payments, and the voids of the ones
// they replace). Every tx goes through the same DeskStore.write as a sale at
// the counter, so the shared rules and the outbox chain apply. Re-running is
// safe: customers are found by `source_id`, and a customer whose bundle hash
// did not change writes nothing. docs/designs/gym_desk.md §6.9.
import { requireOwner, type Actor, type DeskCtx } from '../desksync/ctx';
import { formatBarcode, nextBarcode } from '../desksync/customers';
import { businessDate } from '../desksync/days';
import { listPackages } from '../desksync/packages';
import { loadSettings } from '../desksync/settings';
import type { Row, WriteOp } from '../desksync/store';
import { searchKey } from '../desksync/text';
import type { Bundle, Plan, PlanCustomer, ProblemCode } from './plan';

export const META_INDEX = 'import_index';
export const META_LAST = 'import_last';
export const META_GO_LIVE = 'go_live_at';

/** Why an import did not start (nothing was written), or how it stopped. */
export class ImportError extends Error {
  readonly code: 'live' | 'nothing' | 'failed';
  /** For `failed`: customers finished before the stop, and the total. */
  readonly done: number;
  readonly total: number;
  constructor(code: ImportError['code'], done = 0, total = 0, options?: ErrorOptions) {
    super(code, options);
    this.name = 'ImportError';
    this.code = code;
    this.done = done;
    this.total = total;
  }
}

/** Counts and a time. No names, phones or other personal data (it is kept in `meta`). */
export interface ImportReport {
  at: number;
  /** What the file held (after the rows that were left out). */
  members: number;
  subscriptions: number;
  payments: number;
  imported: number;
  updated: number;
  replaced: number;
  unchanged: number;
  archived: number;
  /** Imported customers missing from the file that were left alone: they have rows made at the desk. */
  kept: number;
  /** File rows that could not be used (no name, unknown member, no start date, ...). */
  skipped: number;
  /** Everything listed under "needs a look". */
  problems: number;
  packages: number;
}

export interface Progress {
  done: number;
  total: number;
}

export interface RunOptions {
  onProgress?: (progress: Progress) => void;
  /** Yield to the window after this many customers (default 10). */
  yieldEvery?: number;
  /** Save the bundle-hash index after this many customers (default 25). */
  flushEvery?: number;
}

const SKIPPED: readonly ProblemCode[] = ['member_no_name', 'member_duplicate_key', 'sub_unknown_member', 'sub_no_start', 'pay_unknown_member', 'pay_no_subscription', 'pay_bad_amount'];

const yieldToWindow = (): Promise<void> => new Promise((resolve) => setTimeout(resolve, 0));

export interface ImportState {
  /** ms of the Go live click, or null while the parallel run goes on. */
  goLiveAt: number | null;
  last: ImportReport | null;
}

function parseReport(text: string | null): ImportReport | null {
  if (text === null) return null;
  try {
    const v = JSON.parse(text) as Partial<ImportReport> | null;
    if (v === null || typeof v !== 'object' || typeof v.at !== 'number') return null;
    const n = (x: unknown): number => (typeof x === 'number' && Number.isFinite(x) ? x : 0);
    return { at: v.at, members: n(v.members), subscriptions: n(v.subscriptions), payments: n(v.payments), imported: n(v.imported), updated: n(v.updated), replaced: n(v.replaced), unchanged: n(v.unchanged), archived: n(v.archived), kept: n(v.kept), skipped: n(v.skipped), problems: n(v.problems), packages: n(v.packages) };
  } catch {
    return null;
  }
}

export async function importState(ctx: Pick<DeskCtx, 'store'>): Promise<ImportState> {
  const live = Number(await ctx.store.getMeta(META_GO_LIVE));
  return { goLiveAt: Number.isFinite(live) && live > 0 ? live : null, last: parseReport(await ctx.store.getMeta(META_LAST)) };
}

/** Go live: from now on the desk is the only program, and re-importing stops. Owner only. */
export async function goLive(ctx: DeskCtx, actor: Actor): Promise<void> {
  requireOwner(actor);
  if ((await importState(ctx)).goLiveAt !== null) return;
  await ctx.store.setMeta(META_GO_LIVE, String(ctx.clock()));
}

/** The desk's current view of what an import would meet: for `buildPlan`. */
export async function loadExisting(ctx: Pick<DeskCtx, 'store'>): Promise<{ customers: { id: string; source: string; source_id: string | null; barcode: string }[]; packages: { id: string; name: string }[] }> {
  const customers = await ctx.store.read<{ id: string; source: string; source_id: string | null; barcode: string }>('SELECT id, source, source_id, barcode FROM customers');
  const packages = (await listPackages(ctx.store, { includeInactive: true })).map((p) => ({ id: p.id, name: p.name }));
  return { customers, packages };
}

interface StoredCustomer extends Row {
  id: string;
  name: string;
  phone: string | null;
  gender: string | null;
  notes: string | null;
  barcode: string;
  source_id: string | null;
  archived_at: number | null;
  anonymized_at: number | null;
}

function readIndex(text: string | null): Record<string, string> {
  if (text === null) return {};
  try {
    const v = JSON.parse(text) as unknown;
    if (v === null || typeof v !== 'object' || Array.isArray(v)) return {};
    return Object.fromEntries(Object.entries(v).filter((e): e is [string, string] => typeof e[1] === 'string'));
  } catch {
    return {};
  }
}

function sameFields(row: StoredCustomer, c: PlanCustomer): boolean {
  return row.name === c.name && row.phone === c.phone && row.gender === c.gender && row.notes === c.notes && (c.barcode === null || row.barcode === c.barcode) && row.archived_at === null;
}

/** Imports (or re-imports) the plan. Throws ImportError: `live` (after Go live), `nothing`, or `failed` with how far it got. */
export async function runImport(ctx: DeskCtx, actor: Actor, plan: Plan, options: RunOptions = {}): Promise<ImportReport> {
  requireOwner(actor);
  const { store } = ctx;
  if ((await importState(ctx)).goLiveAt !== null) throw new ImportError('live');
  if (plan.blocker !== null || plan.bundles.length === 0) throw new ImportError('nothing');
  const total = plan.bundles.length;
  const yieldEvery = options.yieldEvery ?? 10;
  const flushEvery = options.flushEvery ?? 25;
  const report: ImportReport = { at: ctx.clock(), members: plan.counts.members, subscriptions: plan.counts.subscriptions, payments: plan.counts.payments, imported: 0, updated: 0, replaced: 0, unchanged: 0, archived: 0, kept: 0, skipped: 0, problems: 0, packages: 0 };
  for (const p of plan.problems) {
    report.problems += p.count;
    if (SKIPPED.includes(p.code)) report.skipped += p.count;
  }
  let done = 0;
  const index = new Map(Object.entries(readIndex(await store.getMeta(META_INDEX))));
  let dirty = false;
  const flush = async (): Promise<void> => {
    if (!dirty) return;
    await store.setMeta(META_INDEX, JSON.stringify(Object.fromEntries(index)));
    dirty = false;
  };

  try {
    // ---- packages ----
    const byName = new Map((await listPackages(store, { includeInactive: true })).map((p) => [searchKey(p.name), p.id]));
    const fresh: WriteOp[] = [];
    for (const pkg of plan.packages) {
      const key = searchKey(pkg.name);
      if (byName.has(key)) continue;
      const id = ctx.newId();
      byName.set(key, id);
      fresh.push({
        table: 'packages',
        action: 'insert',
        row: { id, staff_id: actor.staff.id, name: pkg.name, days: pkg.days, sessions: null, list_price: pkg.listPrice, max_freeze_days: 0, private: 0, active: 0, updated_at: ctx.clock() },
      });
    }
    if (fresh.length > 0) await store.write(fresh);
    report.packages = fresh.length;

    // ---- what is there already ----
    const stored = new Map<string, StoredCustomer>();
    for (const row of await store.read<StoredCustomer>("SELECT * FROM customers WHERE source = 'import' AND source_id IS NOT NULL")) stored.set(row.source_id ?? '', row);
    const activeSubs = new Map<string, string[]>();
    const activeRows = await store.read<{ id: string; customer_id: string }>(
      "SELECT s.id, s.customer_id FROM subscriptions s WHERE s.source = 'import' AND NOT EXISTS (SELECT 1 FROM subscription_events e WHERE e.subscription_id = s.id AND e.kind = 'voided')",
    );
    for (const r of activeRows) activeSubs.set(r.customer_id, [...(activeSubs.get(r.customer_id) ?? []), r.id]);
    const settings = await loadSettings(store);

    // ---- one tx per customer ----
    for (const bundle of plan.bundles) {
      await writeCustomer(bundle);
      done += 1;
      options.onProgress?.({ done, total });
      if (done % flushEvery === 0) await flush();
      if (done % yieldEvery === 0) await yieldToWindow();
    }

    async function writeCustomer(bundle: Bundle): Promise<void> {
      const c = bundle.customer;
      const row = stored.get(c.sourceId);
      // A customer who was "deleted" at the desk is left alone.
      if (row !== undefined && row.anonymized_at !== null) {
        report.unchanged += 1;
        return;
      }
      const ops: WriteOp[] = [];
      const meta: Record<string, string> = {};
      let customerId: string;
      let isNew = false;
      let fieldsChanged = false;
      if (row === undefined) {
        isNew = true;
        customerId = ctx.newId();
        let barcode = c.barcode;
        if (barcode === null) {
          const n = await nextBarcode(store);
          barcode = formatBarcode(n);
          meta.next_barcode = String(n + 1);
        }
        ops.push({
          table: 'customers',
          action: 'insert',
          row: {
            id: customerId,
            staff_id: actor.staff.id,
            name: c.name,
            phone: c.phone,
            gender: c.gender,
            birth_year: null,
            photo_id: null,
            barcode,
            notes: c.notes,
            azm_membership_id: null,
            source: 'import',
            source_id: c.sourceId,
            archived_at: null,
            anonymized_at: null,
            updated_at: ctx.clock(),
          },
        });
      } else {
        customerId = row.id;
        if (!sameFields(row, c)) {
          fieldsChanged = true;
          ops.push({
            table: 'customers',
            action: 'update',
            row: { ...row, name: c.name, phone: c.phone, gender: c.gender, notes: c.notes, barcode: c.barcode ?? row.barcode, archived_at: null, staff_id: actor.staff.id, updated_at: ctx.clock() },
          });
        }
      }

      const changed = isNew || index.get(c.sourceId) !== bundle.hash;
      let replaced = false;
      if (changed) {
        const old = activeSubs.get(customerId) ?? [];
        const today = businessDate(ctx, settings);
        for (const subId of old) {
          replaced = true;
          ops.push({ table: 'subscription_events', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, subscription_id: subId, kind: 'voided', on_date: today, days: null, reason: 'import_replaced' } });
        }
        const subIds = new Map<string, string>();
        for (const sub of bundle.subs) {
          const id = ctx.newId();
          subIds.set(sub.sourceId, id);
          ops.push({
            table: 'subscriptions',
            action: 'insert',
            row: {
              id,
              staff_id: actor.staff.id,
              customer_id: customerId,
              package_id: byName.get(searchKey(sub.packageName)) ?? '',
              pkg_name: sub.packageName,
              pkg_days: sub.days,
              pkg_sessions: sub.sessions,
              start_date: sub.startDate,
              list_price: sub.price,
              discount: 0,
              agreed_price: sub.price,
              discount_approved_by: null,
              coach_name: null,
              source: 'import',
              source_id: sub.sourceId,
            },
          });
        }
        for (const pay of bundle.payments) {
          ops.push({
            table: 'payments',
            action: 'insert',
            row: {
              id: ctx.newId(),
              staff_id: actor.staff.id,
              customer_id: customerId,
              kind: 'payment',
              amount: pay.amount,
              method: 'cash',
              subscription_id: subIds.get(pay.subSourceId) ?? null,
              sale_id: null,
              refund_of: null,
              cash_session_id: null,
              business_date: pay.date,
              source: 'import',
            },
          });
        }
      }

      if (ops.length === 0) {
        report.unchanged += 1;
        index.set(c.sourceId, bundle.hash);
        return;
      }
      await store.write(ops, Object.keys(meta).length > 0 ? { meta } : {});
      index.set(c.sourceId, bundle.hash);
      dirty = true;
      if (isNew) report.imported += 1;
      else if (replaced || changed) report.replaced += 1;
      else if (fieldsChanged) report.updated += 1;
    }

    // ---- customers the file no longer has ----
    const inFile = new Set(plan.bundles.map((b) => b.customer.sourceId));
    for (const [sourceId, row] of stored) {
      if (inFile.has(sourceId) || row.archived_at !== null || row.anonymized_at !== null) continue;
      const own = await store.read<{ n: number }>(
        `SELECT (SELECT count(*) FROM subscriptions WHERE customer_id = ? AND source <> 'import')
              + (SELECT count(*) FROM payments WHERE customer_id = ? AND source <> 'import')
              + (SELECT count(*) FROM check_ins WHERE customer_id = ?)
              + (SELECT count(*) FROM sales WHERE customer_id = ?) AS n`,
        [row.id, row.id, row.id, row.id],
      );
      if ((own[0]?.n ?? 0) > 0) {
        report.kept += 1;
        continue;
      }
      await store.write([{ table: 'customers', action: 'update', row: { ...row, archived_at: ctx.clock(), staff_id: actor.staff.id, updated_at: ctx.clock() } }]);
      index.delete(sourceId);
      dirty = true;
      report.archived += 1;
    }
  } catch (error: unknown) {
    await flush().catch(() => undefined);
    throw new ImportError('failed', done, total, { cause: error });
  }
  await flush();
  await store.setMeta(META_LAST, JSON.stringify(report));
  return report;
}
