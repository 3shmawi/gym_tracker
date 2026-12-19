import type { SupabaseClient } from '@supabase/supabase-js';
import { failed, guard, unwrap, type Result } from '../core/result';
import { isGymId } from '../gyms/gyms';
import type { MessageKey } from '../i18n';

// A member's body measurements, as the owner web sees them (docs/designs/body_progress.md §3.9,
// migration 0055). Every rule lives in the database; this file asks, parses what comes back
// (a row that does not parse is skipped, a number outside its range is dropped) and mirrors the
// rules of private.body_entry_ok in ONE place (METRICS, NOTE_MAX, checkDraft) so the form can
// say "no" before a request is made. Staff can only add, change or delete the entries of source
// `gym`; the member's own entries are read only. Photos: only signed URLs of 120 seconds, kept in
// memory by the caller. Nothing here is logged, and no value is put in an error.

export type MetricKey =
  | 'weight_kg'
  | 'body_fat_pct'
  | 'muscle_kg'
  | 'waist_cm'
  | 'chest_cm'
  | 'hips_cm'
  | 'arm_cm'
  | 'thigh_cm'
  | 'neck_cm'
  | 'body_water_kg'
  | 'visceral_fat'
  | 'bmr_kcal'
  | 'inbody_score';

export type MetricGroup = 'main' | 'more' | 'inbody';

export interface MetricDef {
  readonly key: MetricKey;
  readonly group: MetricGroup;
  readonly unit: 'kg' | 'cm' | '%' | 'kcal' | '';
  /** Inclusive range of private.body_entry_ok. */
  readonly min: number;
  readonly max: number;
  /** The column's scale (numeric(6,3) is 3, smallint is 0). */
  readonly decimals: number;
  readonly label: MessageKey;
}

/** The thirteen metrics, in the order they are listed. Ranges and scales: migration 0055 (`body_entries` columns and `body_entry_ok`). */
export const METRICS: readonly MetricDef[] = [
  { key: 'weight_kg', group: 'main', unit: 'kg', min: 20, max: 400, decimals: 3, label: 'body.m.weight_kg' },
  { key: 'body_fat_pct', group: 'more', unit: '%', min: 2, max: 75, decimals: 1, label: 'body.m.body_fat_pct' },
  { key: 'muscle_kg', group: 'more', unit: 'kg', min: 5, max: 200, decimals: 3, label: 'body.m.muscle_kg' },
  { key: 'waist_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.waist_cm' },
  { key: 'chest_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.chest_cm' },
  { key: 'hips_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.hips_cm' },
  { key: 'arm_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.arm_cm' },
  { key: 'thigh_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.thigh_cm' },
  { key: 'neck_cm', group: 'more', unit: 'cm', min: 10, max: 300, decimals: 1, label: 'body.m.neck_cm' },
  { key: 'body_water_kg', group: 'inbody', unit: 'kg', min: 5, max: 150, decimals: 2, label: 'body.m.body_water_kg' },
  { key: 'visceral_fat', group: 'inbody', unit: '', min: 1, max: 30, decimals: 0, label: 'body.m.visceral_fat' },
  { key: 'bmr_kcal', group: 'inbody', unit: 'kcal', min: 500, max: 5000, decimals: 0, label: 'body.m.bmr_kcal' },
  { key: 'inbody_score', group: 'inbody', unit: '', min: 0, max: 100, decimals: 0, label: 'body.m.inbody_score' },
];

const BY_KEY: ReadonlyMap<string, MetricDef> = new Map(METRICS.map((m) => [m.key, m]));
export const metricDef = (key: MetricKey): MetricDef => BY_KEY.get(key) ?? (METRICS[0] as MetricDef);

export type Values = Readonly<Partial<Record<MetricKey, number>>>;

export type EntryKind = 'manual' | 'inbody';
export type EntrySource = 'self' | 'gym';

export interface BodyEntry {
  readonly id: string;
  readonly measuredAt: Date;
  readonly kind: EntryKind;
  readonly source: EntrySource;
  readonly values: Values;
  readonly note: string | null;
}

export interface BodyData {
  /** The member shared body measurements with the gym. */
  readonly shared: boolean;
  /** ...and photos too. */
  readonly photos: boolean;
  /** Oldest first. */
  readonly entries: readonly BodyEntry[];
}

export type Pose = 'front' | 'side' | 'back' | 'other';

export interface BodyPhoto {
  readonly id: string;
  readonly personId: string;
  readonly entryId: string;
  readonly pose: Pose;
  readonly createdAt: Date;
}

