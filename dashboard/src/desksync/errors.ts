// Errors of the desk's business functions (W2a). The message is the code:
// user text is never echoed back (it can hold anything).
export type DeskErrorCode =
  // input (with `field`)
  | 'required'
  | 'too_long'
  | 'invalid'
  | 'out_of_range'
  // rules
  | 'forbidden'
  | 'owner_needed'
  | 'not_found'
  | 'package_inactive'
  | 'not_active'
  | 'already_frozen'
  | 'not_frozen'
  | 'already_voided'
  | 'freeze_limit'
  | 'discount_limit'
  | 'overpaid'
  | 'barcode_taken'
  | 'cash_open'
  | 'duplicate'
  | 'customer_required'
  | 'product_unavailable'
  | 'limit'
  | 'owner_row';

export class DeskError extends Error {
  readonly code: DeskErrorCode;
  readonly field?: string;

  constructor(code: DeskErrorCode, field?: string) {
    super(code);
    this.name = 'DeskError';
    this.code = code;
    if (field !== undefined) this.field = field;
  }
}
