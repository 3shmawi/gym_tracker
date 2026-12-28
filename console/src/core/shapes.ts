// Every answer is checked by hand before the page uses it.
import type { PublicKeyCredentialCreationOptionsJSON, PublicKeyCredentialRequestOptionsJSON } from '@simplewebauthn/browser';

export interface Passkey {
  readonly id: string;
  readonly label: string;
  readonly synced: boolean;
  readonly createdAt: string;
  readonly lastUsedAt: string | null;
  readonly current: boolean;
}

export interface OpenSession {
  readonly passkey: string;
  readonly createdAt: string;
  readonly lastSeenAt: string;
  readonly current: boolean;
}

export interface LogRow {
  readonly id: number;
  readonly at: string;
  readonly action: string;
  readonly result: string;
}

export interface SecurityData {
  readonly passkeys: readonly Passkey[];
  readonly sessions: readonly OpenSession[];
  readonly log: readonly LogRow[];
  readonly blocked: boolean;
  readonly blockedUntil: string | null;
  readonly alertsFailing: number;
}

export interface AuditRow extends LogRow {
  readonly gym: string | null;
  readonly reason: string | null;
  readonly passkey: string | null;
  /** The label the action was about, such as a passkey's name. */
  readonly about: string | null;
}

export interface AuditChain {
  /** The first entry that doesn't fit; null while the chain is whole. */
  readonly brokenAt: number | null;
  readonly lastId: number | null;
  readonly lastHash: string | null;
}

export interface AuditData {
  readonly rows: readonly AuditRow[];
  readonly more: boolean;
  /** Only with the newest page. */
  readonly chain: AuditChain | null;
}

export type Parse<T> = (body: Record<string, unknown>) => T | null;

export function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
}

const text = (v: unknown): v is string => typeof v === 'string';
const date = (v: unknown): v is string => text(v) && Number.isFinite(Date.parse(v));
const dateOrNull = (v: unknown): v is string | null => v === null || date(v);
const textOrNull = (v: unknown): v is string | null => v === null || text(v);
const flag = (v: unknown): v is boolean => typeof v === 'boolean';
const count = (v: unknown): v is number => Number.isSafeInteger(v) && (v as number) >= 0;
const countOrNull = (v: unknown): v is number | null => v === null || count(v);
const hashOrNull = (v: unknown): v is string | null => v === null || (text(v) && /^[0-9a-f]{64}$/.test(v));

function list<T>(value: unknown, item: (row: Record<string, unknown>) => T | null): T[] | null {
  if (!Array.isArray(value)) return null;
  const out: T[] = [];
  for (const raw of value) {
    const row = record(raw);
    const parsed = row && item(row);
    if (!parsed) return null;
    out.push(parsed);
  }
  return out;
}

export const nothing: Parse<Record<string, never>> = () => ({});

export const signedIn: Parse<{ token: string }> = ({ token }) =>
  text(token) && /^[A-Za-z0-9_-]{43}$/.test(token) ? { token } : null;

export const redeemed: Parse<{ token: string; recovery: boolean }> = (body) => {
  const session = signedIn(body);
  return session && flag(body.recovery) ? { ...session, recovery: body.recovery } : null;
};

export const registered: Parse<{ done: boolean }> = ({ done }) => (flag(done) ? { done } : null);

export const requestOptions: Parse<{ options: PublicKeyCredentialRequestOptionsJSON }> = ({ options }) => {
  const o = record(options);
  return o && text(o.challenge) && text(o.rpId) && o.userVerification === 'required'
    ? { options: o as unknown as PublicKeyCredentialRequestOptionsJSON }
    : null;
};

export const creationOptions: Parse<{ options: PublicKeyCredentialCreationOptionsJSON }> = ({ options }) => {
  const o = record(options);
  const rp = record(o?.rp);
  const user = record(o?.user);
  return o && rp && user && text(o.challenge) && text(rp.id) && text(user.id) && text(user.name) && Array.isArray(o.pubKeyCredParams)
    ? { options: o as unknown as PublicKeyCredentialCreationOptionsJSON }
    : null;
};

export const securityData: Parse<SecurityData> = (body) => {
  const passkeys = list<Passkey>(body.passkeys, (k) =>
    text(k.id) && text(k.label) && flag(k.synced) && date(k.created_at) && dateOrNull(k.last_used_at) && flag(k.current)
      ? { id: k.id, label: k.label, synced: k.synced, createdAt: k.created_at, lastUsedAt: k.last_used_at, current: k.current }
      : null,
  );
  const sessions = list<OpenSession>(body.sessions, (s) =>
    text(s.passkey) && date(s.created_at) && date(s.last_seen_at) && flag(s.current)
      ? { passkey: s.passkey, createdAt: s.created_at, lastSeenAt: s.last_seen_at, current: s.current }
      : null,
  );
  const log = list<LogRow>(body.log, (l) =>
    count(l.id) && date(l.at) && text(l.action) && text(l.result) ? { id: l.id, at: l.at, action: l.action, result: l.result } : null,
  );
  const { blocked, blocked_until: blockedUntil, alerts_failing: alertsFailing } = body;
  return passkeys && sessions && log && flag(blocked) && dateOrNull(blockedUntil) && count(alertsFailing)
    ? { passkeys, sessions, log, blocked, blockedUntil, alertsFailing }
    : null;
};

function auditChain(value: unknown): AuditChain | null {
  const c = record(value);
  return c && countOrNull(c.broken_at) && countOrNull(c.last_id) && hashOrNull(c.last_hash)
    ? { brokenAt: c.broken_at, lastId: c.last_id, lastHash: c.last_hash }
    : null;
}

export const auditData: Parse<AuditData> = (body) => {
  const rows = list<AuditRow>(body.rows, (r) =>
    count(r.id) && date(r.at) && text(r.action) && text(r.result) && textOrNull(r.gym) && textOrNull(r.reason) && textOrNull(r.passkey) && textOrNull(r.about)
      ? { id: r.id, at: r.at, action: r.action, result: r.result, gym: r.gym, reason: r.reason, passkey: r.passkey, about: r.about }
      : null,
  );
  const chain = body.chain === null ? null : auditChain(body.chain);
  return rows && flag(body.more) && (body.chain === null || chain) ? { rows, more: body.more, chain } : null;
};