/** What the form hands over: a gym entry to add or to replace. */
export interface BodyDraft {
  readonly id: string;
  readonly measuredAt: Date;
  readonly values: Values;
  readonly note: string | null;
}

export const NOTE_MAX = 200;
/** The server refuses a 5001st entry; a page shows at most this many. */
export const MAX_ENTRIES = 5000;
const MAX_PHOTO_ENTRIES = 1000;
const MAX_PHOTOS = 500;
export const SIGNED_URL_SECONDS = 120;
/** private.body_entry_ok: measured_at from 2015-01-01 to one day ahead. */
export const EARLIEST = new Date('2015-01-01T00:00:00Z');
const DAY_MS = 86_400_000;
const POSES: ReadonlySet<string> = new Set<Pose>(['front', 'side', 'back', 'other']);

// ---------------------------------------------------------------------------
// Numbers typed by a person
// ---------------------------------------------------------------------------

const ARABIC_INDIC = 0x0660;
const EXTENDED_INDIC = 0x06f0;

/** Arabic-Indic and Persian digits to 0-9; "," and "٫" to "."; no spaces. Nothing else is changed (letters stay letters and fail the format check). */
export function normalizeDigits(raw: string): string {
  let out = '';
  for (const ch of raw) {
    const code = ch.codePointAt(0) ?? 0;
    if (code >= ARABIC_INDIC && code <= ARABIC_INDIC + 9) out += String(code - ARABIC_INDIC);
    else if (code >= EXTENDED_INDIC && code <= EXTENDED_INDIC + 9) out += String(code - EXTENDED_INDIC);
    else if (ch === ',' || ch === '\u066b') out += '.';
    else if (/\s/u.test(ch)) continue;
    else out += ch;
  }
  return out;
}

export type NumberProblem = 'format' | 'range' | 'decimals' | 'whole';
export type ParsedNumber = { readonly ok: true; readonly value: number | null } | { readonly ok: false; readonly problem: NumberProblem };

/** One typed value: empty is "not given" (null); otherwise a plain decimal inside the metric's range and scale. No sign, no exponent. */
export function parseMetric(raw: string, def: MetricDef): ParsedNumber {
  const text = normalizeDigits(raw);
  if (text === '') return { ok: true, value: null };
  if (text.length > 12 || !/^\d+(\.\d+)?$/.test(text)) return { ok: false, problem: 'format' };
  const value = Number(text);
  if (!Number.isFinite(value)) return { ok: false, problem: 'format' };
  const fraction = text.split('.')[1]?.replace(/0+$/, '') ?? '';
  if (def.decimals === 0 && fraction !== '') return { ok: false, problem: 'whole' };
  if (fraction.length > def.decimals) return { ok: false, problem: 'decimals' };
  if (value < def.min || value > def.max) return { ok: false, problem: 'range' };
  return { ok: true, value };
}

/** A value from the server or a draft: a finite number inside range and scale. */
export function validValue(value: unknown, def: MetricDef): value is number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < def.min || value > def.max) return false;
  const scaled = value * 10 ** def.decimals;
  return Math.abs(scaled - Math.round(scaled)) < 1e-6;
}

/** A note is 1 to 200 characters without control characters (it is trimmed first; empty means no note). */
export function cleanNote(raw: string): { readonly ok: true; readonly note: string | null } | { readonly ok: false } {
  const note = raw.trim();
  if (note === '') return { ok: true, note: null };
  if (Array.from(note).length > NOTE_MAX) return { ok: false };
  for (const ch of note) {
    const code = ch.codePointAt(0) ?? 0;
    if (code < 32 || code === 127) return { ok: false };
  }
  return { ok: true, note };
}

