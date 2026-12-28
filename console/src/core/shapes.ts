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

export interface GymRow {
  readonly id: string;
  readonly name: string;
  readonly kind: 'gym' | 'coach';
  readonly demo: boolean;
  readonly owner: string | null;
  readonly ownerPending: boolean;
  /** Null: no license row, so no limit. */
  readonly license: string | null;
  readonly trialUntil: string | null;
  readonly cloudUntil: string | null;
  readonly members: number;
  readonly createdAt: string;
  readonly lastActivity: string | null;
}

export interface GymsData {
  readonly gyms: readonly GymRow[];
  /** Only the first 500 were sent. */
  readonly more: boolean;
  readonly alertsFailing: number;
  /** The published terms version; null: nothing can be added yet. */
  readonly terms: string | null;
}

/** The pending invite of a gym or coach with no owner yet. */
export interface Invite {
  readonly sentAt: string;
  readonly expiresAt: string;
  readonly expired: boolean;
}

export interface Desk {
  readonly appVersion: string | null;
  readonly latestVersion: string | null;
  readonly lastSeenAt: string | null;
  readonly pairedAt: string;
}

export interface Activity {
  readonly at: string;
  readonly what: string;
}

export interface Note {
  readonly body: string;
  readonly version: number;
  readonly updatedAt: string;
}

export interface GymData extends GymRow {
  readonly ownerEmail: string | null;
  readonly staff: number;
  readonly desk: Desk | null;
  readonly activity: readonly Activity[];
  readonly note: Note | null;
  readonly invite: Invite | null;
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

const uuid = (v: unknown): v is string => text(v) && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(v);

function gymRow(g: Record<string, unknown>): GymRow | null {
  const { id, name, kind, demo, owner, license, members } = g;
  const { owner_pending: ownerPending, trial_until: trialUntil, cloud_until: cloudUntil, created_at: createdAt, last_activity: lastActivity } = g;
  return uuid(id) && text(name) && (kind === 'gym' || kind === 'coach') && flag(demo) && textOrNull(owner) && flag(ownerPending) &&
    textOrNull(license) && dateOrNull(trialUntil) && dateOrNull(cloudUntil) && count(members) && date(createdAt) && dateOrNull(lastActivity)
    ? { id, name, kind, demo, owner, ownerPending, license, trialUntil, cloudUntil, members, createdAt, lastActivity }
    : null;
}

export const gymsData: Parse<GymsData> = (body) => {
  const gyms = list<GymRow>(body.gyms, gymRow);
  const { more, alerts_failing: alertsFailing, terms = null } = body;
  return gyms && flag(more) && count(alertsFailing) && textOrNull(terms) ? { gyms, more, alertsFailing, terms } : null;
};

function desk(value: unknown): Desk | null {
  const d = record(value);
  return d && textOrNull(d.app_version) && textOrNull(d.latest_version) && dateOrNull(d.last_seen_at) && date(d.paired_at)
    ? { appVersion: d.app_version, latestVersion: d.latest_version, lastSeenAt: d.last_seen_at, pairedAt: d.paired_at }
    : null;
}

function note(value: unknown): Note | null {
  const n = record(value);
  return n && text(n.body) && count(n.version) && n.version > 0 && date(n.updated_at) ? { body: n.body, version: n.version, updatedAt: n.updated_at } : null;
}

function invite(value: unknown): Invite | null {
  const i = record(value);
  return i && date(i.sent_at) && date(i.expires_at) && flag(i.expired) ? { sentAt: i.sent_at, expiresAt: i.expires_at, expired: i.expired } : null;
}

export const gymData: Parse<GymData> = (body) => {
  const row = gymRow(body);
  const activity = list<Activity>(body.activity, (a) => (date(a.at) && text(a.what) ? { at: a.at, what: a.what } : null));
  const paired = body.desk === null ? null : desk(body.desk);
  const saved = body.note === null ? null : note(body.note);
  const { owner_email: ownerEmail, staff, invite: raw = null } = body;
  const waiting = raw === null ? null : invite(raw);
  return row && activity && textOrNull(ownerEmail) && count(staff) && (body.desk === null || paired) && (body.note === null || saved) && (raw === null || waiting)
    ? { ...row, ownerEmail, staff, desk: paired, activity, note: saved, invite: waiting }
    : null;
};

export const savedNote: Parse<{ note: Note | null }> = (body) => {
  if (body.note === null) return { note: null };
  const saved = note(body.note);
  return saved ? { note: saved } : null;
};

export const addedPlace: Parse<{ gymId: string; expiresAt: string }> = ({ gym_id: gymId, expires_at: expiresAt }) =>
  uuid(gymId) && date(expiresAt) ? { gymId, expiresAt } : null;

export const resentInvite: Parse<{ expiresAt: string }> = ({ expires_at: expiresAt }) => (date(expiresAt) ? { expiresAt } : null);
