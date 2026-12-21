import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { asRecord, rows, uuid, when } from './coaching';

// Messages between a coach and a client, the coach's side (migration 0060, docs/designs/online_coaching.md §6.3).
// The rules live in the database; this file asks and parses. A row or field that doesn't parse is dropped, never guessed.
// Message text is plain text: it is parsed as a string and rendered as text only, never as markup or links.
// Nothing here is logged, and message text is never put in an error.

/** A message is 1 to 2000 characters (private.message_text_ok). */
export const MESSAGE_MAX = 2000;
/** One page of the thread. */
export const PAGE_SIZE = 50;

// Bidi controls reorder text on screen; the server refuses them, and a row that has them anyway loses them here.
const BIDI = /[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u0009\u000b-\u001f\u007f-\u009f]/;

export interface Message {
  readonly id: string;
  readonly sender: 'coach' | 'client';
  /** The text, or null for a deleted message. */
  readonly body: string | null;
  readonly deleted: boolean;
  readonly createdAt: Date;
  /** `created_at` exactly as the server sent it: the keyset for "earlier messages" (a Date has no microseconds). */
  readonly cursorAt: string;
  readonly mine: boolean;
  /** The idempotency key of a message of mine. */
  readonly clientId?: string | undefined;
}

export interface ThreadPage {
  readonly role: 'coach' | 'client';
  readonly canSend: boolean;
  readonly muted: boolean;
  readonly otherReadAt: Date | null;
  readonly more: boolean;
  /** Newest first, as the server sends them. */
  readonly messages: readonly Message[];
}

export interface ThreadSummary {
  readonly unread: number;
  readonly lastMessageAt: Date | null;
  readonly muted: boolean;
}

/** The refusals the server answers inside `{ ok: false, error }`; anything else is `unknown`. */
export type MessageError = 'not_found' | 'muted' | 'rate_limited' | 'invalid' | 'too_late' | 'forbidden' | 'unknown';
const ERRORS: ReadonlySet<string> = new Set<MessageError>(['not_found', 'muted', 'rate_limited', 'invalid', 'too_late', 'forbidden']);

export type MessageAnswer<T = undefined> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly error: MessageError };

export interface Sent {
  readonly id: string;
  readonly createdAt: Date;
  readonly duplicate: boolean;
}

export type MessageProblem = 'empty' | 'too_long' | 'bad_chars';

/** The text rule of the server, ahead of the call: trimmed 1..2000 characters, no control characters but a new line, no bidi controls. */
export function messageProblem(raw: string): MessageProblem | null {
  const value = raw.trim();
  if (value === '') return 'empty';
  if (Array.from(value).length > MESSAGE_MAX) return 'too_long';
  if (CONTROL.test(value) || new RegExp(BIDI.source).test(value)) return 'bad_chars';
  return null;
}

export function toMessage(raw: unknown): Message | null {
  const row = asRecord(raw);
  const id = uuid(row.id);
  const createdAt = when(row.created_at);
  const sender = row.sender === 'coach' || row.sender === 'client' ? row.sender : null;
  if (!id || !createdAt || !sender || typeof row.mine !== 'boolean') return null;
  const deleted = row.deleted === true;
  let body: string | null = null;
  if (!deleted) {
    if (typeof row.body !== 'string') return null;
    const clean = row.body.replace(BIDI, '');
    if (Array.from(clean).length > MESSAGE_MAX || clean.trim() === '') return null;
    body = clean;
  }
  const clientId = row.mine ? (uuid(row.client_id) ?? undefined) : undefined;
  return { id, sender, body, deleted, createdAt, cursorAt: String(row.created_at), mine: row.mine, clientId };
}

export function toThreadPage(raw: unknown): ThreadPage | null {
  const body = asRecord(raw);
  const role = body.role === 'coach' || body.role === 'client' ? body.role : null;
  if (!role || typeof body.can_send !== 'boolean' || typeof body.more !== 'boolean') return null;
  const seen = new Set<string>();
  const messages = rows(body.messages).flatMap((row) => {
    const message = toMessage(row);
    if (!message || seen.has(message.id)) return [];
    seen.add(message.id);
    return [message];
  });
  return { role, canSend: body.can_send, muted: body.muted === true, otherReadAt: when(body.other_read_at), more: body.more, messages };
}

function answerOf(raw: unknown): { readonly ok: true; readonly body: Record<string, unknown> } | { readonly ok: false; readonly error: MessageError } {
  const body = asRecord(raw);
  if (body.ok === true) return { ok: true, body };
  if (body.ok === false) return { ok: false, error: typeof body.error === 'string' && ERRORS.has(body.error) ? (body.error as MessageError) : 'unknown' };
  throw new CodedError('XX000', 'bad_coaching_response');
}

