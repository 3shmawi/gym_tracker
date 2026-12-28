// Every action and result the database can write to the log (migrations 0072
// to 0078; test/i18n.test.ts compares this list with them).

export const LOG_ACTIONS = [
  'add_passkey',
  'add_place',
  'block_lifted',
  'code_created',
  'confirmation',
  'note_saved',
  'passkey_added',
  'passkey_counter',
  'passkeys_replaced',
  'recovery_started',
  'resend_invite',
  'revoke_passkey',
  'session_closed',
  'setup_started',
  'sign_in',
  'sign_out',
  'sign_out_everywhere',
] as const;

export const LOG_RESULTS = ['ok', 'refused', 'failed'] as const;

export type LogAction = (typeof LOG_ACTIONS)[number];
export type LogResult = (typeof LOG_RESULTS)[number];
