// Check-in requests from the Azm app, recorded by the desk (docs/designs/gym_desk.md
// §6.14). After each pull, every pending request this desk has not handled
// becomes the official check-in, by the same decision as a scan.
//
// The actor is the OWNER's staff row (`meta.owner_staff_id`): the check-in is
// the desk's own record, made by the desk itself, and the owner row always
// exists on a paired desk. There is no separate "system" staff row.
import { ownerStaffId, type Actor, type DeskCtx } from './ctx';
import { checkInFromRequest, type AppRequest } from './checkin';
import { DeskError } from './errors';
import { parseStaff, type RawStaff } from './staff';
import { DeskRuleError } from './store';

/** At most this many requests per pass (the next pass takes the rest). */
const BATCH = 200;

/**
 * Records the pending requests. Returns how many check-in rows were written.
 * Never throws: a request that cannot be recorded now (the customer is not here
 * yet, the desk is read-only) stays pending and is tried again after the next pull.
 */
export async function recordPendingRequests(ctx: DeskCtx): Promise<number> {
  let written = 0;
  try {
    if (await ctx.store.isReadOnly()) return 0;
    const ownerRows = await ctx.store.read<RawStaff>('SELECT id, name, role, permissions, active FROM desk_staff WHERE id = ?', [await ownerStaffId(ctx.store)]);
    const ownerRow = ownerRows[0];
    if (ownerRow === undefined) return 0;
    const actor: Actor = { staff: parseStaff(ownerRow) };
    const pending = await ctx.store.read<AppRequest>(
      "SELECT id, customer_id, at, business_date, hint FROM checkin_requests WHERE handled_at IS NULL AND status = 'pending' ORDER BY at, id LIMIT ?",
      [BATCH],
    );
    for (const request of pending) {
      try {
        const outcome = await checkInFromRequest(ctx, actor, request);
        if (outcome.kind === 'ok' || outcome.kind === 'refused') written += 1;
      } catch (error: unknown) {
        // Read-only (trial over): stop. Anything else: leave this one for the next pass.
        if (error instanceof DeskRuleError && error.code === 'read_only') break;
        if (error instanceof DeskError) continue;
        continue;
      }
    }
  } catch {
    // Never fails a sync run.
  }
  return written;
}
