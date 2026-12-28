// The database functions of migrations 0073 and 0074, in memory, with the same answers.
// The real owner_api handler runs against it and verifies the real browser's
// passkeys. Only what the console's flows need; the SQL has its own pgTAP tests.
import { createHash, randomBytes, randomUUID } from 'node:crypto';

export interface Key {
  id: string;
  credential: string; // `\x…`
  publicKey: string; // hex
  signCount: number;
  transports: string[];
  backedUp: boolean;
  label: string;
  createdAt: number;
  activated: boolean;
  lastUsedAt: number | null;
  revoked: boolean;
}

interface Session {
  id: string;
  token: string;
  kind: 'full' | 'enrol';
  key: string | null;
  createdAt: number;
  lastSeenAt: number;
  closed: boolean;
}

interface Challenge {
  purpose: 'sign_in' | 'enrol' | 'confirm';
  session: string | null;
  action: string | null;
  params: string;
}

export interface Entry {
  id: number;
  at: string;
  action: string;
  result: string;
  gym?: string | null;
  reason?: string | null;
  passkey?: string | null;
  about?: string | null;
  prev?: string;
  hash?: string;
}

/** The hash an entry should carry: all of it, and the one before. */
const entryHash = (entry: Entry) =>
  createHash('sha256')
    .update(JSON.stringify(entry, Object.keys(entry).filter((k) => k !== 'hash').sort()))
    .digest('hex');
const NO_HASH = '0'.repeat(64);

const MIN = 60_000;
const sha = (text: string) => `\\x${createHash('sha256').update(text).digest('hex')}`;
const iso = (at: number) => new Date(at).toISOString().replace('Z', '+00:00');
const hex = (bytea: string) => bytea.slice(2);

export class FakeDb {
  keys: Key[] = [];
  sessions: Session[] = [];
  challenges = new Map<string, Challenge>();
  codes = new Set<string>();
  log: Entry[] = [];
  blockedAt: number | null = null;
  blockedUntil: number | null = null;
  // Switches for the states a test needs.
  throttled = false;
  broken = false;
  alertsFailing = 0;

  /** `private.owner_new_code`: the text the owner types. */
  newCode(): string {
    const code = randomBytes(16).toString('hex');
    this.codes = new Set([sha(code)]);
    this.write('code_created');
    return code.replace(/(.{4})(?=.)/g, '$1-');
  }

  active(): Key[] {
    return this.keys.filter((k) => k.activated && !k.revoked);
  }

  write(action: string, result = 'ok', details: Pick<Entry, 'gym' | 'reason' | 'passkey' | 'about'> = {}): void {
    const before = this.log.at(-1);
    const entry: Entry = {
      id: (before?.id ?? 0) + 1,
      at: iso(Date.now()),
      action,
      result,
      gym: null,
      reason: null,
      passkey: null,
      about: null,
      ...details,
      prev: before?.hash ?? NO_HASH,
    };
    this.log.push({ ...entry, hash: entryHash(entry) });
  }

  /** `private.owner_audit_verify`. */
  private verify() {
    const broken = this.log.find((e, i) => e.hash !== entryHash(e) || e.prev !== (i === 0 ? NO_HASH : this.log[i - 1]!.hash) || e.id !== (i === 0 ? 1 : this.log[i - 1]!.id + 1));
    return { broken_at: broken?.id ?? null, last_id: this.log.at(-1)?.id ?? null, last_hash: this.log.at(-1)?.hash ?? null };
  }

  /** Every session is gone, as after "sign out everywhere" elsewhere. */
  closeAll(): void {
    for (const s of this.sessions) s.closed = true;
  }

  private blocked(): boolean {
    return this.blockedAt !== null && (this.blockedUntil === null || this.blockedUntil > Date.now());
  }

  private check(token: unknown, kind: Session['kind'], change: boolean): { status: string; s?: Session } {
    const now = Date.now();
    const s = this.sessions.find(
      (x) =>
        x.token === token &&
        x.kind === kind &&
        !x.closed &&
        (kind === 'full' ? x.lastSeenAt > now - 15 * MIN && x.createdAt > now - 8 * 60 * MIN : x.createdAt > now - 30 * MIN),
    );
    if (!s || (kind === 'full' && !this.active().some((k) => k.id === s.key))) return { status: 'no_session' };
    s.lastSeenAt = now;
    if (kind === 'enrol') return { status: 'ok', s };
    if (this.active().length < 2) return { status: 'second_passkey', s };
    if (change && this.blocked()) return { status: 'blocked', s };
    return { status: 'ok', s };
  }

  private use(hash: unknown, purpose: Challenge['purpose'], session: string | null, action: string | null = null, params: unknown = null): boolean {
    const c = this.challenges.get(hash as string);
    if (!c || c.purpose !== purpose || c.session !== session || c.action !== action || c.params !== JSON.stringify(params)) return false;
    this.challenges.delete(hash as string);
    return true;
  }

