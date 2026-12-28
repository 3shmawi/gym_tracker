// The only request the console makes: POST to owner_api. No automatic retry:
// a challenge works once.
import { apiBase } from './config.ts';
import { endSession, sessionEpoch, sessionLeft, sessionToken, touchSession } from './session.ts';
import * as shapes from './shapes.ts';

export const TIMEOUT_MS = 20_000;

/** Route → how its answer is read, and whether it carries the session. */
export const ROUTES = {
  sign_in_options: { session: false, parse: shapes.requestOptions },
  sign_in: { session: false, parse: shapes.signedIn },
  redeem: { session: false, parse: shapes.redeemed },
  register_options: { session: true, parse: shapes.creationOptions },
  add_passkey_options: { session: true, parse: shapes.creationOptions },
  register: { session: true, parse: shapes.registered },
  confirm_options: { session: true, parse: shapes.requestOptions },
  revoke_passkey: { session: true, parse: shapes.nothing },
  sign_out_everywhere: { session: true, parse: shapes.nothing },
  sign_out: { session: true, parse: shapes.nothing },
  security: { session: true, parse: shapes.securityData },
  audit: { session: true, parse: shapes.auditData },
  gyms: { session: true, parse: shapes.gymsData },
  gym: { session: true, parse: shapes.gymData },
  save_note: { session: true, parse: shapes.savedNote },
  add_place: { session: true, parse: shapes.addedPlace },
  resend_invite: { session: true, parse: shapes.resentInvite },
} as const;

export type Route = keyof typeof ROUTES;
export type Answer<R extends Route> = NonNullable<ReturnType<(typeof ROUTES)[R]['parse']>>;

const SERVER_ERRORS = [
  'throttled',
  'refused',
  'not_confirmed',
  'blocked',
  'second_passkey',
  'same_passkey',
  'too_many',
  'last_two',
  'passkey_not_found',
  'gym_not_found',
  'note_changed',
  'invalid_note',
  'terms_not_ready',
  'invalid_place',
  'already_coach',
  'place_exists',
  'no_invite',
  'forbidden_origin',
  'not_found',
  'no_session',
] as const;

/** `stale`: the session changed while the answer was on its way; ignore it. */
export type ApiError = (typeof SERVER_ERRORS)[number] | 'offline' | 'network' | 'error' | 'stale';
export type Result<T> = { readonly ok: true; readonly data: T } | { readonly ok: false; readonly error: ApiError };

const failed = (error: ApiError) => ({ ok: false, error }) as const;

export async function call<R extends Route>(route: R, body: object): Promise<Result<Answer<R>>> {
  const { session, parse } = ROUTES[route];
  const headers: Record<string, string> = { 'content-type': 'application/json' };
  if (session) {
    const token = sessionToken();
    if (token === null || sessionLeft() <= 0) {
      endSession();
      return failed('no_session');
    }
    headers['x-owner-session'] = token;
  }
  if (!navigator.onLine) return failed('offline');
  const epoch = sessionEpoch();
  const sentAt = Date.now();
  let status: number;
  let answer: Record<string, unknown> | null;
  try {
    const response = await fetch(apiBase(import.meta.env.VITE_SUPABASE_URL ?? '') + route, {
      method: 'POST',
      headers,
      body: JSON.stringify(body),
      credentials: 'omit',
      cache: 'no-store',
      referrerPolicy: 'no-referrer',
      redirect: 'error',
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    status = response.status;
    const raw = await response.text();
    try {
      answer = shapes.record(JSON.parse(raw));
    } catch {
      answer = null;
    }
  } catch {
    return failed(epoch === sessionEpoch() ? 'network' : 'stale');
  }
  if (epoch !== sessionEpoch()) return failed('stale');
  if (status === 200 && answer?.ok === true) {
    const data = parse(answer);
    if (data === null) return failed('error');
    if (session) touchSession(sentAt);
    return { ok: true, data: data as Answer<R> };
  }
  const error = answer?.ok === false ? SERVER_ERRORS.find((known) => known === answer.error) : undefined;
  if (error === 'no_session') endSession();
  return failed(error ?? 'error');
}
