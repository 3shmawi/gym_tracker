// Errors of the desk's business functions as short, translated sentences.
// Raw codes, messages and stacks are never shown.
import { DeskError, type DeskErrorCode } from '../desksync/errors';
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
  package_inactive: 'dk.err.rule',
  not_active: 'dk.err.rule',
  already_frozen: 'dk.err.rule',
  not_frozen: 'dk.err.rule',
  freeze_limit: 'dk.err.rule',
  discount_limit: 'dk.err.rule',
  overpaid: 'dk.err.rule',
  owner_row: 'dk.err.generic',
};

/** The message key for any error thrown by a desk write. */
export function errorKey(error: unknown): MessageKey {
  if (error instanceof DeskError) return BY_CODE[error.code];
  if (error instanceof DeskRuleError && error.code === 'read_only') return 'dk.err.read_only';
  return 'dk.err.generic';
}

/** The field a `DeskError` is about (`name`, `phone`, …), when it has one. */
export const errorField = (error: unknown): string | null => (error instanceof DeskError && error.field !== undefined ? error.field : null);
