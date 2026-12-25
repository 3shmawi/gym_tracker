import { isGymId } from '../gyms/gyms';
import { METRICS, type MetricKey, type Values } from '../members/body';

// Weekly check-ins, the coach's side (migration 0058, docs/designs/online_coaching.md §6.2). The rules live in the
// database; this file parses what comes back (a row or a field that doesn't parse is dropped, never guessed) and
// mirrors the text rule of private.checkin_text_ok so the reply box can say "no" before a request is made.
// Nothing here is logged. Photo paths and signed URLs never leave `CoachingRepository.photoUrls`.

export type CheckinState = 'submitted' | 'open' | 'not_yet' | 'missed';

const STATES: ReadonlySet<string> = new Set<CheckinState>(['submitted', 'open', 'not_yet', 'missed']);

/** One active client's check-in state this week (coach_week_checkins), plus whether the coach has opened it yet. */
export interface WeekCheckin {
  readonly membershipId: string;
  /** The Saturday of the week, 'YYYY-MM-DD'. */
  readonly weekStart: string;
  /** The day the check-in is due, 'YYYY-MM-DD' (its weekday is the client's check-in day). */
  readonly due: string;
  readonly state: CheckinState;
  readonly checkinId: string | null;
  /** A submitted check-in the coach has not opened (seen_by_coach_at is null). */
  readonly unseen: boolean;
}

/** The numbers the client shared with the check-in (a copy of one of their body entries). */
export interface BodySnapshot {
  readonly measuredAt: Date | null;
  readonly values: Values;
}

/** Day counts of the 7 days before the check-in day (coach_checkins.nutrition, migration 0070). */
export interface CheckinNutrition {
  readonly from: string;
  readonly to: string;
  readonly followed: number;
  readonly partly: number;
  readonly notFollowed: number;
  readonly notLogged: number;
}

export interface Checkin {
  readonly id: string;
  readonly personId: string;
  readonly membershipId: string;
  readonly weekStart: string;
  readonly submittedAt: Date;
  readonly mood: number;
  readonly energy: number | null;
  readonly sleep: number | null;
  readonly hunger: number | null;
  readonly adherence: number | null;
  readonly notes: string | null;
  readonly body: BodySnapshot | null;
  /** At most three, distinct, all uuids. */
  readonly photoIds: readonly string[];
  readonly reply: string | null;
  readonly repliedAt: Date | null;
  readonly seenAt: Date | null;
  /** Absent: not shared, taken back, not asked for, or not readable. */
  readonly nutrition?: CheckinNutrition;
}

/** The columns read from coach_checkins: named, never `*`. */
export const CHECKIN_COLUMNS = 'id, person_id, membership_id, week_start, submitted_at, mood, energy, sleep, hunger, adherence, notes, body, photo_ids, coach_reply, replied_at, seen_by_coach_at';

/** The reply and the notes: 1 to 1000 characters (private.checkin_text_ok). */
export const REPLY_MAX = 1000;
/** Signed photo URLs live this many seconds. */
export const PHOTO_URL_SECONDS = 60;

const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
// Bidi controls reorder text on screen; the server refuses them, and a row that has them anyway loses them here.
const BIDI = /[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u0009\u000b-\u001f\u007f-\u009f]/;

const asRecord = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {});
const uuid = (value: unknown): string | null => (typeof value === 'string' && isGymId(value) ? value : null);

/** 'YYYY-MM-DD' that is a real calendar date, else null. */
export function dateOnly(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const m = DATE.exec(value);
  if (!m) return null;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  return d.toISOString().slice(0, 10) === value ? value : null;
}

