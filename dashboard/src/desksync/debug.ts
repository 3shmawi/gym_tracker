import type { DeskStore } from './store';
import { uuidv7 } from './ids';

/** The debug screen has no staff yet (W1a-2): its writes are signed by this fixed id. */
export const DEBUG_STAFF_ID = '00000000-0000-7000-8000-000000000000';

/** Inserts one customer with the next barcode `A` + 8 digits (counter `next_barcode` in meta). */
export async function writeTestCustomer(store: DeskStore, now: number = Date.now()): Promise<string> {
  const n = Number((await store.getMeta('next_barcode')) ?? '1');
  const barcode = `A${String(n).padStart(8, '0')}`;
  await store.write(
    [
      {
        table: 'customers',
        action: 'insert',
        row: {
          id: uuidv7(now),
          staff_id: DEBUG_STAFF_ID,
          name: 'Test customer',
          phone: null,
          gender: null,
          birth_year: null,
          photo_id: null,
          barcode,
          notes: null,
          azm_membership_id: null,
          source: 'desk',
          source_id: null,
          archived_at: null,
          anonymized_at: null,
          updated_at: now,
        },
      },
    ],
    { meta: { next_barcode: String(n + 1) } },
  );
  return barcode;
}