const plain = (raw: unknown): MessageAnswer => {
  const a = answerOf(raw);
  return a.ok ? { ok: true, value: undefined } : a;
};

export class MessagesRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The newest page, or the page before `before` (a keyset: the oldest message held). */
  async page(membershipId: string, before?: { readonly at: string; readonly id: string }): Promise<Result<ThreadPage>> {
    if (!uuid(membershipId)) return failed({ kind: 'not_found' });
    if (before && (!uuid(before.id) || when(before.at) === null)) return failed({ kind: 'invalid' });
    return guard(async () => {
      const raw: unknown = unwrap(await this.supabase.rpc('coach_messages_page', { p_membership: membershipId, p_before_at: before?.at ?? null, p_before_id: before?.id ?? null, p_limit: PAGE_SIZE }));
      if (asRecord(raw).ok === false) throw new CodedError('PGRST116', 'not_found');
      const page = toThreadPage(raw);
      if (!page) throw new CodedError('XX000', 'bad_coaching_response');
      return page;
    });
  }

  /**
   * Sends one message. `clientId` is made once per message by the caller and reused for every retry, so a retry never
   * sends it twice (a duplicate counts as sent). Empty or too long text never reaches the server.
   */
  async send(membershipId: string, clientId: string, body: string): Promise<Result<MessageAnswer<Sent>>> {
    if (!uuid(membershipId) || !uuid(clientId)) return failed({ kind: 'invalid' });
    if (messageProblem(body) !== null) return { ok: true, value: { ok: false, error: 'invalid' } };
    return guard(async () => {
      const a = answerOf(unwrap(await this.supabase.rpc('send_coach_message', { p_membership: membershipId, p_client_id: clientId, p_body: body.trim() })));
      if (!a.ok) return a;
      const id = uuid(a.body.id);
      const createdAt = when(a.body.created_at);
      if (!id || !createdAt) throw new CodedError('XX000', 'bad_coaching_response');
      this.notifySent(id);
      return { ok: true, value: { id, createdAt, duplicate: a.body.duplicate === true } } as const;
    });
  }

  /**
   * Asks the `notify_members` function to push the message to the client at once. Fire and forget: the message is
   * already saved and the scheduled sweep sends it anyway, so a failure here never reaches the coach. Never logs the text.
   */
  private notifySent(messageId: string): void {
    try {
      void Promise.resolve(this.supabase.functions.invoke('notify_members', { body: { coach_message_id: messageId } })).catch(() => undefined);
    } catch {
      // Nothing to do: see above.
    }
  }

  /** Marks the thread read. Fire and forget: a failure changes nothing the coach can act on. */
  markRead(membershipId: string): void {
    if (!uuid(membershipId)) return;
    try {
      void Promise.resolve(this.supabase.rpc('mark_thread_read', { p_membership: membershipId })).catch(() => undefined);
    } catch {
      // Nothing to do: see above.
    }
  }

  /** Deletes one of my messages (within 24 hours: `too_late` after). */
  async deleteMine(messageId: string): Promise<Result<MessageAnswer>> {
    if (!uuid(messageId)) return failed({ kind: 'invalid' });
    return guard(async () => plain(unwrap(await this.supabase.rpc('delete_my_message', { p_message: messageId }))));
  }

  /** Mutes or unmutes a client (the coach's choice). */
  async setMuted(membershipId: string, muted: boolean): Promise<Result<MessageAnswer>> {
    if (!uuid(membershipId)) return failed({ kind: 'invalid' });
    return guard(async () => plain(unwrap(await this.supabase.rpc('set_thread_muted', { p_membership: membershipId, p_muted: muted }))));
  }

  /** Unread count, last message and mute per active client. A row that doesn't parse is dropped. */
  async summary(gymId: string): Promise<Result<ReadonlyMap<string, ThreadSummary>>> {
    if (!uuid(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const data: unknown = unwrap(await this.supabase.rpc('coach_threads_summary', { p_gym: gymId }));
      const map = new Map<string, ThreadSummary>();
      for (const row of rows(data)) {
        const r = asRecord(row);
        const id = uuid(r.membership_id);
        if (!id || typeof r.unread !== 'number' || !Number.isInteger(r.unread) || r.unread < 0) continue;
        map.set(id, { unread: r.unread, lastMessageAt: when(r.last_message_at), muted: r.muted === true });
      }
      return map;
    });
  }
}