function when(value: unknown): Date | null {
  if (typeof value !== 'string' || value.length > 40) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

const scale = (value: unknown, min: number, max: number, step = 1): number | null =>
  typeof value === 'number' && Number.isInteger(value) && value >= min && value <= max && value % step === 0 ? value : null;

export function toWeekCheckin(raw: unknown): Omit<WeekCheckin, 'unseen'> | null {
  const row = asRecord(raw);
  const membershipId = uuid(row.membership_id);
  const weekStart = dateOnly(row.week_start);
  const due = dateOnly(row.due);
  const state = typeof row.state === 'string' && STATES.has(row.state) ? (row.state as CheckinState) : null;
  if (!membershipId || !weekStart || !due || !state) return null;
  const checkinId = row.checkin_id === null || row.checkin_id === undefined ? null : uuid(row.checkin_id);
  // A submitted row without its check-in, or another row with one, doesn't add up: drop it.
  if ((state === 'submitted') !== (checkinId !== null)) return null;
  return { membershipId, weekStart, due, state, checkinId };
}

/** Only known metric keys, as finite numbers inside the range of the body entry (private.body_entry_ok). */
export function toBodySnapshot(raw: unknown): BodySnapshot | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null;
  const body = raw as Record<string, unknown>;
  const values: Partial<Record<MetricKey, number>> = {};
  for (const metric of METRICS) {
    const n = body[metric.key];
    if (typeof n === 'number' && Number.isFinite(n) && n >= metric.min && n <= metric.max) values[metric.key] = n;
  }
  if (Object.keys(values).length === 0) return null;
  return { measuredAt: when(body.measured_at), values };
}

/** Free text of a check-in as shown: no bidi controls, at most 1000 characters; null when nothing is left. */
function text(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const clean = Array.from(value.replace(BIDI, '')).slice(0, REPLY_MAX).join('');
  return clean.trim() === '' ? null : clean;
}

export function toCheckinNutrition(raw: unknown): CheckinNutrition | null {
  const row = asRecord(raw);
  const from = dateOnly(row.from);
  const to = dateOnly(row.to);
  const counts = [row.followed, row.partly, row.not_followed, row.not_logged].map((n) => scale(n, 0, 7));
  const [followed, partly, notFollowed, notLogged] = counts;
  if (row.v !== 1 || !from || !to || from > to) return null;
  if (followed === null || followed === undefined || partly === null || partly === undefined || notFollowed === null || notFollowed === undefined || notLogged === null || notLogged === undefined) return null;
  if (followed + partly + notFollowed + notLogged > 7) return null;
  return { from, to, followed, partly, notFollowed, notLogged };
}

export function toCheckin(raw: unknown): Checkin | null {
  const row = asRecord(raw);
  const id = uuid(row.id);
  const personId = uuid(row.person_id);
  const membershipId = uuid(row.membership_id);
  const weekStart = dateOnly(row.week_start);
  const submittedAt = when(row.submitted_at);
  const mood = scale(row.mood, 1, 5);
  if (!id || !personId || !membershipId || !weekStart || !submittedAt || mood === null) return null;
  const photoIds: string[] = [];
  if (Array.isArray(row.photo_ids)) {
    for (const p of row.photo_ids as unknown[]) {
      const photo = uuid(p);
      if (photo && !photoIds.includes(photo) && photoIds.length < 3) photoIds.push(photo);
    }
  }
  const nutrition = toCheckinNutrition(row.nutrition);
  return {
    ...(nutrition ? { nutrition } : {}),
    id,
    personId,
    membershipId,
    weekStart,
    submittedAt,
    mood,
    energy: scale(row.energy, 1, 5),
    sleep: scale(row.sleep, 1, 5),
    hunger: scale(row.hunger, 1, 5),
    adherence: scale(row.adherence, 0, 100, 10),
    notes: text(row.notes),
    body: toBodySnapshot(row.body),
    photoIds,
    reply: text(row.coach_reply),
    repliedAt: when(row.replied_at),
    seenAt: when(row.seen_by_coach_at),
  };
}

export type ReplyProblem = 'empty' | 'too_long' | 'bad_chars';

/** The reply rule of the server, ahead of the call: trimmed 1..1000 characters, no control characters but a new line, no bidi controls. */
export function replyProblem(raw: string): ReplyProblem | null {
  const value = raw.trim();
  if (value === '') return 'empty';
  if (Array.from(value).length > REPLY_MAX) return 'too_long';
  if (CONTROL.test(value) || new RegExp(BIDI.source).test(value)) return 'bad_chars';
  return null;
}

/** The weekday (0 = Sunday ... 6 = Saturday, as `extract(dow)`) of a 'YYYY-MM-DD' date, or null. */
export function weekdayOf(date: string): number | null {
  const ok = dateOnly(date);
  return ok ? new Date(`${ok}T00:00:00Z`).getUTCDay() : null;
}

/** The week starts on Saturday: the order the day selects list them. */
export const WEEKDAY_ORDER: readonly number[] = [6, 0, 1, 2, 3, 4, 5];