  private challenge(hash: unknown, purpose: Challenge['purpose'], session: string | null, action: string | null = null, params: unknown = null): void {
    this.challenges.set(hash as string, { purpose, session, action, params: JSON.stringify(params) });
  }

  private usePasskey(credential: unknown, count: number): Key | null {
    const key = this.active().find((k) => k.credential === credential);
    if (!key) return null;
    if ((count > 0 || key.signCount > 0) && count <= key.signCount) {
      this.write('passkey_counter', 'refused');
      return null;
    }
    key.signCount = count;
    key.lastUsedAt = Date.now();
    return key;
  }

  private confirmed(a: Record<string, unknown>, action: string, params: unknown): { status: string; s?: Session } {
    const c = this.check(a.p_token_hash, 'full', true);
    if (c.status === 'ok') {
      if (!this.use(a.p_confirm_hash, 'confirm', c.s!.id, action, params) || !this.usePasskey(a.p_credential_id, a.p_sign_count as number)) c.status = 'not_confirmed';
    }
    if (c.status !== 'ok' && c.status !== 'no_session') this.write(action, 'refused');
    return c;
  }

  private open(token: unknown, kind: Session['kind'], key: string | null): void {
    this.sessions.push({ id: randomUUID(), token: token as string, kind, key, createdAt: Date.now(), lastSeenAt: Date.now(), closed: false });
  }

  rpc = (name: string, a: Record<string, unknown>): Promise<unknown> => {
    if (this.broken) return Promise.reject(new Error('rpc failed'));
    return Promise.resolve(this.run(name.replace('owner_console_', ''), a));
  };

