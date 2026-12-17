// Errors of the desk's business functions as short, translated sentences.
// Raw codes, messages and stacks are never shown.
import { DoorCodeError } from '../desksync/doorCode';
import { DeskError, type DeskErrorCode } from '../desksync/errors';
import { RequestDecideError } from '../desksync/requests';
import { StaffError } from '../desksync/staff';
import { DeskRuleError } from '../desksync/store';
import type { MessageKey } from '../i18n';

const BY_CODE: Record<DeskErrorCode, MessageKey> = {
  required: 'dk.err.required',
  too_long: 'dk.err.too_long',
  invalid: 'dk.err.invalid',
  out_of_range: 'dk.err.out_of_range',
  forbidden: 'dk.err.forbidden',
  owner_needed: 'dk.err.owner_needed',
  not_found: 'dk.err.not_found',
  already_voided: 'dk.err.already_voided',
  barcode_taken: 'dk.err.barcode_taken',
  package_inactive: 'dk.err.package_inactive',
  not_active: 'dk.err.not_active',
  already_frozen: 'dk.err.already_frozen',
  not_frozen: 'dk.err.not_frozen',
  freeze_limit: 'dk.err.freeze_limit',
  discount_limit: 'dk.err.discount_limit',
  overpaid: 'dk.err.overpaid',
  cash_open: 'dk.err.cash_open',
  duplicate: 'dk.err.duplicate',
  customer_required: 'dk.err.customer_required',
  product_unavailable: 'dk.err.product_unavailable',
  limit: 'dk.err.limit',
  owner_row: 'dk.err.generic',
};

/** The message key for any error thrown by a desk write. */
export function errorKey(error: unknown): MessageKey {
  if (error instanceof DeskError) return BY_CODE[error.code];
  if (error instanceof DeskRuleError && error.code === 'read_only') return 'dk.err.read_only';
  if (error instanceof DoorCodeError) return `dk.door.err.${error.reason}`;
  if (error instanceof RequestDecideError) return `dk.req.err.${error.reason}`;
  return 'dk.err.generic';
}

/** The field a `DeskError` is about (`name`, `phone`, …), when it has one. */
export const errorField = (error: unknown): string | null => (error instanceof DeskError && error.field !== undefined ? error.field : null);

/** The message for a failed PIN change (`StaffError` codes of the Rust commands); never echoes a PIN. */
export function pinErrorKey(error: unknown): { key: MessageKey; field: 'pin' | 'ownerPin' | null } {
  const code = error instanceof StaffError ? error.code : '';
  if (code === 'bad_pin') return { key: 'dk.set.pin.bad', field: 'pin' };
  if (code === 'owner_pin_wrong' || code === 'locked') return { key: 'dk.set.pin.ownerWrong', field: 'ownerPin' };
  return { key: 'dk.set.pin.generic', field: null };
}