/** A new entry id (lowercase uuid v4), also where `crypto.randomUUID` is missing. */
export function newEntryId(): string {
  const c = globalThis.crypto as Crypto | undefined;
  if (c && typeof c.randomUUID === 'function') return c.randomUUID();
  const b = new Uint8Array(16);
  if (c) c.getRandomValues(b);
  else for (let i = 0; i < 16; i++) b[i] = Math.floor(Math.random() * 256);
  b[6] = ((b[6] ?? 0) & 0x0f) | 0x40;
  b[8] = ((b[8] ?? 0) & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

export const hasInBodyValue = (values: Values): boolean => METRICS.some((m) => m.group === 'inbody' && values[m.key] !== undefined);
export const kindOf = (values: Values): EntryKind => (hasInBodyValue(values) ? 'inbody' : 'manual');

export type DraftProblem = 'id' | 'date' | 'empty' | 'value' | 'note';

/** The same checks as private.body_entry_ok(item, 'staff'); null when the draft is fine. */
export function checkDraft(draft: BodyDraft, now: Date = new Date()): DraftProblem | null {
  if (!isGymId(draft.id)) return 'id';
  const at = draft.measuredAt.getTime();
  if (Number.isNaN(at) || at < EARLIEST.getTime() || at > now.getTime() + DAY_MS) return 'date';
  const given = METRICS.filter((m) => draft.values[m.key] !== undefined);
  if (given.length === 0) return 'empty';
  if (given.some((m) => !validValue(draft.values[m.key], m))) return 'value';
  if (draft.note !== null && !cleanNote(draft.note).ok) return 'note';
  if (draft.note !== null && draft.note.trim() === '') return 'note';
  return null;
}

/** The p_entry of save_body_entry_for: only the keys the server allows for staff (no created_at, no updated_at). */
export function entryPayload(draft: BodyDraft): Record<string, unknown> {
  const out: Record<string, unknown> = { id: draft.id, measured_at: draft.measuredAt.toISOString(), kind: kindOf(draft.values) };
  for (const m of METRICS) {
    const v = draft.values[m.key];
    if (v !== undefined) out[m.key] = v;
  }
  if (draft.note !== null) out.note = draft.note;
  return out;
}

// ---------------------------------------------------------------------------
// Parsing what the server sent
// ---------------------------------------------------------------------------

const asRecord = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {});

function when(value: unknown): Date | null {
  if (typeof value !== 'string' || value.length > 40) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

/** One entry of get_body_entries_for; null for anything that does not parse. Numbers outside their range are dropped; an entry with none left is skipped. */
export function toEntry(raw: unknown): BodyEntry | null {
  const row = asRecord(raw);
  const id = typeof row.id === 'string' && isGymId(row.id) ? row.id : null;
  const measuredAt = when(row.measured_at);
  const source = row.source === 'gym' || row.source === 'self' ? row.source : null;
  if (!id || !measuredAt || !source) return null;
  const values: { -readonly [K in MetricKey]?: number } = {};
  for (const m of METRICS) {
    const v = row[m.key];
    if (validValue(v, m)) values[m.key] = v;
  }
  if (Object.keys(values).length === 0) return null;
  const note = typeof row.note === 'string' ? cleanNote(row.note) : null;
  return { id, measuredAt, kind: row.kind === 'inbody' ? 'inbody' : 'manual', source, values, note: note?.ok ? note.note : null };
}

export function toPhoto(raw: unknown): BodyPhoto | null {
  const row = asRecord(raw);
  const createdAt = when(row.created_at);
  if (typeof row.id !== 'string' || !isGymId(row.id) || typeof row.person_id !== 'string' || !isGymId(row.person_id)) return null;
  if (typeof row.entry_id !== 'string' || !isGymId(row.entry_id) || typeof row.pose !== 'string' || !POSES.has(row.pose) || !createdAt) return null;
  return { id: row.id, personId: row.person_id, entryId: row.entry_id, pose: row.pose as Pose, createdAt };
}

export function toBodyData(raw: unknown): BodyData {
  const data = asRecord(raw);
  const shared = data.shared === true;
  if (!shared) return { shared: false, photos: false, entries: [] };
  const seen = new Set<string>();
  const entries = (Array.isArray(data.entries) ? (data.entries as unknown[]) : [])
    .flatMap((r) => {
      const e = toEntry(r);
      if (!e || seen.has(e.id)) return [];
      seen.add(e.id);
      return [e];
    })
    .slice(0, MAX_ENTRIES)
    .sort((a, b) => a.measuredAt.getTime() - b.measuredAt.getTime() || (a.id < b.id ? -1 : 1));
  return { shared: true, photos: data.photos === true, entries };
}

// ---------------------------------------------------------------------------
// Series for the chart
// ---------------------------------------------------------------------------

export type Range = '1m' | '3m' | '1y' | 'all';
export const RANGES: readonly Range[] = ['1m', '3m', '1y', 'all'];
const RANGE_DAYS: Readonly<Record<Exclude<Range, 'all'>, number>> = { '1m': 30, '3m': 91, '1y': 365 };

export interface SeriesPoint {
  readonly id: string;
  readonly at: Date;
  readonly value: number;
}

/** The metrics that have at least one value, in list order (weight first). */
export const metricsWithData = (entries: readonly BodyEntry[]): MetricDef[] => METRICS.filter((m) => entries.some((e) => e.values[m.key] !== undefined));

/** One metric over a range ending at `now`, oldest first. */
export function series(entries: readonly BodyEntry[], key: MetricKey, range: Range, now: Date): SeriesPoint[] {
  const from = range === 'all' ? -Infinity : now.getTime() - RANGE_DAYS[range] * DAY_MS;
  return entries.flatMap((e) => {
    const value = e.values[key];
    return value !== undefined && e.measuredAt.getTime() >= from && e.measuredAt.getTime() <= now.getTime() + DAY_MS ? [{ id: e.id, at: e.measuredAt, value }] : [];
  });
}

/** Latest value of a metric and how far it moved from the first value of the same list; the change is null with one point. */
export function latestAndChange(points: readonly SeriesPoint[], def: MetricDef): { readonly latest: SeriesPoint; readonly change: number | null } | null {
  const first = points[0];
  const latest = points.at(-1);
  if (!first || !latest) return null;
  const scale = 10 ** def.decimals;
  return { latest, change: points.length < 2 ? null : Math.round((latest.value - first.value) * scale) / scale };
}

// ---------------------------------------------------------------------------
// The repository
// ---------------------------------------------------------------------------

export class BodyRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** get_body_entries_for: `{ shared: false }` when the member has not shared; `forbidden` when the person may not see body data. */
  async entriesFor(membershipId: string): Promise<Result<BodyData>> {
    if (!isGymId(membershipId)) return failed({ kind: 'not_found' });
    return guard(async () => toBodyData(unwrap(await this.supabase.rpc('get_body_entries_for', { p_membership_id: membershipId }))));
  }

  /** Adds a gym entry, or replaces one (same id). The draft is checked first; the server checks again. */
  async save(membershipId: string, draft: BodyDraft): Promise<Result<void>> {
    if (!isGymId(membershipId)) return failed({ kind: 'not_found' });
    if (checkDraft(draft) !== null) return failed({ kind: 'invalid', reason: 'invalid_body_entry' });
    return guard(async () => {
      unwrap(await this.supabase.rpc('save_body_entry_for', { p_membership_id: membershipId, p_entry: entryPayload(draft) }));
    });
  }

  /** Deletes a gym entry (a tombstone for the member's phones). A member's own entry is refused by the server. */
  async remove(membershipId: string, id: string): Promise<Result<void>> {
    if (!isGymId(membershipId) || !isGymId(id)) return failed({ kind: 'not_found' });
    return guard(async () => {
      unwrap(await this.supabase.rpc('save_body_entry_for', { p_membership_id: membershipId, p_entry: { id, deleted: true } }));
    });
  }

  /** The photo rows of these entries (RLS: only when the member shared photos). Never the files. */
  async photosFor(entryIds: readonly string[]): Promise<Result<BodyPhoto[]>> {
    const ids = [...new Set(entryIds)].filter(isGymId).slice(0, MAX_PHOTO_ENTRIES);
    if (ids.length === 0) return guard(() => Promise.resolve([]));
    return guard(async () => {
      const data: unknown = unwrap(
        await this.supabase
          .from('body_photos')
          .select('id, person_id, entry_id, pose, created_at')
          .in('entry_id', ids)
          .is('deleted_at', null)
          .order('created_at', { ascending: false })
          .limit(MAX_PHOTOS)
          .overrideTypes<unknown[], { merge: false }>(),
      );
      return (Array.isArray(data) ? (data as unknown[]) : []).flatMap((r) => {
        const p = toPhoto(r);
        return p ? [p] : [];
      });
    });
  }

  /**
   * A signed URL for one photo, valid 120 seconds. Staff can only sign (not list or download).
   * The caller keeps it in memory and uses it as an `<img src>`: never a link, never logged or stored.
   */
  async signedPhotoUrl(personId: string, photoId: string): Promise<Result<string>> {
    if (!isGymId(personId) || !isGymId(photoId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const response = await this.supabase.storage.from('body-photos').createSignedUrl(`${personId}/${photoId}.jpg`, SIGNED_URL_SECONDS);
      const data = unwrap(response);
      const url = (data as { signedUrl?: unknown } | null)?.signedUrl;
      if (typeof url !== 'string' || !url.startsWith('https://') || url.length > 2048) throw new Error('bad_signed_url');
      return url;
    });
  }
}
