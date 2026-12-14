// Linking a customer to an Azm account (docs/designs/gym_desk.md §6.14). The
// link itself belongs to the server: the desk only asks for a one-time code and
// shows "Linked to Azm" from the rows it pulled. The desk never unlinks.
import { DeskApiError, type DeskApi } from './api';
import { requireActive, type Actor } from './ctx';
import { DeskError } from './errors';
import type { DeskStore } from './store';

/** Where the code is shown: the code (6 characters) and when it ends (UTC ms). */
export interface IssuedCode {
  code: string;
  expiresAt: number;
}

export type LinkCodeFailure = 'offline' | 'not_synced' | 'throttled' | 'not_active' | 'failed';

/** An error with a short code the screen turns into a sentence; never carries the code. */
export class LinkCodeError extends Error {
  readonly reason: LinkCodeFailure;
  constructor(reason: LinkCodeFailure) {
    super(reason);
    this.name = 'LinkCodeError';
    this.reason = reason;
  }
}

/** The active link of a customer (when it was made), or null. */
export async function activeLink(store: DeskStore, customerId: string): Promise<{ linkedAt: number } | null> {
  const rows = await store.read<{ linked_at: number }>(
    'SELECT linked_at FROM desk_customer_links WHERE customer_id = ? AND unlinked_at IS NULL ORDER BY linked_at DESC LIMIT 1',
    [customerId],
  );
  const row = rows[0];
  return row === undefined ? null : { linkedAt: row.linked_at };
}

/** The customer's create tx has not reached the server yet (the server would say `unknown_customer`). */
async function notSyncedYet(store: DeskStore, customerId: string): Promise<boolean> {
  const rows = await store.read<{ n: number }>(
    `SELECT count(*) AS n FROM outbox
      WHERE status IS NULL AND "table" = 'customers' AND action = 'insert' AND json_extract("row", '$.id') = ?`,
    [customerId],
  );
  return (rows[0]?.n ?? 0) > 0;
}

/**
 * Asks the server for a link code for [customerId]. Any active staff member may
 * (it is a customer edit). A new code ends the older unused ones of the customer.
 */
export async function requestLinkCode(deps: { store: DeskStore; api: Pick<DeskApi, 'linkCode'>; clock?: () => number }, actor: Actor, customerId: string): Promise<IssuedCode> {
  requireActive(actor);
  const rows = await deps.store.read<{ anonymized_at: number | null; archived_at: number | null }>('SELECT anonymized_at, archived_at FROM customers WHERE id = ?', [customerId]);
  const customer = rows[0];
  if (customer === undefined || customer.anonymized_at !== null || customer.archived_at !== null) throw new DeskError('not_found');
  if (await activeLink(deps.store, customerId)) throw new DeskError('duplicate');
  if (await notSyncedYet(deps.store, customerId)) throw new LinkCodeError('not_synced');
  try {
    const issued = await deps.api.linkCode(customerId);
    const expiresAt = Date.parse(issued.expires_at);
    return { code: issued.code, expiresAt: Number.isFinite(expiresAt) ? expiresAt : (deps.clock ?? Date.now)() + 24 * 60 * 60 * 1000 };
  } catch (error: unknown) {
    if (!(error instanceof DeskApiError)) throw new LinkCodeError('failed');
    if (error.status === 0 || error.status >= 500) throw new LinkCodeError('offline');
    if (error.status === 404) throw new LinkCodeError('not_synced');
    if (error.status === 429) throw new LinkCodeError('throttled');
    if (error.status === 403) throw new LinkCodeError('not_active');
    throw new LinkCodeError('failed');
  }
}