  private run(name: string, a: Record<string, unknown>): unknown {
    switch (name) {
      case 'sign_in_challenge':
        if (this.throttled) return { status: 'throttled' };
        this.challenge(a.p_challenge_hash, 'sign_in', null);
        return { status: 'ok' };
      case 'passkey': {
        const key = this.active().find((k) => k.credential === a.p_credential_id);
        return key ? { public_key: key.publicKey } : null;
      }
      case 'failure':
        return null;
      case 'session': {
        const s = this.sessions.find((x) => x.token === a.p_token_hash);
        return { status: this.check(a.p_token_hash, s?.kind ?? 'full', false).status === 'no_session' ? 'no_session' : 'ok' };
      }
      case 'sign_in': {
        if (!this.use(a.p_challenge_hash, 'sign_in', null)) return { status: 'refused' };
        const key = this.usePasskey(a.p_credential_id, a.p_sign_count as number);
        if (!key) return { status: 'refused' };
        key.backedUp = a.p_backed_up === true;
        this.open(a.p_token_hash, 'full', key.id);
        this.write('sign_in');
        return { status: 'ok' };
      }
      case 'redeem': {
        if (this.throttled) return { status: 'throttled' };
        if (!this.codes.delete(a.p_code_hash as string)) return { status: 'refused' };
        const recovery = this.keys.some((k) => k.activated);
        for (const k of this.keys) if (!k.activated) k.revoked = true;
        this.closeAll();
        if (recovery) {
          this.blockedAt = Date.now();
          this.blockedUntil = null;
        }
        this.open(a.p_token_hash, 'enrol', null);
        this.write(recovery ? 'recovery_started' : 'setup_started');
        return { status: 'ok', recovery };
      }
      case 'enrol_challenge': {
        const c = this.check(a.p_token_hash, 'enrol', true);
        if (c.status !== 'ok') return { status: c.status };
        this.challenge(a.p_challenge_hash, 'enrol', c.s!.id);
        return { status: 'ok', exclude: this.keys.filter((k) => !k.activated && !k.revoked).map((k) => hex(k.credential)) };
      }
      case 'add_passkey': {
        const c = this.confirmed(a, 'add_passkey', {});
        if (c.status !== 'ok') return { status: c.status };
        this.challenge(a.p_challenge_hash, 'enrol', c.s!.id);
        return { status: 'ok', exclude: this.keys.filter((k) => !k.revoked).map((k) => hex(k.credential)) };
      }
      case 'register': {
        const kind = this.sessions.find((x) => x.token === a.p_token_hash)?.kind ?? 'full';
        const c = this.check(a.p_token_hash, kind, true);
        if (c.status === 'no_session') return { status: 'no_session' };
        if (c.status === 'ok' && !this.use(a.p_challenge_hash, 'enrol', c.s!.id)) c.status = 'not_confirmed';
        if (c.status === 'ok' && this.keys.some((k) => k.credential === a.p_credential_id)) c.status = 'same_passkey';
        if (c.status === 'ok' && kind === 'full' && this.active().length >= 10) c.status = 'too_many';
        if (c.status !== 'ok') {
          this.write('passkey_added', 'refused');
          return { status: c.status };
        }
        this.keys.push({
          id: randomUUID(),
          credential: a.p_credential_id as string,
          publicKey: hex(a.p_public_key as string),
          signCount: a.p_sign_count as number,
          transports: a.p_transports as string[],
          backedUp: a.p_backed_up === true,
          label: (a.p_label as string).trim(),
          createdAt: Date.now(),
          activated: kind === 'full',
          lastUsedAt: null,
          revoked: false,
        });
        this.write('passkey_added', 'ok', { about: (a.p_label as string).trim() });
        if (kind === 'full') return { status: 'ok', done: true };
        const fresh = this.keys.filter((k) => !k.activated && !k.revoked);
        if (fresh.length < 2) return { status: 'ok', done: false };
        const recovery = this.keys.some((k) => k.activated);
        for (const k of this.keys) if (k.activated) k.revoked = true;
        for (const k of fresh) k.activated = true;
        this.closeAll();
        if (recovery) {
          this.blockedAt ??= Date.now();
          this.blockedUntil = Date.now() + 24 * 60 * MIN;
        }
        this.write('passkeys_replaced');
        return { status: 'ok', done: true };
      }
      case 'confirm_challenge': {
        const c = this.check(a.p_token_hash, 'full', true);
        if (c.status !== 'ok') {
          if (c.status !== 'no_session') this.write(a.p_action as string, 'refused');
          return { status: c.status };
        }
        this.challenge(a.p_challenge_hash, 'confirm', c.s!.id, a.p_action as string, a.p_params);
        return { status: 'ok', allow: this.active().map((k) => ({ id: hex(k.credential), transports: k.transports })) };
      }
      case 'revoke_passkey': {
        const c = this.confirmed(a, 'revoke_passkey', { passkey_id: a.p_passkey_id });
        if (c.status !== 'ok') return { status: c.status };
        const key = this.active().find((k) => k.id === a.p_passkey_id);
        const why = !key ? 'not_found' : this.active().length <= 2 ? 'last_two' : null;
        if (why) {
          this.write('revoke_passkey', 'refused');
          return { status: why };
        }
        key!.revoked = true;
        for (const s of this.sessions) if (s.key === key!.id) s.closed = true;
        this.write('revoke_passkey', 'ok', { about: key!.label });
        return { status: 'ok' };
      }
      case 'sign_out_everywhere': {
        const c = this.confirmed(a, 'sign_out_everywhere', {});
        if (c.status !== 'ok') return { status: c.status };
        this.closeAll();
        this.write('sign_out_everywhere');
        return { status: 'ok' };
      }
      case 'sign_out': {
        const s = this.sessions.find((x) => x.token === a.p_token_hash && !x.closed);
        if (s) {
          s.closed = true;
          this.write('sign_out');
        }
        return { status: 'ok' };
      }
      case 'security': {
        const c = this.check(a.p_token_hash, 'full', false);
        if (c.status !== 'ok') return { status: c.status };
        const now = Date.now();
        return {
          status: 'ok',
          passkeys: this.active().map((k) => ({
            id: k.id,
            label: k.label,
            synced: k.backedUp,
            created_at: iso(k.createdAt),
            last_used_at: k.lastUsedAt === null ? null : iso(k.lastUsedAt),
            current: k.id === c.s!.key,
          })),
          sessions: this.sessions
            .filter((s) => s.kind === 'full' && !s.closed && s.lastSeenAt > now - 15 * MIN)
            .map((s) => ({ passkey: this.keys.find((k) => k.id === s.key)!.label, created_at: iso(s.createdAt), last_seen_at: iso(s.lastSeenAt), current: s.id === c.s!.id }))
            .reverse(),
          log: this.log.slice(-20).reverse().map((e) => ({ id: e.id, at: e.at, action: e.action, result: e.result })),
          blocked: this.blocked(),
          blocked_until: this.blockedUntil === null ? null : iso(this.blockedUntil),
          alerts_failing: this.alertsFailing,
        };
      }
      case 'audit': {
        const c = this.check(a.p_token_hash, 'full', false);
        if (c.status !== 'ok') return { status: c.status };
        const before = a.p_before as number | null;
        const found = this.log.filter((e) => (before === null || e.id < before) && (a.p_problems !== true || e.result !== 'ok')).reverse();
        return {
          status: 'ok',
          rows: found.slice(0, 50).map((e) => ({ id: e.id, at: e.at, action: e.action, result: e.result, gym: e.gym ?? null, reason: e.reason ?? null, passkey: e.passkey ?? null, about: e.about ?? null })),
          more: found.length > 50,
          chain: before === null ? this.verify() : null,
        };
      }
      case 'mail_claim':
        return [];
      default:
        throw new Error(`the fake has no ${name}`);
    }
  }
}
