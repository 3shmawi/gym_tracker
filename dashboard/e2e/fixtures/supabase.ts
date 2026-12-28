import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { test as base, expect, type Page, type Route } from '@playwright/test';

// A fake Supabase for the end-to-end tests. Every request to the placeholder
// project is answered here; any other off-site request fails the test, so a
// test can never reach a real project or a third party.

export const SUPABASE = 'https://abcdefghijklmnopqrst.supabase.co';
/** The picture CDN the e2e build points at (playwright.config.ts). */
export const CLOUDINARY = 'https://res.cloudinary.com';
export const CLOUD_PATH = '/azm-e2e/image/upload/';
export const USER_ID = '11111111-1111-4111-8111-111111111111';
export const PERSON_ID = '22222222-2222-4222-8222-222222222222';
export const GYM_A = { id: '33333333-3333-4333-8333-333333333333', name: 'Power Gym' };
export const GYM_B = { id: '44444444-4444-4444-8444-444444444444', name: 'جيم النخبة' };
export const EMAIL = 'captain@example.com';
export const GOOD_CODE = '481270';
/** The server's code alphabet (0006 generate_invite_code). */
export const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

const LOGO_PNG = readFileSync(new URL('../../public/logo-96.png', import.meta.url));
const uid = (n: number) => `aaaaaaaa-0000-4000-8000-${String(n).padStart(12, '0')}`;
const DAY = 86_400_000;

export interface FakeMember {
  id: string;
  gym_id: string;
  display_name: string;
  role: 'owner' | 'captain' | 'trainee';
  status: 'pending' | 'active' | 'ended';
  can_edit_targets: boolean;
  can_edit_plan: boolean;
  can_build_own_plan: boolean;
  joined_at: string | null;
  ended_at: string | null;
  created_at: string;
  /** Migration 0028: a captain's permissions and scope (undefined = a captain with all four, all trainees). */
  staff_permissions?: string[] | null;
  all_trainees?: boolean | null;
  /** The person signs in with an email, not an anonymous account (create_invite 'recover' is refused). */
  has_email?: boolean;
  /** Migration 0054, a trainee of a coaching space: what coach_clients reads (the phone is in no table grant). */
  contact_phone?: string | null;
  shares_solo?: boolean;
  last_workout_at?: string | null;
  has_plan?: boolean;
}

/** Migration 0054: a join request of a coaching space, as coach_join_requests_list returns it. */
export interface FakeCoachRequest {
  id: string;
  gym_id: string;
  display_name: string;
  created_at: string;
}

/** Migration 0060: one message of a coach thread, as the table holds it (the fixture answers the RPCs from these). */
export interface FakeThreadMessage {
  id: string;
  membership_id: string;
  sender: 'coach' | 'client';
  body: string | null;
  deleted: boolean;
  created_at: string;
  client_id: string | null;
}

/** Migration 0062: one payment the coach recorded (the fixture answers the fee RPCs from these). */
export interface FakePayment {
  id: string;
  membership_id: string;
  client_key: string;
  /** Piastres. */
  amount: number;
  method: 'cash' | 'instapay' | 'wallet' | 'bank' | 'other';
  paid_on: string;
  covers_months: number;
  note: string | null;
  created_at: string;
  voided: boolean;
}

/** Migration 0068: one shared day of a client. */
export interface FakeNutritionDay {
  membership_id: string;
  day: string;
  followed: 'followed' | 'partly' | 'not_followed' | null;
  water_ml: number | null;
  /** Migration 0070: the ticks, {meal id: option id}, and how many meals there were. */
  meals?: Record<string, string>;
  meals_total?: number;
}

/** Migration 0070: a meal template of a coaching space. */
export interface FakeMealTemplate {
  id: string;
  gym_id: string;
  name: string;
  body: Record<string, unknown>;
  version: number;
}

export interface FakeNutrition {
  templates?: FakeMealTemplate[];
  plans: Record<string, { version: number; body: Record<string, unknown> }>;
  /** membership id → the first day the coach may see. */
  shares: Record<string, string>;
  days: FakeNutritionDay[];
}

/** Migration 0058: one row of coach_checkins as the coach reads it. */
export interface FakeCheckin {
  /** Migration 0070: the week's day counts. */
  nutrition?: unknown;
  id: string;
  gym_id: string;
  membership_id: string;
  person_id: string;
  week_start: string;
  submitted_at: string;
  mood: number;
  energy: number | null;
  sleep: number | null;
  hunger: number | null;
  adherence: number | null;
  notes: string | null;
  body: Record<string, unknown> | null;
  photo_ids: string[];
  coach_reply: string | null;
  replied_at: string | null;
  seen_by_coach_at: string | null;
}

export interface FakeInvite {
  id: string;
  gym_id: string;
  membership_id: string;
  kind: 'join' | 'recover';
  created_at: string;
  expires_at: string;
  used_at: string | null;
  revoked_at: string | null;
}

/** Migration 0030: an email invite of a pending captain (what captain_invites returns to the owner). */
export interface FakeCaptainInvite {
  membership_id: string;
  gym_id: string;
  email: string;
  sent_at: string;
  expires_at: string;
}

/** Migration 0030: an invite addressed to the signed-in person (what my_captain_invites returns). */
export interface FakeMyInvite {
  membership_id: string;
  gym: { id: string; name: string };
  inviter_name: string | null;
  expires_at: string;
  /** What the new captain gets on accepting (default: all four, all trainees). */
  permissions?: string[];
  allTrainees?: boolean;
  /** Migration 0054: `coach` = a coaching invite (the pending owner row of a coaching space). 0077: `owner` = a gym to run. */
  kind?: 'captain' | 'coach' | 'owner';
  /** Migration 0077: the terms an owner or coach invite is accepted with; absent like an older server. */
  terms?: string | null;
}

/** Migration 0031: a row of the owner's activity log (ids and counts only). */
export interface FakeActivityRow {
  id: number;
  gym_id: string;
  at: string;
  actor_membership_id: string | null;
  actor_role: 'owner' | 'captain' | null;
  kind: string;
  target_membership_id: string | null;
  details: Record<string, unknown>;
}

/** Migration 0035: a front desk PC of gym A, as gym_desk_status lists it (never the key). */
export interface FakeDesk {
  id: string;
  gym_id: string;
  device_name: string;
  status: 'active' | 'retired' | 'revoked';
  paired_at: string;
  retired_at: string | null;
  revoked_at: string | null;
  last_seen_at: string | null;
  chain_seq: number;
  held: number;
  rejected: number;
  blocked: number;
}

export const DESK_ID = '55555555-5555-4555-8555-555555555555';

/** The gym's working front desk PC: synced two minutes ago. */
export function seedDesk(over: Partial<FakeDesk> = {}, now = Date.now()): FakeDesk {
  return {
    id: DESK_ID,
    gym_id: GYM_A.id,
    device_name: 'Reception PC',
    status: 'active',
    paired_at: new Date(now - 12 * DAY).toISOString().replace('Z', '+00:00'),
    retired_at: null,
    revoked_at: null,
    last_seen_at: new Date(now - 2 * 60_000).toISOString().replace('Z', '+00:00'),
    chain_seq: 41,
    held: 0,
    rejected: 0,
    blocked: 0,
    ...over,
  };
}

/** Migration 0036: one alert as gym_alerts_list returns it. */
export interface FakeAlert {
  id: number;
  gym_id: string;
  kind: string;
  at: string;
  staff_name: string | null;
  amount: number | null;
  reason: string | null;
  refs: Record<string, string | number | boolean>;
  seen: boolean;
}

/** Migration 0048: one member request as member_requests_list returns it (owner only). */
export interface FakeMemberRequest {
  id: string;
  gym_id: string;
  kind: 'renew' | 'freeze';
  status: string;
  created_at: string;
  updated_at?: string;
  closed_at?: string | null;
  customer_id?: string | null;
  name: string | null;
  phone: string | null;
  package_name?: string | null;
  price?: number | null;
  method?: 'transfer' | 'wallet' | null;
  payer?: string | null;
  reference?: string | null;
  reference_seen_on?: string | null;
  reason?: string | null;
  decided_by?: string | null;
  decline_reason?: string | null;
  checking_note?: string | null;
  fail_code?: string | null;
  close_note?: string | null;
}

/** Migration 0048: the gym's pay options as gym_pay_options_get answers. */
export interface FakePayOptions {
  instapay: string | null;
  wallet: string | null;
  note: string | null;
  renew_enabled: boolean;
  freeze_enabled: boolean;
  updated_at: string | null;
}

/** Migration 0044: one announcement as gym_announcements_list returns it. */
export interface FakeAnnouncement {
  id: string;
  gym_id: string;
  title: string;
  body: string;
  audience: 'all' | 'running' | 'ended';
  recipients: number;
  created_at: string;
  push: { state: 'none' | 'sending' | 'sent' | 'failed'; sent: number | null; failed: number | null };
}

/** Migration 0035: a transaction from a retired PC, waiting for the owner (what desk_held_txs returns). */
export interface FakeHeldTx {
  tx_id: string;
  gym_id: string;
  device_name: string;
  received_at: string;
  ops: number;
  tables: Record<string, number>;
  payment_total: number;
}

/** A row of the fake tables as the server returns it: without the gym column the RPCs filter on. */
const withoutGym = <T extends { gym_id: string }>(row: T): Omit<T, 'gym_id'> => {
  const copy: Partial<T> = { ...row };
  delete copy.gym_id;
  return copy as Omit<T, 'gym_id'>;
};

const ago = (minutes: number, now = Date.now()) => new Date(now - minutes * 60_000).toISOString().replace('Z', '+00:00');

/** report_today as the server answers it: the numbers of a busy day, with a working desk. */
export function seedReport(over: Record<string, unknown> = {}, now = Date.now()): Record<string, unknown> {
  return {
    as_of: ago(2, now),
    desk: { state: 'active', device_name: 'Reception PC', last_seen_at: ago(2, now) },
    date: '2026-12-13',
    money_in: { total: 745_000, subscriptions: 580_000, sales: 165_000, collections: 0, by_method: { cash: 500_000, card: 245_000, wallet: 0, transfer: 0 } },
    refunds: 0,
    money_out: 32_000,
    cash: { open: true, expected: 123_400, opened_at: ago(180, now), staff_name: 'Sara' },
    check_ins: { today: 86, yesterday: 74, by_hour: [0, 0, 0, 0, 0, 0, 4, 9, 12, 7, 3, 2, 1, 0, 0, 2, 5, 11, 20, 8, 2, 0, 0, 0] },
    new_subscriptions: { total: 7, renewals: 3, new: 4 },
    expiring_week: 14,
    debts: { total: 230_000, customers: 9 },
    attention: [
      { id: 3, kind: 'cash_difference', at: ago(5, now), staff_name: 'Sara', amount: -7_500, reason: null },
      { id: 2, kind: 'discount_over_limit', at: ago(9, now), staff_name: 'Ahmed', amount: null, reason: 'owner pin' },
    ],
    ...over,
  };
}

/** Days of a range, `YYYY-MM-DD`, both ends. */
const daysBetween = (from: string, to: string): string[] => {
  const out: string[] = [];
  for (let t = Date.parse(`${from}T00:00:00Z`); t <= Date.parse(`${to}T00:00:00Z`); t += 86_400_000) out.push(new Date(t).toISOString().slice(0, 10));
  return out;
};

/** report_range (migration 0038) as the server answers it for a range: a busy gym, a loss on the rent day. `owner` false leaves out the categories and notes, as for a captain. */
export function seedRange(from: string, to: string, owner = true, over: Record<string, unknown> = {}, now = Date.now(), prev?: { from: string; to: string }): Record<string, unknown> {
  const dates = daysBetween(from, to);
  const days = dates.map((date, i) => ({ date, in: i % 3 === 0 ? 300_000 : i % 3 === 1 ? 120_000 : 0, refunds: i === 1 ? 10_000 : 0, out: i === 0 ? 100_000 : 0, net: 0 }));
  for (const d of days) d.net = d.in - d.refunds - d.out;
  const sum = (key: 'in' | 'refunds' | 'out') => days.reduce((n, d) => n + d[key], 0);
  const moneyIn = sum('in');
  return {
    as_of: ago(2, now),
    from,
    to,
    time_zone: 'Africa/Cairo',
    money_in: { total: moneyIn, subscriptions: Math.floor(moneyIn * 0.8), sales: Math.floor(moneyIn * 0.15), collections: moneyIn - Math.floor(moneyIn * 0.8) - Math.floor(moneyIn * 0.15), by_method: { cash: Math.floor(moneyIn * 0.6), card: Math.floor(moneyIn * 0.3), wallet: 0, transfer: moneyIn - Math.floor(moneyIn * 0.6) - Math.floor(moneyIn * 0.3) } },
    refunds: { total: sum('refunds'), by_method: { cash: sum('refunds'), card: 0, wallet: 0, transfer: 0 } },
    money_out: { total: sum('out'), stock_purchases: Math.floor(sum('out') / 4), ...(owner ? { by_category: [{ category: 'rent', amount: sum('out') - Math.floor(sum('out') / 4) }, { category: 'stock_purchase', amount: Math.floor(sum('out') / 4) }] } : {}) },
    net: moneyIn - sum('refunds') - sum('out'),
    days,
    subscriptions: { count: 5, new: 4, renewals: 1, value: 145_000, by_package: [{ package: 'Monthly', count: 4, value: 120_000 }, { package: 'Ten sessions', count: 1, value: 25_000 }] },
    products: [{ name: 'Protein bar', qty: 1, revenue: 6_000 }, { name: 'Water', qty: 5, revenue: 5_000 }],
    cash_sessions: [
      { opened_at: ago(600, now), closed_at: ago(300, now), business_date: to, staff_name: 'Sara', expected: 10_000, counted: 12_000, difference: 2_000, flagged: true, ...(owner ? { note: 'forgot to close' } : {}) },
      { opened_at: ago(1400, now), closed_at: ago(900, now), business_date: from, staff_name: 'Mona', expected: 50_000, counted: 49_800, difference: -200, flagged: false, ...(owner ? { note: null } : {}) },
    ],
    cash_sessions_truncated: false,
    previous: { from: prev?.from ?? from, to: prev?.to ?? to, money_in: 400_000, refunds: 0, money_out: 100_000, net: 300_000, subscriptions: 3 },
    ...over,
  };
}

/** The rows of the four follow-up lists (migrations 0042 and 0046): Arabic and English names, one contacted, one without a mobile number, one deleted. */
export function seedFollowupRows(list: 'expiring' | 'expired' | 'debt' | 'inactive', now = Date.now()): Record<string, unknown>[] {
  const base = { archived: false, deleted: false, contacted: null, last_visit: '2026-12-10' };
  if (list === 'expiring') {
    return [
      { ...base, customer_id: 'c1', name: 'Mona Adel', phone: '01012345678', package: 'Monthly', end_date: '2026-12-15', days: 1, debt: 0, contacted: { at: ago(60, now), staff_name: 'Sara', channel: 'whatsapp' } },
      { ...base, customer_id: 'c2', name: 'سارة أحمد', phone: '+20 100 333 4444', package: 'Quarterly', end_date: '2026-12-18', days: 4, debt: 5_000 },
      { ...base, customer_id: 'c3', name: '=Landline Lee', phone: '0223456789', package: 'Monthly', end_date: '2026-12-19', days: 5, debt: 0, last_visit: null },
    ];
  }
  if (list === 'inactive') {
    return [
      { ...base, customer_id: 'c6', name: 'Nour Samir', phone: '01234567890', package: 'Quarterly', end_date: '2027-01-20', days: 21, debt: 0, last_visit: '2026-11-23' },
      { ...base, customer_id: 'c7', name: 'ياسمين علي', phone: '01099887766', package: 'Monthly', end_date: '2026-12-28', days: 12, debt: 0, last_visit: null, contacted: { at: ago(30, now), staff_name: 'Sara', channel: 'whatsapp' } },
    ];
  }
  if (list === 'expired') return [{ ...base, customer_id: 'c4', name: 'Omar Hassan', phone: '01112223333', package: 'Monthly', end_date: '2026-12-01', days: 13, debt: 0 }];
  return [
    { ...base, customer_id: 'c5', name: '', phone: null, package: 'Monthly', end_date: null, days: null, debt: 70_000, deleted: true },
    { ...base, customer_id: 'c2', name: 'سارة أحمد', phone: '+20 100 333 4444', package: 'Quarterly', end_date: null, days: null, debt: 5_000, archived: true },
  ];
}

/** followup_list (migration 0042) as the server answers it: the owner gets rows and templates, a captain only counts. */
export function seedFollowup(list: 'expiring' | 'expired' | 'debt' | 'inactive', owner = true, over: Record<string, unknown> = {}, now = Date.now()): Record<string, unknown> {
  const rows = seedFollowupRows(list, now);
  const head = {
    date: '2026-12-14',
    as_of: ago(2, now),
    list,
    counts: { expiring: 3, expired: 1, debt: 2, inactive: 2 },
    contacted: { expiring: 1, expired: 0, debt: 0, inactive: 1 },
  };
  return owner ? { ...head, rows, total: rows.length, truncated: false, templates: { expiring: 'Hello {name}, your {package} ends {end_date}.' }, ...over } : { ...head, ...over };
}

/** Three unseen alerts of gym A and one seen, newest first by id. */
export function seedAlerts(now = Date.now()): FakeAlert[] {
  const base = { gym_id: GYM_A.id, refs: {}, seen: false };
  return [
    { ...base, id: 4, kind: 'late_ops', at: ago(3, now), staff_name: null, amount: null, reason: null },
    { ...base, id: 3, kind: 'cash_difference', at: ago(5, now), staff_name: 'Sara', amount: -7_500, reason: null },
    { ...base, id: 2, kind: 'discount_over_limit', at: ago(9, now), staff_name: 'Ahmed', amount: null, reason: 'owner pin' },
    { ...base, id: 1, kind: 'desk_paired', at: ago(600, now), staff_name: null, amount: null, reason: null, seen: true },
  ];
}

/** Migration 0047: the owner's weekly summary as weekly_summary_latest returns it (week 2026-11-07 ... 2026-11-13). */
export function seedWeeklySummary(over: Record<string, unknown> = {}, now = Date.now()): Record<string, unknown> {
  return {
    v: 1, week_start: '2026-11-07', week_end: '2026-11-13', as_of: ago(90, now), money_in: 4_000_000, prev_money_in: 3_200_000, change_pct: 25,
    net: 3_300_000, new: 6, renewals: 9, inactive: 11, flagged: 2, ...over,
  };
}

/** Two batches from the old laptop (4 + 3 records, 500 + 250 EGP). */
export function seedHeld(now = Date.now()): FakeHeldTx[] {
  return [
    { tx_id: 'held-tx-1', gym_id: GYM_A.id, device_name: 'Office laptop', received_at: ago(40, now), ops: 4, tables: { subscriptions: 3, sales: 1 }, payment_total: 50_000 },
    { tx_id: 'held-tx-2', gym_id: GYM_A.id, device_name: 'Office laptop', received_at: ago(30, now), ops: 3, tables: { subscriptions: 1, expenses: 2 }, payment_total: 25_000 },
  ];
}

/** The codes pairing hands out, in order (8 characters of the server's alphabet). */
export const PAIRING_CODES = ['K7QMR2XD', 'M4NPQ8WX', 'T3VYZ9AB'];
/** The check-in codes the fake rotation hands out (16 characters of the server's alphabet). */
export const CHECKIN_CODES = ['ABCDEFGHJKMNPQRS', 'TUVWXYZ234567892'];

export interface FakePictureRow {
  gym_id: string;
  exercise_id: string;
  public_id: string;
  position: number;
}

/** A picture on a gym's shelf (the table gym_pictures): an upload of the gym. */
export interface FakeShelfRow {
  id: string;
  gym_id: string;
  created_at: string;
  width?: number;
  height?: number;
  bytes?: number;
}

/** What the fake gym_pictures function and list_gym_pictures answer. */
export interface PictureFunctionBehaviour {
  /** The upload: ok, or one of the function's refusal codes (with its status). */
  upload?: 'ok' | 'bad_request' | 'forbidden' | 'shelf_full' | 'too_many_uploads' | 'too_large' | 'unsupported_type' | 'upload_failed' | 'uploads_off' | 'unreachable';
  delete?: 'ok' | 'forbidden' | 'not_found';
  /** list_gym_pictures: ok, 42501, or a 500. */
  list?: 'ok' | 'forbidden' | 'fails';
  /** Milliseconds the upload waits, so the busy state can be seen. */
  delayMs?: number;
}

/** One upload as the fake function received it (never the bytes). */
export interface FakeUploadCall {
  gym_id: string;
  fileType: string;
  size: number;
}

export interface FakeVideoRow {
  gym_id: string;
  exercise_id: string;
  video_id: string;
  start_seconds: number | null;
  end_seconds: number | null;
}

export interface FakeStepRow {
  gym_id: string;
  exercise_id: string;
  position: number;
  text_ar: string;
  text_en: string;
}

/** 0032: the gym's own sections, exercises and the placement of library exercises. */
export interface FakeGymSection {
  id: string;
  gym_id: string;
  parent_id: string | null;
  name_ar: string;
  name_en: string;
  position: number;
}

export interface FakeGymExercise {
  id: string;
  gym_id: string;
  section_id: string;
  name_ar: string;
  name_en: string;
  sets: number;
  reps: number;
  rest_seconds: number;
  step: number;
  unit: string;
  position: number;
  archived_at: string | null;
}

export interface FakePlacement {
  gym_id: string;
  exercise_id: string;
  section_id: string | null;
  hidden: boolean;
}

export interface FakeGymSectionsData {
  sections?: FakeGymSection[];
  exercises?: FakeGymExercise[];
  placements?: FakePlacement[];
}

export interface FakeCatalogRow {
  public_id: string;
  exercise_key: string;
  frame: 'tension' | 'relaxation';
  title_en: string;
  keywords: string[];
  muscle_groups: string[];
  equipment: string[];
}

/** A small slice of the picture library (exercise_images, 0013). */
export const CATALOG: FakeCatalogRow[] = [
  ['ek-0055', 'Dumbbell Bench Press', ['dumbbell', 'bench', 'press', 'chest', 'صدر', 'دمبل'], ['chest'], ['dumbbell', 'flat bench']],
  ['ek-0056', 'Incline Dumbbell Press', ['incline', 'dumbbell', 'press', 'chest', 'صدر', 'دمبل'], ['chest'], ['dumbbell', 'bench: incline']],
  ['ek-0101', 'Barbell Squat', ['barbell', 'squat', 'legs', 'رجل', 'اسكوات'], ['legs'], ['barbell']],
  ['ek-0102', 'Leg Press', ['leg', 'press', 'machine', 'legs', 'رجل'], ['legs'], ['machine']],
].flatMap(([key, title, words, muscles, equipment]) =>
  (['tension', 'relaxation'] as const).map((frame) => ({
    public_id: `exercises/${key as string}-${frame}`,
    exercise_key: key as string,
    frame,
    title_en: title as string,
    keywords: words as string[],
    muscle_groups: muscles as string[],
    equipment: equipment as string[],
  })),
);

export interface FakePlan {
  body: unknown;
  version: number;
  updated_by: string | null;
  updated_at: string;
  /** D4 (migration 0019): which template the plan came from. */
  template_id?: string | null;
  template_version?: number | null;
}

export interface FakeTemplate {
  id: string;
  gym_id: string;
  name: { ar: string; en: string };
  body: unknown;
  version: number;
  updated_at: string;
}

/** A small plan in the app's JSON (two days, a superset, a plate exercise). */
/** Like the plan_templates trigger (migration 0066): one client's note never reaches a template. */
function stripCoachFields(body: unknown): unknown {
  const days = (body as { days?: { exercises?: Record<string, unknown>[] }[] } | null)?.days;
  if (!Array.isArray(days)) return body;
  return { days: days.map((d) => ({ ...d, exercises: (d.exercises ?? []).map((e) => Object.fromEntries(Object.entries(e).filter(([k]) => k !== 'coach_note' && k !== 'target_weight'))) })) };
}

export function samplePlan(): { days: unknown[] } {
  const ex = (id: string, en: string, ar: string, over: Record<string, unknown> = {}) => ({ id, name: { ar, en }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, ...over });
  return {
    days: [
      { id: 'day-1', name: { ar: 'صدر وضهر', en: 'Chest & Back' }, exercises: [ex('flat_db_press', 'Flat Dumbbell Press', 'دفع دمبل مستوي'), ex('pec_deck', 'Pec Deck', 'فراشة', { superset: true }), ex('abs', 'Abs', 'بطن', { reps: 15, step: 5 })] },
      { id: 'day-2', name: { ar: 'رجل', en: 'Legs' }, exercises: [ex('leg_press', 'Leg Press', 'دفع جهاز', { unit: 'plate', step: 5 })] },
    ],
  };
}

export interface FakeProgress {
  summary?: Record<string, unknown>;
  sessions?: Record<string, unknown>[];
  points?: Record<string, unknown>[];
}

/** Migration 0055: a body measurement as get_body_entries_for returns it (nulls are left out). */
export interface FakeBodyEntry {
  id: string;
  measured_at: string;
  kind?: 'manual' | 'inbody';
  source: 'self' | 'gym';
  created_at?: string;
  updated_at?: string;
  note?: string;
  [metric: string]: unknown;
}

/** Migration 0055: what a member shared with the gym (body_shares) and what the owner may read of it. */
export interface FakeBody {
  shared: boolean;
  photos?: boolean;
  entries?: FakeBodyEntry[];
  /** body_photos rows: id, entry_id, pose. The person id is the one of {@link FAKE_BODY_PERSON}. */
  photoRows?: { id: string; entry_id: string; pose: 'front' | 'side' | 'back' | 'other' }[];
}

export const FAKE_BODY_PERSON = 'eeeeeeee-0000-4000-8000-000000000001';

export interface FakeUpload {
  path: string;
  contentType: string;
  size: number;
  /** The first bytes, to check what was really sent. */
  head: number[];
}

/** `count` activity rows of gym A, newest first by id (a later id is a later time), cycling through a few kinds. */
export function seedActivity(count: number, now = Date.now()): FakeActivityRow[] {
  const kinds: [string, string | null, Record<string, unknown>][] = [
    ['plan_saved', M.ahmed, { days: 3 }],
    ['member_added', M.youssef, { role: 'trainee' }],
    ['template_created', null, { template_id: uid(900) }],
    ['gym_settings_changed', null, { fields: ['name'] }],
    ['member_ended', M.hana, {}],
  ];
  return Array.from({ length: count }, (_, i) => {
    const [kind, target, details] = kinds[i % kinds.length] as (typeof kinds)[number];
    return {
      id: 1000 + i,
      gym_id: GYM_A.id,
      at: new Date(now - (count - i) * 3_600_000 - 2 * DAY).toISOString().replace('Z', '+00:00'),
      actor_membership_id: i % 2 === 0 ? M.owner : M.captain,
      actor_role: i % 2 === 0 ? 'owner' : 'captain',
      kind,
      target_membership_id: target,
      details,
    };
  });
}

/** Member ids of the seed data (gym A), for tests. */
export const M = {
  owner: uid(1),
  captain: uid(2),
  ahmed: uid(3), //   active trainee, weights and reps
  mona: uid(4), //    active trainee, whole plan
  youssef: uid(5), // active trainee, nothing
  layla: uid(6), //   waiting, code sent
  karim: uid(7), //   waiting, code expired
  hana: uid(8), //    ended
} as const;

/** Gym A's people: an owner, a captain, three active trainees, two waiting, one ended. */
export function seedMembers(gymId: string = GYM_A.id, now = Date.now()): { members: FakeMember[]; invites: FakeInvite[] } {
  const iso = (ms: number) => new Date(ms).toISOString();
  const row = (id: string, name: string, role: FakeMember['role'], status: FakeMember['status'], flags: [boolean, boolean, boolean] = [false, false, false]): FakeMember => ({
    id,
    gym_id: gymId,
    display_name: name,
    role,
    status,
    can_edit_targets: flags[0],
    can_edit_plan: flags[1],
    can_build_own_plan: flags[2],
    joined_at: status === 'active' ? iso(now - 30 * DAY) : null,
    ended_at: status === 'ended' ? iso(now - 3 * DAY) : null,
    created_at: iso(now - 40 * DAY),
  });
  const invite = (n: number, membership: string, expiresInDays: number): FakeInvite => ({
    id: uid(100 + n),
    gym_id: gymId,
    membership_id: membership,
    kind: 'join',
    created_at: iso(now - DAY),
    expires_at: iso(now + expiresInDays * DAY),
    used_at: null,
    revoked_at: null,
  });
  return {
    members: [
      row(M.owner, 'Sara Owner', 'owner', 'active'),
      row(M.captain, 'Omar Captain', 'captain', 'active'),
      row(M.ahmed, 'Ahmed Hassan', 'trainee', 'active', [true, false, false]),
      row(M.mona, 'Mona Ali', 'trainee', 'active', [true, true, false]),
      row(M.youssef, 'Youssef Khaled', 'trainee', 'active'),
      row(M.layla, 'Layla Ibrahim', 'trainee', 'pending'),
      row(M.karim, 'Karim Nabil', 'trainee', 'pending'),
      row(M.hana, 'Hana Adel', 'trainee', 'ended'),
    ],
    invites: [invite(1, M.layla, 5), invite(2, M.karim, -2)],
  };
}

export interface MockOptions {
  /** Gyms the person manages, with role. Default: both gyms. */
  gyms?: { id: string; name: string; role: 'owner' | 'captain'; logo?: boolean; historyAfterEnd?: 'readable' | 'locked'; brandColor?: string | null; permissions?: string[]; allTrainees?: boolean; /** Migration 0054: a coaching space. */ kind?: 'coach' }[];
  /** Migration 0028: the captains' lists (captain_trainees rows of gym A). The signed-in captain is M.captain. */
  scope?: { captain: string; trainee: string }[];
  /** Answer as before migration 0028 (no staff columns, no add_trainee, set_staff_access, gym_custom_exercises, captain_trainees). */
  noStaff?: boolean;
  /** What set_staff_access answers. */
  setStaff?: 'ok' | 'forbidden' | 'server_error';
  /** Members and invites of the gyms (default: gym A's seed). */
  members?: FakeMember[];
  invites?: FakeInvite[];
  /** 1-based numbers of the memberships inserts that fail with a server error. */
  failInsertAt?: number[];
  /** Migration 0030: invites addressed to the signed-in person (they have no gym until they accept). */
  myInvites?: FakeMyInvite[];
  /** What answer_captain_invite answers. */
  answerInvite?: 'ok' | 'invite_expired' | 'invite_not_found' | 'server_error';
  /** What invite_captain answers (ok = the real rules of the fake). */
  inviteCaptain?: 'ok' | 'already_member' | 'invite_rate_limited' | 'server_error';
  /** Email invites of the gyms' pending captains (the owner's captain_invites). */
  captainInvites?: FakeCaptainInvite[];
  /** Answer as before migration 0030 (none of the six functions exist). */
  noCaptainInvites?: boolean;
  /** What create_invite answers. */
  createInvite?: 'ok' | 'forbidden' | 'person_in_other_gym';
  /** What PATCH /memberships answers: ok, the last-owner guard, or [] (RLS filtered the row out). */
  patch?: 'ok' | 'last_owner' | 'rls_empty';
  /** Milliseconds the write calls (insert, create_invite) wait before answering, so progress can be seen. */
  delayMs?: number;
  /** The gym logo in the storage bucket: a PNG (default) or 404. */
  logoFile?: 'png' | 'missing';
  /** People row exists (false = signed in but manages nothing). */
  hasPerson?: boolean;
  /** What /otp answers. */
  otp?: 'ok' | 'unknown_user' | 'rate_limited' | 'server_error';
  /** What /verify answers for a wrong code. */
  wrongCode?: 'otp_expired' | 'invalid';
  /** Make REST calls fail with 500 (until `recover()` is called). */
  restFails?: boolean;
  /** The gyms' exercise pictures and videos (D2). Default: none. */
  pictures?: FakePictureRow[];
  videos?: FakeVideoRow[];
  /** The gyms' own exercise steps (0029). Default: none. */
  steps?: FakeStepRow[];
  /** Extra rows of the picture library, e.g. hostile ones. */
  catalogExtra?: Record<string, unknown>[];
  /** What set_gym_exercise_pictures answers. */
  savePictures?: 'ok' | 'forbidden' | 'too_many_pictures_in_gym' | 'reload_needed';
  /** The gym's own uploaded pictures (the shelf). Default: none. */
  shelf?: FakeShelfRow[];
  /** What the picture function and its list answer. */
  pictureFunction?: PictureFunctionBehaviour;
  /** What writes to gym_exercise_videos answer. */
  saveVideo?: 'ok' | 'forbidden';
  /** What set_gym_exercise_steps answers. */
  saveSteps?: 'ok' | 'forbidden' | 'too_many_steps_in_gym';
  /** Make the media reads fail with 500. */
  mediaFails?: boolean;
  /** D3: members' plans by membership id. */
  plans?: Record<string, FakePlan>;
  /** What save_plan answers (ok = the real rules of the fake). */
  savePlan?: 'ok' | 'forbidden' | 'invalid' | 'server_error';
  /** Make the plan reads fail with 500. */
  plansFail?: boolean;
  /** D4: the gyms' plan templates. */
  templates?: FakeTemplate[];
  /** D5: rows of the four progress views, per membership id. */
  progress?: Record<string, FakeProgress>;
  /** D5: make the progress views fail with 500. */
  progressFails?: boolean;
  /** 0032: the gyms' own sections, exercises and placements. Default: none. */
  gymSections?: FakeGymSectionsData;
  /** Make the gym-sections reads fail with 500. */
  gymSectionsFail?: boolean;
  /** Answer as before migration 0019 (no plan_templates table, no template columns). */
  noTemplates?: boolean;
  /** Migration 0031: the owner's activity log. */
  activity?: FakeActivityRow[];
  /** Answer as before migration 0031 (no gym_activity table). */
  noActivity?: boolean;
  /** Migration 0035: the gym's front desk PCs (default: none). */
  desks?: FakeDesk[];
  /** Migration 0039: the gym's check-in QR (default: none made) and its far-alert switch. */
  checkinQr?: { exists?: boolean; rotatedAt?: string | null; farAlert?: boolean; rotate?: 'ok' | 'forbidden' };
  /** Migration 0039: active links between a membership and a desk customer (default: none). */
  deskLinks?: { membership_id: string; customer_id: string; linked_at: string }[];
  /** Migration 0036: make gym_alert_seen fail, or desk_held_decide fail after this many decisions. */
  reports?: { markSeenFails?: boolean; decideFailsAt?: number };
  /** Migration 0043 (Web Push): make push_subscribe / push_unsubscribe answer 500. */
  push?: { subscribeFails?: boolean; unsubscribeFails?: boolean; /** Migration 0047: this browser's `weekly` switch when the server already has its row (default: none). */ weekly?: boolean; setWeeklyFails?: boolean };
  /** Migration 0047: what weekly_summary_latest answers (default: null, no summary); `fails` answers 500, `missing` as before the migration. */
  weeklySummary?: Record<string, unknown> | null;
  weeklySummaryBehaviour?: { fails?: boolean; missing?: boolean };
  /** Migration 0036: what report_today answers (default: seedReport()). */
  report?: Record<string, unknown>;
  /** Migration 0038: what report_range answers for a range (default: seedRange(from, to)); `fails` answers 500, `missing` as before the migration. */
  range?: { reply?: (from: string, to: string, owner: boolean) => Record<string, unknown>; fails?: boolean; missing?: boolean };
  /** Migration 0042: what followup_list answers (default: seedFollowup(list, owner)); `fails` answers 500, `missing` as before the migration. */
  followup?: { reply?: (list: 'expiring' | 'expired' | 'debt' | 'inactive', owner: boolean) => Record<string, unknown>; fails?: boolean; missing?: boolean };
  /**
   * Migration 0048: the gym's member requests (default: none), its pay options, and failures: `fails` answers 500 to the
   * lists, `missing` as before the migration, `decide` is the refusal member_request_decide and member_request_close answer
   * (`already_decided`, `not_open`, `not_found`, `bad_text`), `payError` is the refusal gym_pay_options_set answers, `payFails` answers 500 to it.
   */
  memberRequests?: { items?: FakeMemberRequest[]; payOptions?: Partial<FakePayOptions>; fails?: boolean; missing?: boolean; decide?: string; payError?: string; payFails?: boolean };
  /**
   * Migration 0044: the gym's announcements (default: none), what announce_reach counts, and failures:
   * `fails` answers 500, `missing` as before the migration, `sendError` makes gym_announce answer that refusal
   * (`too_many` with `retryAt`), `sendFails` answers 500 to the send only.
   */
  announcements?: {
    items?: FakeAnnouncement[];
    reach?: { all?: number; running?: number; ended?: number; linked?: number; with_push?: number; time_zone?: string };
    fails?: boolean;
    missing?: boolean;
    sendFails?: boolean;
    /** W8b: notify_members answers 500 (the owner must not notice). */
    pushFails?: boolean;
    /** The owner's test send (`{ test }` body of notify_members): what it answers (default `ok`, 2 devices). */
    testSend?: 'ok' | 'no_devices' | 'throttled' | 'fails';
    sendError?: 'no_recipients' | 'too_many' | 'too_many_recipients';
    retryAt?: string;
  };
  /** Migration 0036: the gym's alerts (default: none). */
  alerts?: FakeAlert[];
  /** Migration 0035: transactions held from a retired PC (default: none). */
  held?: FakeHeldTx[];
  /** What desk_pairing_create and desk_revoke answer. */
  deskOwner?: { pairing?: 'ok' | 'forbidden' | 'server_error' | 'bad_code'; revoke?: 'ok' | 'forbidden' | 'server_error' };
  /** Migration 0034: the review sign-in of the demo gym. Absent = the caller may not see it (null). */
  review?: { email: string; rotated_at: string | null; enabled: boolean };
  /**
   * Migration 0054, online coaching: the open join requests, the link (default: none) and what the answers are.
   * `decide` is the refusal coach_join_request_decide answers (`client_limit`, `already_member`, `already_decided`);
   * `linkError` the refusal create_coach_link answers; `fails` makes the reads answer 500.
   */
  /** Migration 0055: the body measurements a member shared, by membership id. */
  body?: Record<string, FakeBody>;
  coaching?: {
    requests?: FakeCoachRequest[];
    link?: { created_at: string; paused?: boolean };
    decide?: string;
    linkError?: string;
    fails?: boolean;
    /** Migration 0058: the check-ins the coach reads, and what coach_week_checkins says for a client with none this week (default `open`). */
    checkins?: FakeCheckin[];
    states?: Record<string, 'open' | 'not_yet' | 'missed'>;
    /** What reply_checkin answers instead of saving (`not_found`, `invalid`). */
    replyError?: string;
    /** `fails` for the check-in reads only. */
    checkinsFail?: boolean;
    /** `photos: 'error'` makes the signed-URL call answer an error for every path. */
    photos?: 'ok' | 'error';
    /** Migration 0060: the messages of the threads (in memory: sends, deletes, mutes and reads change them), and the ones muted at the start. */
    messages?: FakeThreadMessage[];
    muted?: string[];
    /** When the coach last read each thread (membership id → time); absent = never. */
    coachReadAt?: Record<string, string>;
    /** `coach_messages_page` answers 500. */
    messagesFail?: boolean;
    /** Migration 0062: the monthly fees (membership id → piastres) and the payments at the start (in memory: records and voids change them). */
    fees?: Record<string, number>;
    payments?: FakePayment[];
    /** `coach_payments_page` answers 500. */
    feesFail?: boolean;
    /** Migration 0068: the targets, shares and days at the start (in memory: saves change the targets). */
    nutrition?: Partial<FakeNutrition>;
  };
}

export interface Mock {
  /** Every request body sent to /auth/v1/otp, parsed. */
  readonly otpRequests: Record<string, unknown>[];
  readonly verifyRequests: Record<string, unknown>[];
  readonly logoutRequests: string[];
  /** Every request to the fake project, in order. */
  readonly requests: { method: string; path: string; search: string; body: unknown }[];
  /** Bodies of POST /memberships (new pending members). */
  readonly inserts: Record<string, unknown>[];
  /** PATCH /memberships: the member id and the body. */
  readonly patches: { id: string; body: Record<string, unknown> }[];
  /** RPC calls: name and body (add_trainee is in `added`, and in `inserts` as the row it makes). */
  readonly rpcs: { name: string; body: Record<string, unknown> }[];
  /** Bodies of the add_trainee RPC. */
  readonly added: Record<string, unknown>[];
  /** The live captain_trainees table (gym A). */
  readonly scope: { captain: string; trainee: string }[];
  /** Storage object paths asked for. */
  readonly storage: string[];
  /** The live tables. */
  readonly members: FakeMember[];
  readonly invites: FakeInvite[];
  /** Codes handed out by create_invite, in order. */
  readonly codes: string[];
  /** D2: the live media tables, and every picture URL the page asked the CDN for. */
  readonly pictures: FakePictureRow[];
  readonly videos: FakeVideoRow[];
  /** The live shelf (gym_pictures) and the uploads the function received. */
  readonly shelf: FakeShelfRow[];
  readonly shelfUploads: FakeUploadCall[];
  /** D2: the live gym_exercise_steps table (0029). */
  readonly steps: FakeStepRow[];
  readonly cdn: string[];
  /** 0032: the live gym-sections tables. */
  readonly gx: { sections: FakeGymSection[]; exercises: FakeGymExercise[]; placements: FakePlacement[] };
  /** D3: the live plans table (membership id → row). */
  readonly plans: Record<string, FakePlan>;
  /** D4: the live plan_templates table. */
  readonly templates: FakeTemplate[];
  /** D5: the gyms as the server holds them now, uploads and removals in gym-logos. */
  readonly gymRows: Record<string, { name: string; logo_path: string | null; history_after_end: string; brand_color: string | null; kind?: 'coach' }>;
  readonly uploads: FakeUpload[];
  readonly removed: string[];
  /** Migration 0031: the activity rows (read only; the page never writes). */
  readonly activity: FakeActivityRow[];
  /** Migration 0035: the live front desk PCs. */
  readonly desks: FakeDesk[];
  /** Migration 0036: the alerts, and the held transactions the owner still has to decide. */
  readonly alerts: FakeAlert[];
  readonly held: FakeHeldTx[];
  /** Migration 0044: the live announcements (newest first as the list gives them). */
  readonly announcements: FakeAnnouncement[];
  /** Migration 0048: the member requests (newest first) and the gym's pay options. */
  readonly memberRequests: FakeMemberRequest[];
  payOptions: FakePayOptions;
  /** Migration 0035/0036: the decisions made, in order: tx id and accept. */
  readonly decisions: { txId: string; accept: boolean }[];
  /** Migration 0043: the push subscriptions the signed-in person saved (gym, language and the endpoint). */
  pushSubs: { gym_id: string; endpoint: string; lang: string; weekly?: boolean }[];
  /** Migration 0030: the live email invites (owner side) and the ones waiting for the signed-in person. */
  readonly captainInvites: FakeCaptainInvite[];
  readonly myInvites: FakeMyInvite[];
  /** Migration 0055: the live body data by membership id, and every p_entry the page sent to save_body_entry_for. */
  readonly body: Record<string, { shared: boolean; photos: boolean; entries: FakeBodyEntry[]; photoRows: NonNullable<FakeBody['photoRows']> }>;
  readonly bodySaves: Record<string, unknown>[];
  /** Migration 0054: the open join requests, the live link and the codes handed out (the codes are shown once, so the test needs them). */
  readonly coach: { requests: FakeCoachRequest[]; link: { created_at: string; paused: boolean } | null; codes: string[]; closed: boolean; checkins: FakeCheckin[]; clientDays: Record<string, number | null>; spaceDay: number | null; thread: { messages: FakeThreadMessage[]; muted: Record<string, boolean>; coachReadAt: Record<string, string | null>; clientReadAt: Record<string, string | null> }; fees: { monthly: Record<string, number>; payments: FakePayment[] }; nutrition: FakeNutrition };
  /** Changes failure options in the middle of a test. */
  set(change: Pick<MockOptions, 'answerInvite' | 'inviteCaptain' | 'setStaff' | 'failInsertAt' | 'createInvite' | 'patch' | 'logoFile' | 'savePictures' | 'pictureFunction' | 'saveVideo' | 'mediaFails' | 'savePlan' | 'plansFail' | 'progressFails' | 'gymSectionsFail'> & { markSeenFails?: boolean; decideFailsAt?: number | undefined; pushSubscribeFails?: boolean; pushUnsubscribeFails?: boolean; pushSetWeeklyFails?: boolean; pairing?: 'ok' | 'forbidden' | 'server_error' | 'bad_code'; revoke?: 'ok' | 'forbidden' | 'server_error' }): void;
  recover(): void;
}

function b64url(value: object): string {
  return Buffer.from(JSON.stringify(value)).toString('base64url');
}

export function fakeSession(email = EMAIL, anonymous = false) {
  const now = Math.floor(Date.now() / 1000);
  const claims = { sub: USER_ID, aud: 'authenticated', role: 'authenticated', email, is_anonymous: anonymous, exp: now + 3600, iat: now };
  return {
    access_token: `${b64url({ alg: 'HS256', typ: 'JWT' })}.${b64url(claims)}.signature`,
    token_type: 'bearer',
    expires_in: 3600,
    expires_at: now + 3600,
    refresh_token: 'refresh-token-e2e',
    user: {
      id: USER_ID,
      aud: 'authenticated',
      role: 'authenticated',
      email,
      is_anonymous: anonymous,
      app_metadata: { provider: 'email' },
      user_metadata: {},
      created_at: '2026-11-01T00:00:00Z',
    },
  };
}

const json = (route: Route, status: number, body: unknown, headers: Record<string, string> = {}) =>
  route.fulfill({ status, contentType: 'application/json', headers: { 'access-control-allow-origin': '*', ...headers }, body: JSON.stringify(body) });

export async function mockSupabase(page: Page, options: MockOptions = {}): Promise<Mock> {
  const gyms = options.gyms ?? [
    { ...GYM_A, role: 'owner' as const },
    { ...GYM_B, role: 'captain' as const },
  ];
  let restFails = options.restFails ?? false;
  const behaviour = {
    failInsertAt: options.failInsertAt ?? [],
    createInvite: options.createInvite ?? 'ok',
    patch: options.patch ?? 'ok',
    logoFile: options.logoFile ?? 'png',
    savePictures: options.savePictures ?? 'ok',
    pictureFunction: options.pictureFunction ?? {},
    saveVideo: options.saveVideo ?? 'ok',
    saveSteps: options.saveSteps ?? 'ok',
    mediaFails: options.mediaFails ?? false,
    savePlan: options.savePlan ?? 'ok',
    plansFail: options.plansFail ?? false,
    progressFails: options.progressFails ?? false,
    gymSectionsFail: options.gymSectionsFail ?? false,
    setStaff: options.setStaff ?? 'ok',
    answerInvite: options.answerInvite ?? 'ok',
    inviteCaptain: options.inviteCaptain ?? 'ok',
    pairing: options.deskOwner?.pairing ?? 'ok',
    revoke: options.deskOwner?.revoke ?? 'ok',
    markSeenFails: options.reports?.markSeenFails ?? false,
    decideFailsAt: options.reports?.decideFailsAt,
    pushSubscribeFails: options.push?.subscribeFails ?? false,
    pushUnsubscribeFails: options.push?.unsubscribeFails ?? false,
    pushSetWeeklyFails: options.push?.setWeeklyFails ?? false,
  };
  // Migration 0047: the `weekly` switch of a browser the server already knows (seeded by `push.weekly`).
  const seededWeekly = options.push?.weekly;
  let pairingCount = 0;
  let checkinCount = 0;
  const checkin = { exists: options.checkinQr?.exists ?? false, rotatedAt: options.checkinQr?.rotatedAt ?? null, farAlert: options.checkinQr?.farAlert ?? true };
  const deskLinks = [...(options.deskLinks ?? []).map((l) => ({ ...l, unlinked_at: null as string | null }))];
  const uploaded = new Map<string, Buffer>();
  const catalog: Record<string, unknown>[] = [...CATALOG.map((r) => ({ ...r })), ...(options.catalogExtra ?? [])];
  const seed = seedMembers();
  const mock: Mock = {
    otpRequests: [],
    verifyRequests: [],
    logoutRequests: [],
    requests: [],
    inserts: [],
    patches: [],
    rpcs: [],
    added: [],
    scope: options.scope ? options.scope.map((x) => ({ ...x })) : [],
    storage: [],
    members: options.members ?? seed.members,
    invites: options.invites ?? seed.invites,
    codes: [],
    pictures: options.pictures ?? [],
    videos: options.videos ?? [],
    shelf: options.shelf ?? [],
    shelfUploads: [],
    steps: options.steps ?? [],
    cdn: [],
    gx: { sections: options.gymSections?.sections ?? [], exercises: options.gymSections?.exercises ?? [], placements: options.gymSections?.placements ?? [] },
    plans: options.plans ?? {},
    templates: options.templates ?? [],
    gymRows: Object.fromEntries(gyms.map((g) => [g.id, { name: g.name, logo_path: g.logo ? `${g.id}/logo.png` : null, history_after_end: g.historyAfterEnd ?? 'readable', brand_color: g.brandColor ?? null, ...(g.kind === 'coach' ? { kind: 'coach' as const } : {}) }])),
    activity: options.activity ?? [],
    desks: options.desks ?? [],
    alerts: options.alerts ?? [],
    held: options.held ?? [],
    announcements: options.announcements?.items ?? [],
    memberRequests: options.memberRequests?.items ?? [],
    payOptions: { instapay: null, wallet: null, note: null, renew_enabled: false, freeze_enabled: false, updated_at: null, ...options.memberRequests?.payOptions },
    decisions: [],
    pushSubs: [],
    captainInvites: options.captainInvites ?? [],
    myInvites: options.myInvites ?? [],
    body: Object.fromEntries(Object.entries(options.body ?? {}).map(([id, b]) => [id, { shared: b.shared, photos: b.photos ?? false, entries: [...(b.entries ?? [])], photoRows: [...(b.photoRows ?? [])] }])),
    bodySaves: [],
    coach: { requests: options.coaching?.requests ?? [], link: options.coaching?.link ? { created_at: options.coaching.link.created_at, paused: options.coaching.link.paused ?? false } : null, codes: [], closed: false, checkins: (options.coaching?.checkins ?? []).map((c) => ({ ...c })), clientDays: {}, spaceDay: null, thread: { messages: (options.coaching?.messages ?? []).map((m) => ({ ...m })), muted: Object.fromEntries((options.coaching?.muted ?? []).map((id) => [id, true])), coachReadAt: { ...options.coaching?.coachReadAt }, clientReadAt: {} }, fees: { monthly: { ...options.coaching?.fees }, payments: (options.coaching?.payments ?? []).map((p) => ({ ...p })) }, nutrition: { plans: { ...options.coaching?.nutrition?.plans }, shares: { ...options.coaching?.nutrition?.shares }, days: [...(options.coaching?.nutrition?.days ?? [])], templates: (options.coaching?.nutrition?.templates ?? []).map((t) => ({ ...t })) } },
    uploads: [],
    removed: [],
    set: (change) => {
      Object.assign(behaviour, change);
    },
    recover: () => {
      restFails = false;
    },
  };
  let insertCount = 0;
  let idCounter = 1000;
  let codeSeed = 20_261_104;
  const newCode = (): string => {
    for (;;) {
      let code = '';
      for (let i = 0; i < 6; i++) {
        codeSeed = (codeSeed * 1_103_515_245 + 12_345) % 2_147_483_648;
        code += CODE_ALPHABET.charAt(Math.floor(codeSeed / 65_536) % CODE_ALPHABET.length);
      }
      if (!mock.codes.includes(code)) return code;
    }
  };
  // Migration 0028: what the signed-in person may do in a gym (owner: all; captain: their permissions and scope).
  const ALL4 = ['templates_exercises', 'members_view', 'members_plans', 'members_manage'];
  // Migration 0036: the fifth permission, money and reports.
  const ALL5 = [...ALL4, 'desk_reports'];
  // Migration 0055: the sixth, body measurements (off for every captain until the owner turns it on).
  const ALL6 = [...ALL5, 'members_body'];
  const mine = (gymId: string) => gyms.find((g) => g.id === gymId);
  const can = (gymId: string, perm: string): boolean => {
    const g = mine(gymId);
    return !!g && (g.role === 'owner' || (g.permissions ?? ALL4).includes(perm));
  };
  const canFor = (perm: string, target: FakeMember | undefined): boolean => {
    if (!target) return false;
    const g = mine(target.gym_id);
    if (!g) return false;
    if (g.role === 'owner') return true;
    if (target.role !== 'trainee' || !(g.permissions ?? ALL4).includes(perm)) return false;
    return g.allTrainees !== false || mock.scope.some((x) => x.captain === M.captain && x.trainee === target.id);
  };
  const staffColumns = (m: FakeMember): Record<string, unknown> =>
    options.noStaff ? {} : { staff_permissions: m.role === 'captain' ? (m.staff_permissions ?? ALL4) : null, all_trainees: m.role === 'captain' ? (m.all_trainees ?? true) : null };
  const wanted = (url: URL, name: string) => (url.searchParams.get(name) ?? '').replace(/^eq\./, '');
  const error = (route: Route, status: number, code: string, message: string) => json(route, status, { code, message, details: null, hint: null });

  // Realtime (docs/designs/realtime.md): the websocket to the fake project is answered by nobody, so the
  // channel never joins and the pages keep to their 30 s timer. It must never reach a real server.
  await page.routeWebSocket(`wss://${new URL(SUPABASE).host}/**`, () => undefined);

  // Nothing leaves the machine except the local preview server and the fake project.
  await page.route('**/*', async (route) => {
    const url = new URL(route.request().url());
    if (url.hostname === 'localhost' || url.hostname === '127.0.0.1') return route.continue();
    if (url.origin === CLOUDINARY && route.request().method() === 'GET') {
      mock.cdn.push(url.pathname + url.search);
      if (!url.pathname.startsWith(CLOUD_PATH)) return route.fulfill({ status: 404, body: '' });
      return route.fulfill({ status: 200, contentType: 'image/png', body: LOGO_PNG });
    }
    if (url.origin !== SUPABASE) return route.abort('blockedbyclient');
    const method = route.request().method();
    if (method === 'OPTIONS') {
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' } });
    }
    const path = url.pathname;
    const bodyText = route.request().postData();
    let body: unknown = bodyText;
    try {
      if (bodyText) body = JSON.parse(bodyText) as unknown;
    } catch {
      // Not JSON: keep the text.
    }
    mock.requests.push({ method, path, search: url.search, body });
    const record = (body ?? {}) as Record<string, unknown>;

    if (path === '/auth/v1/otp') {
      mock.otpRequests.push(route.request().postDataJSON() as Record<string, unknown>);
      switch (options.otp ?? 'ok') {
        case 'ok':
          return json(route, 200, {});
        case 'unknown_user':
          return json(route, 422, { code: 'otp_disabled', error_code: 'otp_disabled', msg: 'Signups not allowed for otp' });
        case 'rate_limited':
          return json(route, 429, { code: 'over_email_send_rate_limit', error_code: 'over_email_send_rate_limit', msg: 'email rate limit exceeded' });
        case 'server_error':
          return json(route, 500, { msg: 'boom' });
      }
    }
    if (path === '/auth/v1/verify') {
      const body = route.request().postDataJSON() as Record<string, unknown>;
      mock.verifyRequests.push(body);
      if (body.token === GOOD_CODE) return json(route, 200, fakeSession(typeof body.email === 'string' ? body.email : EMAIL));
      // The real server answers otp_expired for wrong codes too (verify.go).
      return options.wrongCode !== 'invalid'
        ? json(route, 403, { code: 'otp_expired', error_code: 'otp_expired', msg: 'Token has expired or is invalid' })
        : json(route, 403, { code: 'otp_invalid', error_code: 'otp_invalid', msg: 'Token has expired or is invalid' });
    }
    if (path === '/auth/v1/logout') {
      mock.logoutRequests.push(url.search);
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    if (path === '/auth/v1/user') return json(route, 200, fakeSession().user);
    if (path === '/auth/v1/token') return json(route, 200, fakeSession());

    if (path.startsWith('/rest/v1/') && restFails) return json(route, 500, { code: 'XX000', message: 'boom' });
    if (path === '/rest/v1/people') {
      return json(route, 200, options.hasPerson === false ? [] : [{ id: PERSON_ID }]);
    }
    if (path === '/rest/v1/memberships') {
      if (method === 'HEAD') {
        const gymId = wanted(url, 'gym_id');
        const count = gymId === GYM_A.id ? 42 : 17;
        return route.fulfill({ status: 200, headers: { 'access-control-allow-origin': '*', 'access-control-expose-headers': 'content-range', 'content-range': `*/${count}` } });
      }
      if (method === 'GET' && (url.searchParams.get('select') ?? '').includes('gym:gyms')) {
        return json(
          route,
          200,
          gyms.map((g) => ({
            role: g.role,
            ...(options.noStaff ? {} : { staff_permissions: g.role === 'captain' ? (g.permissions ?? ALL4) : null, all_trainees: g.role === 'captain' ? (g.allTrainees ?? true) : null }),
            gym: { id: g.id, ...mock.gymRows[g.id] },
          })),
        );
      }
      if (method === 'GET') {
        const gymId = wanted(url, 'gym_id');
        const select = url.searchParams.get('select') ?? '';
        if (options.noStaff && select.includes('staff_permissions')) return error(route, 400, '42703', 'column memberships.staff_permissions does not exist');
        const g = mine(gymId);
        const seen = mock.members.filter((m) => m.gym_id === gymId && (g?.role === 'owner' || m.role !== 'trainee' || canFor('members_view', m)));
        return json(
          route,
          200,
          seen.map((m) => {
            const rest = Object.fromEntries(Object.entries(m).filter(([key]) => !['staff_permissions', 'all_trainees', 'has_email', 'contact_phone', 'shares_solo', 'last_workout_at', 'has_plan'].includes(key)));
            return { ...rest, ...staffColumns(m) };
          }),
        );
      }
      if (method === 'POST') {
        if (options.delayMs) await new Promise((resolve) => setTimeout(resolve, options.delayMs));
        insertCount++;
        if (behaviour.failInsertAt.includes(insertCount)) return error(route, 500, 'XX000', 'boom');
        mock.inserts.push(record);
        const row: FakeMember = {
          id: uid(++idCounter),
          gym_id: String(record.gym_id),
          display_name: String(record.display_name),
          role: record.role as FakeMember['role'],
          status: 'pending',
          can_edit_targets: record.can_edit_targets === true,
          can_edit_plan: record.can_edit_plan === true,
          can_build_own_plan: record.can_build_own_plan === true,
          joined_at: null,
          ended_at: null,
          created_at: new Date().toISOString(),
        };
        mock.members.push(row);
        // .select('id').single() asks for one object (Accept: application/vnd.pgrst.object+json).
        return json(route, 201, { id: row.id });
      }
      if (method === 'PATCH') {
        const id = wanted(url, 'id');
        mock.patches.push({ id, body: record });
        if (behaviour.patch === 'last_owner') return error(route, 400, '23514', 'a gym needs at least one active owner');
        const row = mock.members.find((m) => m.id === id);
        if (behaviour.patch === 'rls_empty' || !row || !canFor('members_manage', row)) return json(route, 200, []);
        Object.assign(row, record);
        if (record.status === 'ended') row.ended_at = new Date().toISOString();
        return json(route, 200, [{ id }]);
      }
    }
    if (path === '/rest/v1/invites' && method === 'GET') {
      const gymId = wanted(url, 'gym_id');
      return json(route, 200, mock.invites.filter((i) => i.gym_id === gymId));
    }
    if (path === '/rest/v1/rpc/create_invite') {
      mock.rpcs.push({ name: 'create_invite', body: record });
      if (options.delayMs) await new Promise((resolve) => setTimeout(resolve, options.delayMs));
      if (behaviour.createInvite === 'forbidden') return error(route, 403, '42501', 'forbidden');
      if (behaviour.createInvite === 'person_in_other_gym') return error(route, 400, '22023', 'person_in_other_gym');
      const member = mock.members.find((m) => m.id === record.p_membership_id);
      if (!member) return error(route, 400, '22023', 'invalid_membership');
      if (!canFor('members_manage', member)) return error(route, 403, '42501', 'forbidden');
      if (record.p_kind === 'recover') {
        if (member.role !== 'trainee') return error(route, 400, '22023', 'invalid_membership');
        if (member.has_email) return error(route, 400, '22023', 'has_email');
      }
      const now = Date.now();
      for (const old of mock.invites) {
        if (old.membership_id === member.id && !old.used_at && !old.revoked_at) old.revoked_at = new Date(now).toISOString();
      }
      const code = newCode();
      mock.codes.push(code);
      const invite: FakeInvite = {
        id: uid(++idCounter),
        gym_id: member.gym_id,
        membership_id: member.id,
        kind: record.p_kind === 'recover' ? 'recover' : 'join',
        created_at: new Date(now).toISOString(),
        expires_at: new Date(now + 7 * DAY).toISOString(),
        used_at: null,
        revoked_at: null,
      };
      mock.invites.push(invite);
      return json(route, 200, { invite_id: invite.id, code, expires_at: invite.expires_at });
    }
    // ---- 0030: captain email invites ----
    if (path.startsWith('/rest/v1/rpc/') && ['invite_captain', 'captain_invites', 'resend_captain_invite', 'revoke_captain_invite', 'my_captain_invites', 'answer_captain_invite', 'answer_owner_invite'].includes(path.slice('/rest/v1/rpc/'.length))) {
      const name = path.slice('/rest/v1/rpc/'.length);
      // Reads are not recorded: `rpcs` is what the page wrote, and specs prove "nothing was written" with it.
      if (name !== 'my_captain_invites' && name !== 'captain_invites') mock.rpcs.push({ name, body: record });
      if (options.noCaptainInvites) return error(route, 404, 'PGRST202', `Could not find the function public.${name} in the schema cache`);
      const ownerOf = (gymId: unknown) => mine(String(gymId))?.role === 'owner';
      const week = () => new Date(Date.now() + 7 * DAY).toISOString();
      if (name === 'invite_captain') {
        if (!ownerOf(record.p_gym)) return error(route, 403, '42501', 'forbidden');
        const email = (typeof record.p_email === 'string' ? record.p_email : '');
        const displayName = (typeof record.p_name === 'string' ? record.p_name : '');
        if (displayName.length < 1 || displayName.length > 40) return error(route, 400, '22023', 'invalid_name');
        if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 254) return error(route, 400, '22023', 'invalid_email');
        if (behaviour.inviteCaptain === 'already_member') return error(route, 409, '23505', 'already_member');
        if (behaviour.inviteCaptain === 'invite_rate_limited') return error(route, 400, '23514', 'invite_rate_limited');
        if (behaviour.inviteCaptain === 'server_error') return error(route, 500, 'XX000', 'boom');
        if (mock.captainInvites.some((i) => i.gym_id === record.p_gym && i.email.toLowerCase() === email.toLowerCase())) return error(route, 409, '23505', 'already_invited');
        if (mock.captainInvites.filter((i) => i.gym_id === record.p_gym).length >= 20) return error(route, 400, '23514', 'too_many_pending_invites');
        const row: FakeMember = {
          id: uid(++idCounter),
          gym_id: String(record.p_gym),
          display_name: displayName,
          role: 'captain',
          status: 'pending',
          can_edit_targets: false,
          can_edit_plan: false,
          can_build_own_plan: false,
          joined_at: null,
          ended_at: null,
          created_at: new Date().toISOString(),
          staff_permissions: record.p_permissions as string[],
          all_trainees: record.p_all_trainees === true,
        };
        mock.members.push(row);
        mock.captainInvites.push({ membership_id: row.id, gym_id: row.gym_id, email, sent_at: new Date().toISOString(), expires_at: week() });
        if (!row.all_trainees) for (const t of record.p_trainees as string[]) mock.scope.push({ captain: row.id, trainee: t });
        return json(route, 200, row.id);
      }
      if (name === 'captain_invites') {
        if (!ownerOf(record.p_gym)) return error(route, 403, '42501', 'forbidden');
        return json(route, 200, mock.captainInvites.filter((i) => i.gym_id === record.p_gym).map((i) => ({ membership_id: i.membership_id, email: i.email, sent_at: i.sent_at, expires_at: i.expires_at })).reverse());
      }
      if (name === 'resend_captain_invite' || name === 'revoke_captain_invite') {
        const member = mock.members.find((m) => m.id === record.p_membership);
        if (!member || !ownerOf(member.gym_id)) return error(route, 403, '42501', 'forbidden');
        const invite = mock.captainInvites.find((i) => i.membership_id === member.id);
        if (name === 'resend_captain_invite') {
          if (!invite) return error(route, 400, '22023', 'invalid_membership');
          invite.sent_at = new Date().toISOString();
          invite.expires_at = week();
          return json(route, 200, invite.expires_at);
        }
        if (member.role !== 'captain') return error(route, 400, '22023', 'invalid_membership');
        member.status = 'ended';
        member.ended_at = new Date().toISOString();
        if (invite) mock.captainInvites.splice(mock.captainInvites.indexOf(invite), 1);
        return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
      }
      if (name === 'my_captain_invites') {
        return json(
          route,
          200,
          mock.myInvites.filter((i) => new Date(i.expires_at).getTime() > Date.now()).map((i) => ({ membership_id: i.membership_id, gym_id: i.gym.id, gym_name: i.gym.name, inviter_name: i.inviter_name, expires_at: i.expires_at, kind: i.kind ?? 'captain', ...(i.terms === undefined ? {} : { terms: i.terms }) })),
        );
      }
      if (name === 'answer_owner_invite') {
        const invite = mock.myInvites.find((i) => i.membership_id === record.p_membership);
        if (!invite) return error(route, 400, '22023', 'invite_not_found');
        if (!invite.terms || record.p_terms !== invite.terms) return error(route, 400, '22023', 'terms_changed');
        mock.myInvites.splice(mock.myInvites.indexOf(invite), 1);
        gyms.push({ ...invite.gym, role: 'owner', ...(invite.kind === 'coach' ? { kind: 'coach' as const } : {}) });
        mock.gymRows[invite.gym.id] = { name: invite.gym.name, logo_path: null, history_after_end: 'readable', brand_color: null };
        return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
      }
      // answer_captain_invite
      if (behaviour.answerInvite === 'invite_expired') return error(route, 400, '22023', 'invite_expired');
      if (behaviour.answerInvite === 'invite_not_found') return error(route, 400, '22023', 'invite_not_found');
      if (behaviour.answerInvite === 'server_error') return error(route, 500, 'XX000', 'boom');
      const found = mock.myInvites.find((i) => i.membership_id === record.p_membership);
      if (!found) return error(route, 400, '22023', 'invite_not_found');
      mock.myInvites.splice(mock.myInvites.indexOf(found), 1);
      if (record.p_accept === true) {
        gyms.push({ ...found.gym, role: 'captain', ...(found.permissions ? { permissions: found.permissions } : {}), allTrainees: found.allTrainees ?? true });
        mock.gymRows[found.gym.id] = { name: found.gym.name, logo_path: null, history_after_end: 'readable', brand_color: null };
      }
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    // ---- Migration 0054: online coaching (the coach's side) ----
    if (path.startsWith('/rest/v1/rpc/') && ['coach_join_requests_list', 'coach_join_request_decide', 'create_coach_link', 'pause_coach_link', 'coach_link_status', 'coach_clients', 'set_client_phone', 'close_coaching'].includes(path.slice('/rest/v1/rpc/'.length))) {
      const name = path.slice('/rest/v1/rpc/'.length);
      // Reads are not recorded: `rpcs` is what the page wrote.
      if (!['coach_join_requests_list', 'coach_link_status', 'coach_clients'].includes(name)) mock.rpcs.push({ name, body: record });
      const coaching = options.coaching ?? {};
      const coachOf = (gymId: unknown): boolean => {
        const g = mine(String(gymId));
        return g?.role === 'owner' && g.kind === 'coach';
      };
      const refused = { ok: false, error: 'forbidden' };
      const live = (m: FakeMember) => m.role === 'trainee' && (m.status === 'active' || m.status === 'pending');
      const readsFail = coaching.fails === true && ['coach_join_requests_list', 'coach_link_status', 'coach_clients'].includes(name);
      if (readsFail) return error(route, 500, 'XX000', 'boom');
      if (name === 'coach_join_requests_list') {
        if (!coachOf(record.p_gym)) return error(route, 403, '42501', 'forbidden');
        return json(route, 200, mock.coach.requests.filter((r) => r.gym_id === record.p_gym).map((r) => ({ id: r.id, display_name: r.display_name, created_at: r.created_at })));
      }
      if (name === 'coach_clients') {
        if (!coachOf(record.p_gym)) return error(route, 403, '42501', 'forbidden');
        return json(
          route,
          200,
          mock.members
            .filter((m) => m.gym_id === record.p_gym && live(m))
            .map((m) => ({ membership_id: m.id, display_name: m.display_name, status: m.status, joined_at: m.joined_at, contact_phone: m.contact_phone ?? null, shares_solo: m.shares_solo ?? false, last_workout_at: m.last_workout_at ?? null, has_plan: m.has_plan ?? false })),
        );
      }
      if (name === 'coach_link_status') {
        if (!coachOf(record.p_gym)) return json(route, 200, refused);
        return json(route, 200, { ok: true, has_link: mock.coach.link !== null, paused: mock.coach.link?.paused ?? false, created_at: mock.coach.link?.created_at ?? null });
      }
      if (name === 'create_coach_link') {
        if (!coachOf(record.p_gym)) return json(route, 200, refused);
        if (coaching.linkError) return json(route, 200, { ok: false, error: coaching.linkError });
        let code = '';
        for (let i = 0; i < 8; i++) code += CODE_ALPHABET.charAt((mock.coach.codes.length * 7 + i * 5 + 3) % CODE_ALPHABET.length);
        mock.coach.codes.push(code);
        mock.coach.link = { created_at: new Date().toISOString(), paused: false };
        return json(route, 200, { ok: true, code, invite_id: uid(++idCounter) });
      }
      if (name === 'pause_coach_link') {
        if (!coachOf(record.p_gym)) return json(route, 200, refused);
        if (mock.coach.link) mock.coach.link.paused = record.p_paused === true;
        return json(route, 200, { ok: true });
      }
      if (name === 'coach_join_request_decide') {
        const request = mock.coach.requests.find((r) => r.id === record.p_request);
        if (!request || !coachOf(request.gym_id)) return json(route, 200, { ok: false, error: 'not_found' });
        if (record.p_accept === true && coaching.decide) return json(route, 200, { ok: false, error: coaching.decide });
        mock.coach.requests.splice(mock.coach.requests.indexOf(request), 1);
        if (record.p_accept === true) {
          mock.members.push({ id: uid(++idCounter), gym_id: request.gym_id, display_name: request.display_name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: new Date().toISOString(), ended_at: null, created_at: new Date().toISOString(), contact_phone: null, shares_solo: false, last_workout_at: null, has_plan: false });
        }
        return json(route, 200, { ok: true });
      }
      if (name === 'set_client_phone') {
        const member = mock.members.find((m) => m.id === record.p_membership);
        if (!member || !coachOf(member.gym_id) || !live(member)) return json(route, 200, { ok: false, error: 'not_found' });
        const raw = typeof record.p_phone === 'string' ? record.p_phone : '';
        if (raw.length > 64) return json(route, 200, { ok: false, error: 'bad_phone' });
        const digits = raw.replace(/[٠-٩]/g, (d) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[\s\-()]/g, '');
        if (digits !== '' && !/^\+?[0-9]{6,19}$/.test(digits)) return json(route, 200, { ok: false, error: 'bad_phone' });
        member.contact_phone = digits === '' ? null : digits;
        return json(route, 200, { ok: true });
      }
      // close_coaching
      if (!coachOf(record.p_gym)) return json(route, 200, refused);
      let ended = 0;
      for (const m of mock.members) {
        if (m.gym_id === record.p_gym && m.role !== 'owner' && (m.status === 'active' || m.status === 'pending')) {
          m.status = 'ended';
          m.ended_at = new Date().toISOString();
          ended++;
        }
      }
      mock.coach.requests.splice(0, mock.coach.requests.length);
      if (mock.coach.link) mock.coach.link.paused = true;
      mock.coach.closed = true;
      return json(route, 200, { ok: true, ended });
    }
    // ---- Migration 0060: messages (the coach's side), answered from an in-memory thread ----
    if (path.startsWith('/rest/v1/rpc/') && ['coach_messages_page', 'send_coach_message', 'mark_thread_read', 'delete_my_message', 'set_thread_muted', 'coach_threads_summary'].includes(path.slice('/rest/v1/rpc/'.length))) {
      const name = path.slice('/rest/v1/rpc/'.length);
      if (name !== 'coach_messages_page' && name !== 'coach_threads_summary') mock.rpcs.push({ name, body: record });
      const thread = mock.coach.thread;
      const coachOf = (gymId: unknown): boolean => {
        const g = mine(String(gymId));
        return g?.role === 'owner' && g.kind === 'coach';
      };
      const activeClient = (id: unknown) => mock.members.find((m) => m.id === id && m.role === 'trainee' && m.status === 'active' && coachOf(m.gym_id));
      const notFound = { ok: false, error: 'not_found' };
      if (name === 'coach_threads_summary') {
        if (!coachOf(record.p_gym)) return json(route, 200, []);
        const ids = new Set(thread.messages.map((m) => m.membership_id));
        return json(
          route,
          200,
          [...ids].filter((id) => activeClient(id)).map((id) => {
            const read = thread.coachReadAt[id] ?? '';
            const own = thread.messages.filter((m) => m.membership_id === id);
            return { membership_id: id, unread: own.filter((m) => m.sender === 'client' && !m.deleted && m.created_at > read).length, last_message_at: own.map((m) => m.created_at).sort().at(-1) ?? null, muted: thread.muted[id] === true };
          }),
        );
      }
      if (name === 'delete_my_message') {
        const row = thread.messages.find((m) => m.id === record.p_message);
        if (!row || row.sender !== 'coach' || !activeClient(row.membership_id)) return json(route, 200, notFound);
        if (Date.now() - new Date(row.created_at).getTime() > DAY) return json(route, 200, { ok: false, error: 'too_late' });
        row.deleted = true;
        row.body = null;
        return json(route, 200, { ok: true });
      }
      const member = activeClient(record.p_membership);
      if (name === 'coach_messages_page') {
        if (options.coaching?.messagesFail) return error(route, 500, 'XX000', 'boom');
        if (!member) return json(route, 200, notFound);
        const all = thread.messages.filter((m) => m.membership_id === member.id).sort((a, b) => (a.created_at === b.created_at ? (a.id < b.id ? 1 : -1) : a.created_at < b.created_at ? 1 : -1));
        const before = typeof record.p_before_at === 'string' ? record.p_before_at : null;
        const rows = before ? all.filter((m) => m.created_at < before) : all;
        const limit = Math.min(Number(record.p_limit ?? 50), 50);
        return json(route, 200, {
          ok: true, role: 'coach', can_send: true, muted: thread.muted[member.id] === true, other_read_at: thread.clientReadAt[member.id] ?? null, more: rows.length > limit,
          messages: rows.slice(0, limit).map((m) => ({ id: m.id, sender: m.sender, body: m.body, deleted: m.deleted, created_at: m.created_at, mine: m.sender === 'coach', ...(m.sender === 'coach' ? { client_id: m.client_id } : {}) })),
        });
      }
      if (!member) return json(route, 200, notFound);
      if (name === 'mark_thread_read') {
        thread.coachReadAt[member.id] = new Date().toISOString();
        return json(route, 200, { ok: true });
      }
      if (name === 'set_thread_muted') {
        thread.muted[member.id] = record.p_muted === true;
        return json(route, 200, { ok: true });
      }
      // send_coach_message: idempotent by client id, 1 to 2000 characters.
      const dup = thread.messages.find((m) => m.membership_id === member.id && m.client_id === record.p_client_id);
      if (dup) return json(route, 200, { ok: true, id: dup.id, created_at: dup.created_at, duplicate: true });
      const body = typeof record.p_body === 'string' ? record.p_body.trim() : '';
      if (body.length < 1 || body.length > 2000) return json(route, 200, { ok: false, error: 'invalid' });
      const row: FakeThreadMessage = { id: `bbbbbbbb-0000-4000-8000-${String(900 + thread.messages.length).padStart(12, '0')}`, membership_id: member.id, sender: 'coach', body, deleted: false, created_at: new Date().toISOString(), client_id: String(record.p_client_id) };
      thread.messages.push(row);
      return json(route, 200, { ok: true, id: row.id, created_at: row.created_at });
    }
    // ---- Migration 0062: coach fees (the coach's side), answered from in-memory payments ----
    if (path.startsWith('/rest/v1/rpc/') && ['coach_payments_page', 'set_coach_fee', 'record_coach_payment', 'void_coach_payment', 'coach_fees_summary'].includes(path.slice('/rest/v1/rpc/'.length))) {
      const name = path.slice('/rest/v1/rpc/'.length);
      if (name !== 'coach_payments_page' && name !== 'coach_fees_summary') mock.rpcs.push({ name, body: record });
      const fees = mock.coach.fees;
      const coachOf = (gymId: unknown): boolean => {
        const g = mine(String(gymId));
        return g?.role === 'owner' && g.kind === 'coach';
      };
      const activeClient = (id: unknown) => mock.members.find((m) => m.id === id && m.role === 'trainee' && m.status === 'active' && coachOf(m.gym_id));
      const notFound = { ok: false, error: 'not_found' };
      const today = new Date().toISOString().slice(0, 10);
      const plus = (date: string, months: number): string => {
        const d = new Date(`${date}T00:00:00Z`);
        const day = d.getUTCDate();
        d.setUTCDate(1);
        d.setUTCMonth(d.getUTCMonth() + months);
        const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
        d.setUTCDate(Math.min(day, last));
        return d.toISOString().slice(0, 10);
      };
      // The one place "paid until" is worked out: replay the live payments, each from the later of the previous end and its own date.
      const until = (id: string): string | null => {
        let end: string | null = null;
        for (const p of fees.payments.filter((x) => x.membership_id === id && !x.voided).sort((a, b) => (a.paid_on === b.paid_on ? (a.created_at < b.created_at ? -1 : 1) : a.paid_on < b.paid_on ? -1 : 1))) {
          const from: string = end !== null && end > p.paid_on ? end : p.paid_on;
          end = plus(from, p.covers_months);
        }
        return end;
      };
      const hasFee = (id: string) => id in fees.monthly || fees.payments.some((p) => p.membership_id === id);
      if (name === 'coach_fees_summary') {
        if (!coachOf(record.p_gym)) return json(route, 200, notFound);
        const clients = mock.members.filter((m) => m.gym_id === record.p_gym && m.role === 'trainee' && m.status === 'active');
        const month = today.slice(0, 7);
        const total = fees.payments.filter((p) => !p.voided && p.paid_on.startsWith(month) && clients.some((c) => c.id === p.membership_id)).reduce((sum, p) => sum + p.amount, 0);
        return json(route, 200, {
          ok: true, today, month_total: total,
          clients: clients.map((c) => {
            const u = until(c.id);
            const left = u === null ? 0 : Math.round((Date.parse(`${u}T00:00:00Z`) - Date.parse(`${today}T00:00:00Z`)) / DAY);
            return { membership_id: c.id, monthly_fee: hasFee(c.id) ? (fees.monthly[c.id] ?? 0) : null, paid_until: u, state: u === null ? 'none' : left < 0 ? 'due' : left <= 7 ? 'due_soon' : 'paid' };
          }),
        });
      }
      if (name === 'void_coach_payment') {
        const row = fees.payments.find((p) => p.id === record.p_payment);
        if (!row || !activeClient(row.membership_id)) return json(route, 200, notFound);
        const duplicate = row.voided;
        row.voided = true;
        return json(route, 200, { ok: true, paid_until: until(row.membership_id), ...(duplicate ? { duplicate: true } : {}) });
      }
      const member = activeClient(record.p_membership);
      if (name === 'coach_payments_page') {
        if (options.coaching?.feesFail) return error(route, 500, 'XX000', 'boom');
        if (!member) return json(route, 200, notFound);
        if ((record.p_before_paid_on === null) !== (record.p_before_created === null)) return json(route, 200, { ok: false, error: 'invalid' });
        const all = fees.payments.filter((p) => p.membership_id === member.id).sort((a, b) => (a.paid_on === b.paid_on ? (a.created_at === b.created_at ? (a.id < b.id ? 1 : -1) : a.created_at < b.created_at ? 1 : -1) : a.paid_on < b.paid_on ? 1 : -1));
        const beforeOn = typeof record.p_before_paid_on === 'string' ? record.p_before_paid_on : null;
        const beforeAt = typeof record.p_before_created === 'string' ? record.p_before_created : null;
        const rows = beforeOn && beforeAt ? all.filter((p) => p.paid_on < beforeOn || (p.paid_on === beforeOn && p.created_at < beforeAt)) : all;
        const limit = Math.min(Number(record.p_limit ?? 50), 50);
        return json(route, 200, {
          ok: true,
          fee: hasFee(member.id) ? { monthly_fee: fees.monthly[member.id] ?? 0, paid_until: until(member.id), currency: 'EGP' } : null,
          payments: rows.slice(0, limit).map((p) => ({ id: p.id, amount: p.amount, method: p.method, paid_on: p.paid_on, covers_months: p.covers_months, note: p.note, created_at: p.created_at, voided: p.voided })),
          more: rows.length > limit,
        });
      }
      if (!member) return json(route, 200, notFound);
      if (name === 'set_coach_fee') {
        const fee = record.p_monthly_fee;
        if (typeof fee !== 'number' || !Number.isInteger(fee) || fee < 0 || fee > 100_000_000) return json(route, 200, { ok: false, error: 'invalid' });
        fees.monthly[member.id] = fee;
        return json(route, 200, { ok: true });
      }
      // record_coach_payment: idempotent by client key, the server's rules, 200 a day.
      const dup = fees.payments.find((p) => p.membership_id === member.id && p.client_key === record.p_client_key);
      const note = typeof record.p_note === 'string' ? record.p_note.trim() : null;
      const ago = typeof record.p_paid_on === 'string' ? Math.round((Date.parse(`${today}T00:00:00Z`) - Date.parse(`${record.p_paid_on}T00:00:00Z`)) / DAY) : Number.NaN;
      if (typeof record.p_client_key !== 'string' || typeof record.p_amount !== 'number' || !Number.isInteger(record.p_amount) || record.p_amount < 1 || record.p_amount > 100_000_000 || !['cash', 'instapay', 'wallet', 'bank', 'other'].includes(String(record.p_method)) || !(ago >= -1 && ago <= 366) || typeof record.p_covers_months !== 'number' || !Number.isInteger(record.p_covers_months) || record.p_covers_months < 1 || record.p_covers_months > 12 || (note !== null && (note.length > 200 || note === ''))) {
        return json(route, 200, { ok: false, error: 'invalid' });
      }
      if (dup) return json(route, 200, { ok: true, id: dup.id, paid_until: until(member.id), duplicate: true });
      const row: FakePayment = { id: `dddddddd-0000-4000-8000-${String(fees.payments.length + 1).padStart(12, '0')}`, membership_id: member.id, client_key: record.p_client_key, amount: record.p_amount, method: record.p_method as FakePayment['method'], paid_on: String(record.p_paid_on), covers_months: record.p_covers_months, note, created_at: new Date().toISOString(), voided: false };
      fees.payments.push(row);
      return json(route, 200, { ok: true, id: row.id, paid_until: until(member.id) });
    }
    // ---- Migration 0058: weekly check-ins (the coach's side) ----
    if (path.startsWith('/rest/v1/rpc/') && ['coach_week_checkins', 'coach_checkin_days', 'reply_checkin', 'mark_checkin_seen', 'set_checkin_day', 'set_space_checkin_day'].includes(path.slice('/rest/v1/rpc/'.length))) {
      const name = path.slice('/rest/v1/rpc/'.length);
      if (name !== 'coach_week_checkins' && name !== 'coach_checkin_days') mock.rpcs.push({ name, body: record });
      const coaching = options.coaching ?? {};
      const coachOf = (gymId: unknown): boolean => {
        const g = mine(String(gymId));
        return g?.role === 'owner' && g.kind === 'coach';
      };
      if (name === 'coach_week_checkins') {
        if (coaching.checkinsFail) return error(route, 500, 'XX000', 'boom');
        if (!coachOf(record.p_gym)) return json(route, 200, []);
        // The week that holds now: Saturday to Friday, due on the Friday (the default day).
        const nowDate = new Date();
        const back = (nowDate.getUTCDay() + 1) % 7;
        const start = new Date(Date.UTC(nowDate.getUTCFullYear(), nowDate.getUTCMonth(), nowDate.getUTCDate() - back));
        const weekStart = start.toISOString().slice(0, 10);
        const due = new Date(start.getTime() + 6 * DAY).toISOString().slice(0, 10);
        return json(
          route,
          200,
          mock.members
            .filter((m) => m.gym_id === record.p_gym && m.role === 'trainee' && m.status === 'active')
            .map((m) => {
              const sent = mock.coach.checkins.find((c) => c.membership_id === m.id && c.week_start === weekStart);
              return { membership_id: m.id, week_start: weekStart, due, state: sent ? 'submitted' : (coaching.states?.[m.id] ?? 'open'), checkin_id: sent?.id ?? null };
            }),
        );
      }
      if (name === 'coach_checkin_days') {
        // Migration 0059: the saved days (the space's default 5 = Friday), active clients only.
        if (!coachOf(record.p_gym)) return json(route, 200, { ok: false, error: 'not_found' });
        const clients = mock.members.filter((m) => m.gym_id === record.p_gym && m.role === 'trainee' && m.status === 'active').map((m) => ({ membership_id: m.id, weekday: mock.coach.clientDays[m.id] ?? null }));
        return json(route, 200, { ok: true, space_day: mock.coach.spaceDay ?? 5, clients });
      }
      if (name === 'set_space_checkin_day') {
        if (!coachOf(record.p_gym)) return json(route, 200, { ok: false, error: 'not_found' });
        if (typeof record.p_weekday !== 'number' || record.p_weekday < 0 || record.p_weekday > 6) return json(route, 200, { ok: false, error: 'invalid' });
        mock.coach.spaceDay = record.p_weekday;
        return json(route, 200, { ok: true });
      }
      if (name === 'set_checkin_day') {
        const member = mock.members.find((m) => m.id === record.p_membership);
        if (!member || !coachOf(member.gym_id) || member.status !== 'active') return json(route, 200, { ok: false, error: 'not_found' });
        if (record.p_weekday !== null && (typeof record.p_weekday !== 'number' || record.p_weekday < 0 || record.p_weekday > 6)) return json(route, 200, { ok: false, error: 'invalid' });
        mock.coach.clientDays[member.id] = record.p_weekday;
        return json(route, 200, { ok: true });
      }
      const row = mock.coach.checkins.find((c) => c.id === record.p_checkin);
      if (!row || !coachOf(row.gym_id)) return json(route, 200, { ok: false, error: 'not_found' });
      if (name === 'mark_checkin_seen') {
        row.seen_by_coach_at ??= new Date().toISOString();
        return json(route, 200, { ok: true });
      }
      // reply_checkin
      if (coaching.replyError) return json(route, 200, { ok: false, error: coaching.replyError });
      const reply = typeof record.p_text === 'string' ? record.p_text.trim() : '';
      if (reply.length < 1 || reply.length > 1000) return json(route, 200, { ok: false, error: 'invalid' });
      row.coach_reply = reply;
      row.replied_at = new Date().toISOString();
      row.seen_by_coach_at ??= row.replied_at;
      return json(route, 200, { ok: true });
    }
    // ---- Migration 0068: nutrition (the coach's side) ----
    if (['/rest/v1/nutrition_plans', '/rest/v1/nutrition_shares', '/rest/v1/nutrition_days'].includes(path) && method === 'GET') {
      const id = /^eq\.(.+)$/.exec(url.searchParams.get('membership_id') ?? '')?.[1] ?? '';
      const { plans, shares, days } = mock.coach.nutrition;
      if (path.endsWith('plans')) return json(route, 200, plans[id] ? [{ membership_id: id, ...plans[id] }] : []);
      if (path.endsWith('shares')) return json(route, 200, shares[id] ? [{ membership_id: id, since: shares[id] }] : []);
      const from = /^gte\.(.+)$/.exec(url.searchParams.get('day') ?? '')?.[1] ?? '';
      const since = shares[id];
      return json(route, 200, days.filter((d) => since !== undefined && d.membership_id === id && d.day >= from && d.day >= since).map((d) => ({ day: d.day, followed: d.followed, water_ml: d.water_ml, meals: d.meals ?? null, meals_total: d.meals_total ?? null })));
    }
    if (path === '/rest/v1/rpc/save_nutrition_plan') {
      mock.rpcs.push({ name: 'save_nutrition_plan', body: record });
      const id = String(record.p_membership);
      const version = mock.coach.nutrition.plans[id]?.version ?? 0;
      if (record.p_base_version !== version) return error(route, 400, 'P0001', 'plan_changed');
      mock.coach.nutrition.plans[id] = { version: version + 1, body: record.p_body as Record<string, unknown> };
      return json(route, 200, { version: version + 1, updated_at: new Date().toISOString() });
    }
    // ---- Migration 0070: meal templates of a coaching space ----
    if (path === '/rest/v1/nutrition_templates' && method === 'GET') {
      const gym = /^eq\.(.+)$/.exec(url.searchParams.get('gym_id') ?? '')?.[1] ?? '';
      return json(route, 200, (mock.coach.nutrition.templates ?? []).filter((t) => t.gym_id === gym && mine(t.gym_id)?.role === 'owner'));
    }
    if (path === '/rest/v1/rpc/save_nutrition_template') {
      mock.rpcs.push({ name: 'save_nutrition_template', body: record });
      const templates = (mock.coach.nutrition.templates ??= []);
      if (mine(String(record.p_gym))?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      const row = record.p_id === null ? undefined : templates.find((t) => t.id === record.p_id);
      if (record.p_id !== null && !row) return error(route, 403, '42501', 'forbidden');
      if (record.p_base_version !== (row?.version ?? 0)) return error(route, 400, 'P0001', 'template_changed');
      if (!row && templates.length >= 50) return error(route, 400, 'P0001', 'too_many_templates');
      const saved = row ?? { id: `99999999-0000-4000-8000-${String(templates.length + 1).padStart(12, '0')}`, gym_id: String(record.p_gym), name: '', body: {}, version: 0 };
      saved.name = String(record.p_name);
      saved.body = record.p_body as Record<string, unknown>;
      saved.version += 1;
      if (!row) templates.push(saved);
      return json(route, 200, { id: saved.id, version: saved.version, updated_at: new Date().toISOString() });
    }
    if (path === '/rest/v1/rpc/delete_nutrition_template') {
      mock.rpcs.push({ name: 'delete_nutrition_template', body: record });
      const templates = mock.coach.nutrition.templates ?? [];
      const at = templates.findIndex((t) => t.id === record.p_id);
      if (at < 0) return error(route, 403, '42501', 'forbidden');
      templates.splice(at, 1);
      return json(route, 200, true);
    }
    if (path === '/rest/v1/coach_checkins' && method === 'GET') {
      if (options.coaching?.checkinsFail) return error(route, 500, 'XX000', 'boom');
      const byMembership = /^eq\.(.+)$/.exec(url.searchParams.get('membership_id') ?? '')?.[1];
      const ids = /^in\.\((.*)\)$/.exec(url.searchParams.get('id') ?? '')?.[1]?.split(',') ?? null;
      const limit = Number(url.searchParams.get('limit') ?? '1000');
      const list = mock.coach.checkins
        .filter((c) => (byMembership ? c.membership_id === byMembership : true) && (ids ? ids.includes(c.id) : true) && mine(c.gym_id)?.role === 'owner')
        .sort((a, b) => b.week_start.localeCompare(a.week_start))
        .slice(0, limit);
      return json(route, 200, list.map((c) => (url.searchParams.get('select') === 'id, seen_by_coach_at' ? { id: c.id, seen_by_coach_at: c.seen_by_coach_at } : c)));
    }
    // Several photos at once (createSignedUrls): one answer per path, 60 seconds.
    if (path === '/storage/v1/object/sign/body-photos' && method === 'POST') {
      const paths = Array.isArray(record.paths) ? (record.paths as string[]) : [];
      mock.storage.push(`sign-batch/${String(record.expiresIn)}/${paths.length}`);
      for (const p of paths) mock.storage.push(`sign/body-photos/${p}`);
      return json(
        route,
        200,
        paths.map((p) => (options.coaching?.photos === 'error' ? { error: 'Object not found', path: p, signedURL: null } : { error: null, path: p, signedURL: `/object/sign/body-photos/${p}?token=e2e-token` })),
      );
    }
    // ---- 0055: body measurements ----
    if (path === '/rest/v1/rpc/get_body_entries_for' || path === '/rest/v1/rpc/save_body_entry_for') {
      const save = path.endsWith('save_body_entry_for');
      mock.rpcs.push({ name: save ? 'save_body_entry_for' : 'get_body_entries_for', body: record });
      const target = mock.members.find((m) => m.id === record.p_membership_id);
      if (!canFor('members_body', target) || !target || target.status !== 'active' || target.role !== 'trainee') return error(route, 403, '42501', 'forbidden');
      const data = mock.body[target.id];
      if (!save) {
        if (!data?.shared) return json(route, 200, { shared: false, photos: false, entries: [] });
        return json(route, 200, { shared: true, photos: data.photos, entries: [...data.entries].sort((a, b) => a.measured_at.localeCompare(b.measured_at)) });
      }
      if (!data?.shared) return error(route, 403, '42501', 'not_shared');
      const entry = record.p_entry as Record<string, unknown>;
      mock.bodySaves.push(entry);
      if (typeof entry.id !== 'string' || ('created_at' in entry) || ('updated_at' in entry)) return error(route, 400, '22023', 'invalid_body_entry');
      const at = data.entries.findIndex((e) => e.id === entry.id);
      if (at >= 0 && data.entries[at]?.source !== 'gym') return error(route, 403, '42501', 'forbidden');
      if (entry.deleted === true) {
        if (at >= 0) data.entries.splice(at, 1);
        return json(route, 200, { id: entry.id, status: 'deleted' });
      }
      const metrics = Object.entries(entry).filter(([k, v]) => !['id', 'measured_at', 'kind', 'note', 'deleted'].includes(k) && typeof v === 'number');
      if (metrics.length === 0 || typeof entry.measured_at !== 'string' || Number.isNaN(Date.parse(entry.measured_at))) return error(route, 400, '22023', 'invalid_body_entry');
      const now = new Date().toISOString();
      const row: FakeBodyEntry = { ...entry, id: entry.id, measured_at: entry.measured_at, kind: entry.kind === 'inbody' ? 'inbody' : 'manual', source: 'gym', created_at: at >= 0 ? (data.entries[at]?.created_at ?? now) : now, updated_at: now };
      delete row.deleted;
      if (at >= 0) data.entries[at] = row;
      else data.entries.push(row);
      return json(route, 200, { id: entry.id, status: 'stored' });
    }
    if (path === '/rest/v1/body_photos' && method === 'GET') {
      const list = /^in\.\((.*)\)$/.exec(url.searchParams.get('entry_id') ?? '')?.[1]?.split(',') ?? [];
      const rows = Object.values(mock.body).filter((b) => b.shared && b.photos).flatMap((b) => b.photoRows).filter((r) => list.includes(r.entry_id));
      return json(route, 200, rows.map((r) => ({ id: r.id, person_id: FAKE_BODY_PERSON, entry_id: r.entry_id, pose: r.pose, created_at: '2026-12-01T10:00:00+00:00' })));
    }
    if (path.startsWith('/storage/v1/object/sign/body-photos/') && method === 'POST') {
      const objectPath = path.replace('/storage/v1/object/sign/body-photos/', '');
      mock.storage.push(`sign/body-photos/${objectPath}`);
      return json(route, 200, { signedURL: `/object/sign/body-photos/${objectPath}?token=e2e-token` });
    }
    if (path.startsWith('/storage/v1/object/sign/body-photos/') && method === 'GET') {
      mock.storage.push(`photo/${path.replace('/storage/v1/object/sign/body-photos/', '')}`);
      return route.fulfill({ status: 200, contentType: 'image/png', headers: { 'access-control-allow-origin': '*' }, body: LOGO_PNG });
    }
    // ---- 0028: captain permissions ----
    if (path === '/rest/v1/rpc/set_staff_access') {
      mock.rpcs.push({ name: 'set_staff_access', body: record });
      if (options.noStaff) return error(route, 404, 'PGRST202', 'Could not find the function public.set_staff_access in the schema cache');
      if (behaviour.setStaff === 'forbidden') return error(route, 403, '42501', 'forbidden');
      if (behaviour.setStaff === 'server_error') return error(route, 500, 'XX000', 'boom');
      const captain = mock.members.find((m) => m.id === record.p_membership);
      if (!captain || captain.role !== 'captain') return error(route, 400, '22023', 'invalid_membership');
      if (mine(captain.gym_id)?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      const wantedPerms = record.p_permissions as string[];
      captain.staff_permissions = ALL6.filter((p) => wantedPerms.includes(p));
      captain.all_trainees = record.p_all_trainees === true;
      for (let i = mock.scope.length - 1; i >= 0; i--) if (mock.scope[i]?.captain === captain.id) mock.scope.splice(i, 1);
      if (!captain.all_trainees) for (const t of record.p_trainees as string[]) mock.scope.push({ captain: captain.id, trainee: t });
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    if (path === '/rest/v1/rpc/add_trainee') {
      mock.rpcs.push({ name: 'add_trainee', body: record });
      if (options.noStaff) return error(route, 404, 'PGRST202', 'Could not find the function public.add_trainee in the schema cache');
      if (!can(String(record.p_gym), 'members_manage')) return error(route, 403, '42501', 'forbidden');
      if (options.delayMs) await new Promise((resolve) => setTimeout(resolve, options.delayMs));
      insertCount++;
      if (behaviour.failInsertAt.includes(insertCount)) return error(route, 500, 'XX000', 'boom');
      mock.added.push(record);
      // The same row the direct insert would make, so tests of the add flow read `inserts` either way.
      mock.inserts.push({ gym_id: record.p_gym, display_name: record.p_name, role: 'trainee', can_edit_targets: record.p_can_edit_targets, can_edit_plan: record.p_can_edit_plan, can_build_own_plan: record.p_can_build_own_plan });
      const row: FakeMember = {
        id: uid(++idCounter),
        gym_id: String(record.p_gym),
        display_name: String(record.p_name),
        role: 'trainee',
        status: 'pending',
        can_edit_targets: record.p_can_edit_targets === true,
        can_edit_plan: record.p_can_edit_plan === true,
        can_build_own_plan: record.p_can_build_own_plan === true,
        joined_at: null,
        ended_at: null,
        created_at: new Date().toISOString(),
      };
      mock.members.push(row);
      const g = mine(row.gym_id);
      if (g?.role === 'captain' && g.allTrainees === false) mock.scope.push({ captain: M.captain, trainee: row.id });
      return json(route, 200, row.id);
    }
    if (path === '/rest/v1/rpc/gym_custom_exercises') {
      mock.rpcs.push({ name: 'gym_custom_exercises', body: record });
      if (options.noStaff) return error(route, 404, 'PGRST202', 'Could not find the function public.gym_custom_exercises in the schema cache');
      if (!can(String(record.p_gym), 'templates_exercises')) return error(route, 403, '42501', 'forbidden');
      const found = new Map<string, { id: string; name_ar: string; name_en: string }>();
      for (const m of mock.members.filter((x) => x.gym_id === record.p_gym)) {
        const days = (mock.plans[m.id]?.body as { days?: { exercises?: { id?: string; name?: { en?: string; ar?: string } }[] }[] } | undefined)?.days ?? [];
        for (const d of days) {
          for (const e of d.exercises ?? []) {
            if (e.id && /^ex-[a-z0-9]{1,20}(-[0-9]{1,4})?$/.test(e.id) && !found.has(e.id)) found.set(e.id, { id: e.id, name_ar: e.name?.ar ?? '', name_en: e.name?.en ?? '' });
          }
        }
      }
      return json(route, 200, [...found.values()]);
    }
    if (path === '/rest/v1/captain_trainees') {
      if (options.noStaff) return error(route, 404, 'PGRST205', "Could not find the table 'public.captain_trainees' in the schema cache");
      if (mine(GYM_A.id)?.role !== 'owner') return json(route, 200, method === 'GET' ? mock.scope.filter((x) => x.captain === M.captain).map((x) => ({ captain_membership_id: x.captain, trainee_membership_id: x.trainee })) : []);
      if (method === 'GET') return json(route, 200, mock.scope.map((x) => ({ captain_membership_id: x.captain, trainee_membership_id: x.trainee })));
      if (method === 'POST') {
        const row = { captain: String(record.captain_membership_id), trainee: String(record.trainee_membership_id) };
        if (mock.scope.some((x) => x.captain === row.captain && x.trainee === row.trainee)) return error(route, 409, '23505', 'duplicate key value violates unique constraint');
        mock.scope.push(row);
        return route.fulfill({ status: 201, headers: { 'access-control-allow-origin': '*' } });
      }
      if (method === 'DELETE') {
        const cap = wanted(url, 'captain_membership_id');
        const tr = wanted(url, 'trainee_membership_id');
        for (let i = mock.scope.length - 1; i >= 0; i--) if (mock.scope[i]?.captain === cap && mock.scope[i]?.trainee === tr) mock.scope.splice(i, 1);
        return json(route, 200, []);
      }
    }
    if (path === '/rest/v1/rpc/revoke_invite') {
      mock.rpcs.push({ name: 'revoke_invite', body: record });
      const invite = mock.invites.find((i) => i.id === record.p_invite_id);
      if (invite) invite.revoked_at = new Date().toISOString();
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    // ---- Migration 0035: the owner's front desk RPCs (owner only; the key hash is never listed) ----
    if (path === '/rest/v1/rpc/gym_desk_status') {
      mock.rpcs.push({ name: 'gym_desk_status', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner') return error(route, 403, '42501', 'not allowed');
      return json(route, 200, mock.desks.filter((d) => d.gym_id === record.p_gym_id));
    }
    if (path === '/rest/v1/rpc/desk_pairing_create') {
      mock.rpcs.push({ name: 'desk_pairing_create', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner' || behaviour.pairing === 'forbidden') return error(route, 403, '42501', 'not allowed');
      if (behaviour.pairing === 'server_error') return error(route, 500, 'XX000', 'boom');
      const code = behaviour.pairing === 'bad_code' ? 'SHORT' : (PAIRING_CODES[pairingCount++ % PAIRING_CODES.length] as string);
      return json(route, 200, { code, expires_at: new Date(Date.now() + 10 * 60_000).toISOString().replace('Z', '+00:00') });
    }
    if (path === '/rest/v1/rpc/desk_revoke') {
      mock.rpcs.push({ name: 'desk_revoke', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner' || behaviour.revoke === 'forbidden') return error(route, 403, '42501', 'not allowed');
      if (behaviour.revoke === 'server_error') return error(route, 500, 'XX000', 'boom');
      const desk = mock.desks.find((d) => d.id === record.p_desk_id && d.gym_id === record.p_gym_id && d.status !== 'revoked');
      if (!desk) return error(route, 404, 'P0002', 'unknown desk');
      desk.status = 'revoked';
      desk.revoked_at = new Date().toISOString().replace('Z', '+00:00');
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    // ---- Migration 0039: the check-in QR and the desk card links ----
    if (path === '/rest/v1/rpc/checkin_code_print') {
      mock.rpcs.push({ name: 'checkin_code_print', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      return json(route, 200, { exists: checkin.exists, rotated_at: checkin.rotatedAt, far_alert: checkin.farAlert });
    }
    if (path === '/rest/v1/rpc/checkin_code_rotate') {
      mock.rpcs.push({ name: 'checkin_code_rotate', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner' || options.checkinQr?.rotate === 'forbidden') return error(route, 403, '42501', 'forbidden');
      checkin.exists = true;
      checkin.rotatedAt = new Date().toISOString().replace('Z', '+00:00');
      return json(route, 200, { code: CHECKIN_CODES[checkinCount++ % CHECKIN_CODES.length], rotated_at: checkin.rotatedAt });
    }
    if (path === '/rest/v1/rpc/checkin_far_alert_set') {
      mock.rpcs.push({ name: 'checkin_far_alert_set', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      checkin.farAlert = record.p_on === true;
      return json(route, 200, checkin.farAlert);
    }
    if (path === '/rest/v1/desk_customer_links' && method === 'GET') {
      const membership = wanted(url, 'membership_id');
      return json(route, 200, deskLinks.filter((l) => l.membership_id === membership && l.unlinked_at === null).map(({ customer_id, linked_at }) => ({ customer_id, linked_at })));
    }
    if (path === '/rest/v1/rpc/unlink_gym_card') {
      mock.rpcs.push({ name: 'unlink_gym_card', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      let n = 0;
      for (const l of deskLinks) if (l.customer_id === record.p_customer_id && l.unlinked_at === null) { l.unlinked_at = new Date().toISOString(); n += 1; }
      return json(route, 200, n > 0);
    }
    // ---- Migration 0036: reports and alerts (owner, or a captain with desk_reports) ----
    if (path === '/rest/v1/rpc/report_today') {
      mock.rpcs.push({ name: 'report_today', body: record });
      if (!can(String(record.p_gym_id), 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      return json(route, 200, options.report ?? seedReport());
    }
    // ---- Migration 0038: money by date range ----
    if (path === '/rest/v1/rpc/report_range') {
      mock.rpcs.push({ name: 'report_range', body: record });
      if (options.range?.missing) return error(route, 404, 'PGRST202', 'Could not find the function');
      const gymId = String(record.p_gym_id);
      if (!can(gymId, 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      if (options.range?.fails) return error(route, 500, 'XX000', 'boom');
      const from = String(record.p_from);
      const to = String(record.p_to);
      const asOwner = mine(gymId)?.role === 'owner';
      return json(route, 200, options.range?.reply ? options.range.reply(from, to, asOwner) : seedRange(from, to, asOwner, {}, Date.now(), typeof record.p_prev_from === 'string' && typeof record.p_prev_to === 'string' ? { from: record.p_prev_from, to: record.p_prev_to } : undefined));
    }
    // ---- Migration 0042: the follow-up lists ----
    if (path === '/rest/v1/rpc/followup_list') {
      mock.rpcs.push({ name: 'followup_list', body: record });
      if (options.followup?.missing) return error(route, 404, 'PGRST202', 'Could not find the function');
      const gymId = String(record.p_gym_id);
      if (!can(gymId, 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      if (options.followup?.fails) return error(route, 500, 'XX000', 'boom');
      const list = record.p_list;
      if (list !== 'expiring' && list !== 'expired' && list !== 'debt' && list !== 'inactive') return error(route, 400, '22023', 'invalid_list');
      const asOwner = mine(gymId)?.role === 'owner';
      return json(route, 200, options.followup?.reply ? options.followup.reply(list, asOwner) : seedFollowup(list, asOwner));
    }
    // ---- W8b: the push after an announcement (recorded in `requests`; the answer never matters to the page) ----
    if (path === '/functions/v1/notify_members') {
      if (record.test !== undefined) {
        switch (options.announcements?.testSend ?? 'ok') {
          case 'no_devices':
            return json(route, 200, { ok: false, error: 'no_devices' });
          case 'throttled':
            return json(route, 200, { ok: false, error: 'throttled', retry_at: new Date(Date.now() + 3_600_000).toISOString() });
          case 'fails':
            return json(route, 500, { ok: false, error: 'server_error' });
          default:
            return json(route, 200, { ok: true, devices: 2, sent: 2 });
        }
      }
      return json(route, options.announcements?.pushFails ? 500 : 202, { ok: true });
    }
    // ---- Migration 0044: announcements (owner only) ----
    if (path === '/rest/v1/rpc/announce_reach' || path === '/rest/v1/rpc/gym_announce' || path === '/rest/v1/rpc/gym_announcements_list') {
      const name = path.split('/').pop() ?? '';
      mock.rpcs.push({ name, body: record });
      const behaviourA = options.announcements ?? {};
      if (behaviourA.missing) return error(route, 404, 'PGRST202', 'Could not find the function');
      const gymId = String(record.p_gym_id);
      if (mine(gymId)?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      if (behaviourA.fails || (name === 'gym_announce' && behaviourA.sendFails)) return error(route, 500, 'XX000', 'boom');
      if (name === 'announce_reach') {
        return json(route, 200, { all: 12, running: 8, ended: 2, linked: 9, with_push: 5, time_zone: 'Africa/Cairo', ...behaviourA.reach });
      }
      if (name === 'gym_announce') {
        if (behaviourA.sendError === 'too_many') return json(route, 200, { ok: false, error: 'too_many', retry_at: behaviourA.retryAt ?? new Date(Date.now() + 5 * 3_600_000).toISOString() });
        if (behaviourA.sendError) return json(route, 200, { ok: false, error: behaviourA.sendError });
        const audience = record.p_audience as 'all' | 'running' | 'ended';
        const counts = { all: 12, running: 8, ended: 2, ...behaviourA.reach };
        const row: FakeAnnouncement = {
          id: `0b1c2d3e-4f50-4a6b-8c7d-${String(mock.announcements.length + 1).padStart(12, '0')}`,
          gym_id: gymId,
          title: String(record.p_title).trim(),
          body: String(record.p_body).trim(),
          audience,
          recipients: counts[audience],
          created_at: new Date().toISOString(),
          push: { state: 'none', sent: null, failed: null },
        };
        mock.announcements.unshift(row);
        return json(route, 200, { ok: true, id: row.id, recipients: row.recipients, created_at: row.created_at });
      }
      const rows = mock.announcements.filter((a) => a.gym_id === gymId);
      const before = typeof record.p_before_at === 'string' ? Date.parse(record.p_before_at) : null;
      const older = before === null ? rows : rows.filter((a) => Date.parse(a.created_at) < before || (Date.parse(a.created_at) === before && a.id < String(record.p_before_id)));
      const shown = older.slice(0, 20);
      return json(route, 200, { items: shown.map((a) => withoutGym(a)), more: older.length > shown.length });
    }
    if (path === '/rest/v1/rpc/gym_alerts_list') {
      mock.rpcs.push({ name: 'gym_alerts_list', body: record });
      const gymId = String(record.p_gym_id);
      if (!can(gymId, 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      const before = typeof record.p_before === 'number' ? record.p_before : Number.MAX_SAFE_INTEGER;
      const limit = typeof record.p_limit === 'number' ? record.p_limit : 50;
      const rows = mock.alerts.filter((a) => a.gym_id === gymId && a.id < before).sort((a, b) => b.id - a.id);
      const shown = rows.slice(0, limit);
      return json(route, 200, {
        alerts: shown.map((a) => withoutGym(a)),
        has_more: rows.length > shown.length,
        unseen: mock.alerts.filter((a) => a.gym_id === gymId && !a.seen).length,
        held: mine(gymId)?.role === 'owner' ? mock.held.filter((h) => h.gym_id === gymId).length : 0,
      });
    }
    // ---- Migration 0048: member requests and pay options (owner only) ----
    if (
      path === '/rest/v1/rpc/member_requests_open_count' ||
      path === '/rest/v1/rpc/member_requests_list' ||
      path === '/rest/v1/rpc/member_request_decide' ||
      path === '/rest/v1/rpc/member_request_close' ||
      path === '/rest/v1/rpc/gym_pay_options_get' ||
      path === '/rest/v1/rpc/gym_pay_options_set'
    ) {
      const name = path.split('/').pop() ?? '';
      // The nav badge reads the open count on every owner page: like
      // my_captain_invites, it is not logged, so other pages' exact call lists hold.
      if (name !== 'member_requests_open_count') mock.rpcs.push({ name, body: record });
      const behaviourR = options.memberRequests ?? {};
      if (behaviourR.missing) return error(route, 404, 'PGRST202', 'Could not find the function');
      if (name === 'member_request_decide' || name === 'member_request_close') {
        const row = mock.memberRequests.find((r) => r.id === record.p_id);
        if (!row || mine(row.gym_id)?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
        if (behaviourR.fails) return error(route, 500, 'XX000', 'boom');
        if (behaviourR.decide) return json(route, 200, { ok: false, error: behaviourR.decide });
        if (name === 'member_request_close') {
          row.status = 'closed';
          row.close_note = String(record.p_note);
          row.closed_at = new Date().toISOString();
        } else {
          const decision = String(record.p_decision);
          row.status = decision === 'accept' ? 'accepted' : decision === 'decline' ? 'declined' : 'checking';
          row.decided_by = 'owner';
          if (decision === 'decline') {
            row.decline_reason = String(record.p_text);
            row.closed_at = new Date().toISOString();
          }
          if (decision === 'checking') row.checking_note = String(record.p_text);
        }
        return json(route, 200, { ok: true });
      }
      const gymId = String(record.p_gym_id);
      if (mine(gymId)?.role !== 'owner') return error(route, 403, '42501', 'forbidden');
      if (name === 'gym_pay_options_get') {
        if (behaviourR.payFails) return error(route, 500, 'XX000', 'boom');
        return json(route, 200, mock.payOptions);
      }
      if (name === 'gym_pay_options_set') {
        if (behaviourR.payFails) return error(route, 500, 'XX000', 'boom');
        if (behaviourR.payError) return json(route, 200, { ok: false, error: behaviourR.payError });
        mock.payOptions = {
          instapay: (record.p_instapay as string | null) ?? null,
          wallet: (record.p_wallet as string | null) ?? null,
          note: (record.p_note as string | null) ?? null,
          renew_enabled: record.p_renew_enabled === true,
          freeze_enabled: record.p_freeze_enabled === true,
          updated_at: new Date().toISOString(),
        };
        return json(route, 200, { ok: true });
      }
      if (behaviourR.fails && name !== 'member_requests_open_count') return error(route, 500, 'XX000', 'boom');
      const rows = mock.memberRequests.filter((r) => r.gym_id === gymId);
      const isOpen = (r: FakeMemberRequest): boolean => !r.closed_at && r.status !== 'closed';
      if (name === 'member_requests_open_count') return json(route, 200, rows.filter(isOpen).length);
      const wantOpen = record.p_filter !== 'closed';
      const before = typeof record.p_before === 'string' ? Date.parse(record.p_before) : Number.MAX_SAFE_INTEGER;
      const older = rows.filter((r) => (wantOpen ? isOpen(r) : !isOpen(r)) && Date.parse(r.created_at) < before).sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at));
      const shown = older.slice(0, 20);
      return json(route, 200, { items: shown.map((r) => withoutGym(r)), more: older.length > shown.length });
    }
    if (path === '/rest/v1/rpc/gym_alert_seen') {
      mock.rpcs.push({ name: 'gym_alert_seen', body: record });
      const gymId = String(record.p_gym_id);
      if (!can(gymId, 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      if (behaviour.markSeenFails) return error(route, 500, 'XX000', 'boom');
      let changed = 0;
      for (const a of mock.alerts) {
        if (a.gym_id === gymId && !a.seen && (record.p_ids as number[]).includes(a.id)) {
          a.seen = true;
          changed++;
        }
      }
      return json(route, 200, changed);
    }
    // Migration 0043: Web Push subscriptions. The fake keeps the endpoint to prove what was sent; tests never see it on screen.
    if (path === '/rest/v1/rpc/push_subscribe') {
      mock.rpcs.push({ name: 'push_subscribe', body: record });
      const gymId = String(record.p_gym_id);
      if (!can(gymId, 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      if (behaviour.pushSubscribeFails) return error(route, 500, 'XX000', 'boom');
      mock.pushSubs = mock.pushSubs.filter((x) => !(x.gym_id === gymId && x.endpoint === record.p_endpoint));
      // Re-subscribing keeps the switch; a new row starts with it on.
      const kept = mock.pushSubs.find((x) => x.endpoint === record.p_endpoint)?.weekly;
      mock.pushSubs.push({ gym_id: gymId, endpoint: String(record.p_endpoint), lang: String(record.p_lang), weekly: kept ?? true });
      return json(route, 200, null);
    }
    // Migration 0047: the weekly summary and its per-phone switch.
    if (path === '/rest/v1/rpc/weekly_summary_latest') {
      mock.rpcs.push({ name: 'weekly_summary_latest', body: record });
      if (options.weeklySummaryBehaviour?.missing) return error(route, 404, 'PGRST202', 'Could not find the function');
      if (!can(String(record.p_gym), 'desk_reports')) return error(route, 403, '42501', 'forbidden');
      if (options.weeklySummaryBehaviour?.fails) return error(route, 500, 'XX000', 'boom');
      return json(route, 200, options.weeklySummary ?? null);
    }
    if (path === '/rest/v1/rpc/push_set_weekly') {
      mock.rpcs.push({ name: 'push_set_weekly', body: record });
      if (behaviour.pushSetWeeklyFails) return error(route, 500, 'XX000', 'boom');
      for (const x of mock.pushSubs) if (x.endpoint === record.p_endpoint) x.weekly = record.p_on === true;
      return json(route, 200, null);
    }
    if (path === '/rest/v1/push_subscriptions' && method === 'GET') {
      const endpoint = /^eq\.(.*)$/.exec(url.searchParams.get('endpoint') ?? '')?.[1];
      const known = mock.pushSubs.find((x) => x.endpoint === endpoint);
      if (known) return json(route, 200, [{ weekly: known.weekly ?? true }]);
      return json(route, 200, endpoint !== undefined && seededWeekly !== undefined ? [{ weekly: seededWeekly }] : []);
    }
    if (path === '/rest/v1/rpc/push_unsubscribe') {
      mock.rpcs.push({ name: 'push_unsubscribe', body: record });
      if (behaviour.pushUnsubscribeFails) return error(route, 500, 'XX000', 'boom');
      mock.pushSubs = mock.pushSubs.filter((x) => x.endpoint !== record.p_endpoint);
      return json(route, 200, null);
    }
    if (path === '/rest/v1/rpc/desk_held_txs') {
      mock.rpcs.push({ name: 'desk_held_txs', body: record });
      if (mine(String(record.p_gym_id))?.role !== 'owner') return error(route, 403, '42501', 'not allowed');
      return json(route, 200, mock.held.filter((h) => h.gym_id === record.p_gym_id).map((h) => withoutGym(h)));
    }
    if (path === '/rest/v1/rpc/desk_held_decide') {
      mock.rpcs.push({ name: 'desk_held_decide', body: record });
      const tx = mock.held.find((h) => h.tx_id === record.p_tx_id);
      if (!tx || mine(tx.gym_id)?.role !== 'owner') return error(route, 403, '42501', 'not allowed');
      if (behaviour.decideFailsAt !== undefined && mock.decisions.length >= behaviour.decideFailsAt) return error(route, 500, 'XX000', 'boom');
      mock.decisions.push({ txId: tx.tx_id, accept: record.p_accept === true });
      mock.held.splice(mock.held.indexOf(tx), 1);
      return json(route, 200, record.p_accept === true ? 'applied' : 'rejected');
    }
    // ---- Migration 0034: review sign-in (the code is made once and never recorded here) ----
    if (path === '/rest/v1/rpc/review_sign_in_status') return json(route, 200, options.review ?? null);
    if (path === '/rest/v1/rpc/admin_rotate_review_code') {
      mock.rpcs.push({ name: 'admin_rotate_review_code', body: record });
      return json(route, 200, 'E2ECODE2345');
    }
    if (path === '/rest/v1/rpc/admin_disable_review_code') {
      mock.rpcs.push({ name: 'admin_disable_review_code', body: record });
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    // ---- Migration 0031: the activity log (owner read only) ----
    if (path === '/rest/v1/gym_activity') {
      if (options.noActivity) return error(route, 404, 'PGRST205', "Could not find the table 'public.gym_activity' in the schema cache");
      if (method !== 'GET') return error(route, 403, '42501', 'permission denied for table gym_activity');
      const gymId = wanted(url, 'gym_id');
      if (mine(gymId)?.role !== 'owner') return json(route, 200, []);
      let rows = mock.activity.filter((r) => r.gym_id === gymId);
      const actor = wanted(url, 'actor_membership_id');
      if (actor) rows = rows.filter((r) => r.actor_membership_id === actor);
      const target = wanted(url, 'target_membership_id');
      if (target) rows = rows.filter((r) => r.target_membership_id === target);
      const kinds = /^in\.\((.*)\)$/.exec(url.searchParams.get('kind') ?? '')?.[1];
      if (kinds) rows = rows.filter((r) => kinds.split(',').includes(r.kind));
      for (const filter of url.searchParams.getAll('at')) {
        const [, op, value] = /^(gte|lte)\.(.*)$/.exec(filter) ?? [];
        if (op === 'gte') rows = rows.filter((r) => Date.parse(r.at) >= Date.parse(value ?? ''));
        if (op === 'lte') rows = rows.filter((r) => Date.parse(r.at) <= Date.parse(value ?? ''));
      }
      // The keyset filter: or=(at.lt.T,and(at.eq.T,id.lt.N)).
      const keyset = /^\(at\.lt\.(.+),and\(at\.eq\.(.+),id\.lt\.(\d+)\)\)$/.exec(url.searchParams.get('or') ?? '');
      if (keyset) {
        const at = Date.parse(keyset[1] ?? '');
        const id = Number(keyset[3]);
        rows = rows.filter((r) => Date.parse(r.at) < at || (Date.parse(r.at) === at && r.id < id));
      }
      rows = [...rows].sort((a, b) => Date.parse(b.at) - Date.parse(a.at) || b.id - a.id);
      const limit = Number(url.searchParams.get('limit') ?? rows.length);
      return json(route, 200, rows.slice(0, limit).map((r) => Object.fromEntries(Object.entries(r).filter(([key]) => key !== 'gym_id'))));
    }
    // ---- D4: plan templates (0019) ----
    if (path === '/rest/v1/plan_templates') {
      if (options.noTemplates) return error(route, 404, 'PGRST205', "Could not find the table 'public.plan_templates' in the schema cache");
      const isManager = (gymId: string) => can(gymId, 'templates_exercises');
      const id = wanted(url, 'id');
      if (method === 'GET') {
        const gymId = wanted(url, 'gym_id');
        const canRead = (g: string) => can(g, 'templates_exercises') || can(g, 'members_plans');
        return json(route, 200, mock.templates.filter((t) => t.gym_id === gymId && canRead(gymId)).map((t) => ({ id: t.id, name: t.name, body: t.body, version: t.version, updated_at: t.updated_at })));
      }
      if (method === 'POST') {
        if (!isManager(String(record.gym_id))) return error(route, 403, '42501', 'new row violates row-level security policy');
        if (Object.keys(record).some((k) => !['gym_id', 'name', 'body'].includes(k))) return error(route, 403, '42501', 'permission denied for table plan_templates');
        if (mock.templates.filter((t) => t.gym_id === record.gym_id).length >= 50) return error(route, 400, '23514', 'too_many_templates_in_gym');
        const row: FakeTemplate = { id: uid(++idCounter), gym_id: String(record.gym_id), name: record.name as FakeTemplate['name'], body: stripCoachFields(record.body), version: 1, updated_at: new Date().toISOString() };
        mock.templates.push(row);
        return json(route, 201, { id: row.id, name: row.name, body: row.body, version: row.version, updated_at: row.updated_at });
      }
      const row = mock.templates.find((t) => t.id === id && isManager(t.gym_id));
      if (method === 'PATCH') {
        if (!row) return json(route, 200, []);
        if (record.name) row.name = record.name as FakeTemplate['name'];
        if (record.body) {
          row.body = stripCoachFields(record.body);
          row.version++;
        }
        return json(route, 200, [{ id: row.id, version: row.version }]);
      }
      if (method === 'DELETE') {
        if (!row) return json(route, 200, []);
        mock.templates.splice(mock.templates.indexOf(row), 1);
        for (const p of Object.values(mock.plans)) if (p.template_id === row.id) p.template_id = null;
        return json(route, 200, [{ id: row.id }]);
      }
    }
    if (path === '/rest/v1/rpc/apply_plan_template') {
      mock.rpcs.push({ name: 'apply_plan_template', body: record });
      const target = mock.members.find((m) => m.id === record.p_membership_id);
      const tpl = mock.templates.find((t) => t.id === record.p_template_id);
      const me = gyms.find((g) => g.id === target?.gym_id);
      if (!target || !tpl || !me || tpl.gym_id !== target.gym_id || !canFor('members_plans', target)) return error(route, 403, '42501', 'forbidden');
      const current = mock.plans[target.id];
      if ((current?.version ?? 0) !== record.p_base_version) return error(route, 400, 'P0001', 'plan_changed');
      const version = (current?.version ?? 0) + 1;
      mock.plans[target.id] = { body: tpl.body, version, updated_by: M.owner, updated_at: new Date().toISOString(), template_id: tpl.id, template_version: tpl.version };
      return json(route, 200, { version, updated_by: M.owner, updated_at: mock.plans[target.id]?.updated_at, template_id: tpl.id, template_version: tpl.version });
    }
    // ---- D3: plans (0007) ----
    if (path === '/rest/v1/plans' && method === 'GET') {
      if (behaviour.plansFail) return json(route, 500, { code: 'XX000', message: 'boom' });
      const select = url.searchParams.get('select') ?? '';
      if (options.noTemplates && select.includes('template_')) return error(route, 400, '42703', 'column plans.template_id does not exist');
      const byTemplate = wanted(url, 'template_id');
      if (byTemplate) {
        return json(route, 200, Object.entries(mock.plans).filter(([id, p]) => p.template_id === byTemplate && canFor('members_view', mock.members.find((m) => m.id === id))).map(([id, p]) => ({ membership_id: id, version: p.version, body: p.body })));
      }
      const one = wanted(url, 'membership_id');
      const inList = /^in\.\((.*)\)$/.exec(url.searchParams.get('membership_id') ?? '');
      const ids = inList ? (inList[1] ?? '').split(',').map((w) => w.replace(/^"|"$/g, '')) : [one];
      const rows = ids.flatMap((id) => {
        const p = mock.plans[id];
        const owner = mock.members.find((m) => m.id === id);
        return p && canFor('members_view', owner) ? [{ membership_id: id, ...p }] : [];
      });
      // The Exercises tab reads only the day lists (select=days:body->days).
      if (select.includes('days:body->days')) return json(route, 200, rows.map((r) => ({ days: (r.body as { days?: unknown } | null)?.days ?? null })));
      return json(route, 200, rows);
    }
    if (path === '/rest/v1/rpc/save_plan') {
      mock.rpcs.push({ name: 'save_plan', body: record });
      const target = mock.members.find((m) => m.id === record.p_membership_id);
      const me = gyms.find((g) => g.id === target?.gym_id);
      // can_for('members_plans'): owners anyone, captains the trainees they may see.
      if (!target || !me || !canFor('members_plans', target) || behaviour.savePlan === 'forbidden') return error(route, 403, '42501', 'forbidden');
      if (behaviour.savePlan === 'server_error') return error(route, 500, 'XX000', 'boom');
      const body = record.p_body as { days?: unknown[] } | undefined;
      if (behaviour.savePlan === 'invalid' || !Array.isArray(body?.days) || body.days.length === 0) return error(route, 400, '22023', 'invalid_plan: bad day count');
      const current = mock.plans[target.id];
      const version = (current?.version ?? 0) + 1;
      // Like the real save_plan: the template link (0019) is kept.
      mock.plans[target.id] = { body, version, updated_by: M.owner, updated_at: new Date().toISOString(), template_id: current?.template_id ?? null, template_version: current?.template_version ?? null };
      return json(route, 200, { version, updated_by: M.owner, updated_at: mock.plans[target.id]?.updated_at });
    }
    // ---- D2: exercise media (0013, 0015, 0017) ----
    const isManager = (gymId: string) => can(gymId, 'templates_exercises');
    // ---- 0032: gym sections, gym exercises, placement of library exercises ----
    if (path === '/rest/v1/gym_exercise_sections' || path === '/rest/v1/gym_exercises' || path === '/rest/v1/gym_exercise_placement') {
      const table = path.replace('/rest/v1/', '') as 'gym_exercise_sections' | 'gym_exercises' | 'gym_exercise_placement';
      const store = { gym_exercise_sections: mock.gx.sections, gym_exercises: mock.gx.exercises, gym_exercise_placement: mock.gx.placements }[table] as unknown as Record<string, unknown>[];
      if (behaviour.gymSectionsFail) return json(route, 500, { code: 'XX000', message: 'boom' });
      const matches = (r: Record<string, unknown>): boolean => {
        for (const [col, raw] of url.searchParams) {
          if (['select', 'order', 'limit', 'offset', 'columns'].includes(col)) continue;
          if (raw === 'is.null') {
            if (r[col] !== null) return false;
          } else if (raw.startsWith('eq.')) {
            if (String(r[col]) !== raw.slice(3)) return false;
          } else return false;
        }
        return true;
      };
      const gymOf = (r: Record<string, unknown>) => String(r.gym_id);
      const forbidden = () => error(route, 403, '42501', `new row violates row-level security policy for table "${table}"`);
      const wantsRows = url.searchParams.has('select');
      const columns = (url.searchParams.get('select') ?? '').split(',').map((c) => c.trim()).filter(Boolean);
      const shape = (r: Record<string, unknown>) => Object.fromEntries(columns.map((c) => [c, r[c]]));
      if (method === 'GET') {
        // Everyone who is in the gym reads; a person outside it sees nothing.
        const rows = store.filter(matches).filter((r) => !!mine(gymOf(r)));
        const order = url.searchParams.get('order');
        if (order) rows.sort((a, b) => Number(a[order] ?? 0) - Number(b[order] ?? 0));
        return json(route, 200, rows.map(shape));
      }
      if (method === 'POST') {
        const gymId = String(record.gym_id);
        if (!isManager(gymId)) return forbidden();
        const dup = (): boolean => store.some((r) => gymOf(r) === gymId && (table === 'gym_exercise_placement' ? r.exercise_id === record.exercise_id : table === 'gym_exercises' && r.id === record.id));
        if (dup()) return error(route, 409, '23505', `duplicate key value violates unique constraint "${table}_pkey"`);
        const names = [record.name_ar, record.name_en].filter((v): v is string => typeof v === 'string');
        if (table !== 'gym_exercise_placement' && (names.some((n) => Array.from(n).length > 40 || n !== n.trim()) || names.every((n) => n === ''))) return error(route, 400, '23514', `new row for relation "${table}" violates check constraint "${table}_name_check"`);
        if (table === 'gym_exercise_sections') {
          const parent = record.parent_id == null ? undefined : mock.gx.sections.find((s) => s.id === record.parent_id);
          if (record.parent_id != null && (!parent || parent.gym_id !== gymId)) return error(route, 400, '22023', 'section_other_gym');
          if (parent?.parent_id) return error(route, 400, '22023', 'section_too_deep');
          if (mock.gx.sections.filter((s) => s.gym_id === gymId).length >= 50) return error(route, 400, '23514', 'too_many_sections');
          const row: FakeGymSection = { id: `00000000-0000-4000-8000-${String(++idCounter).padStart(12, '0')}`, gym_id: gymId, parent_id: (record.parent_id as string | null) ?? null, name_ar: String(record.name_ar), name_en: String(record.name_en), position: Number(record.position) };
          mock.gx.sections.push(row);
        } else if (table === 'gym_exercises') {
          if (!/^gx_[a-z0-9]{6,20}$/.test(String(record.id))) return error(route, 400, '23514', 'new row violates check constraint "gym_exercises_id_check"');
          if (!mock.gx.sections.some((s) => s.id === record.section_id && s.gym_id === gymId)) return error(route, 400, '22023', 'section_other_gym');
          mock.gx.exercises.push({ ...(record as unknown as FakeGymExercise), archived_at: null });
        } else {
          if (record.section_id != null && !mock.gx.sections.some((s) => s.id === record.section_id && s.gym_id === gymId)) return error(route, 400, '22023', 'section_other_gym');
          if (/^gx_/.test(String(record.exercise_id))) return error(route, 400, '23514', 'new row violates check constraint "gym_exercise_placement_exercise_id_check"');
          mock.gx.placements.push({ gym_id: gymId, exercise_id: String(record.exercise_id), section_id: (record.section_id as string | null) ?? null, hidden: record.hidden === true });
        }
        return route.fulfill({ status: 201, headers: { 'access-control-allow-origin': '*' } });
      }
      if (method === 'PATCH') {
        const rows = store.filter(matches).filter((r) => isManager(gymOf(r)));
        for (const r of rows) {
          if (table === 'gym_exercises' && record.archived_at !== undefined) r.archived_at = new Date().toISOString();
          else Object.assign(r, record);
        }
        return wantsRows ? json(route, 200, rows.map(shape)) : route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
      }
      if (method === 'DELETE') {
        const rows = store.filter(matches).filter((r) => isManager(gymOf(r)));
        if (table === 'gym_exercise_sections') {
          for (const r of rows) {
            // Archived exercises do not count, and go with the section (0033).
            const used = mock.gx.sections.some((s) => s.parent_id === r.id) || mock.gx.exercises.some((x) => x.section_id === r.id && x.archived_at === null) || mock.gx.placements.some((p) => p.section_id === r.id);
            if (used) return error(route, 409, '23503', 'update or delete on table "gym_exercise_sections" violates foreign key constraint');
          }
          for (const r of rows) {
            for (const x of mock.gx.exercises.filter((e) => e.section_id === r.id)) mock.gx.exercises.splice(mock.gx.exercises.indexOf(x), 1);
          }
        }
        for (const r of rows) store.splice(store.indexOf(r), 1);
        return wantsRows ? json(route, 200, rows.map(shape)) : route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
      }
    }
    if (path === '/rest/v1/exercise_images' && method === 'GET') {
      const ov = /^ov\.\{(.*)\}$/.exec(url.searchParams.get('keywords') ?? '');
      const cs = /^cs\.\{(.*)\}$/.exec(url.searchParams.get('keywords') ?? '');
      const inList = /^in\.\((.*)\)$/.exec(url.searchParams.get('public_id') ?? '');
      let rows = catalog;
      if (ov) {
        const words = (ov[1] ?? '').split(',').map((w) => w.replace(/^"|"$/g, ''));
        rows = rows.filter((r) => Array.isArray(r.keywords) && (r.keywords as string[]).some((k) => words.includes(k)));
      }
      if (cs) {
        const words = (cs[1] ?? '').split(',').map((w) => w.replace(/^"|"$/g, ''));
        rows = rows.filter((r) => Array.isArray(r.keywords) && words.every((w) => (r.keywords as string[]).includes(w)));
      }
      if (inList) {
        const ids = (inList[1] ?? '').split(',').map((w) => w.replace(/^"|"$/g, ''));
        rows = rows.filter((r) => ids.includes(String(r.public_id)));
      }
      // Whatever columns are asked for (PostgREST's `select`).
      const asked = (url.searchParams.get('select') ?? '').split(',').map((c) => c.trim()).filter((c) => c !== '');
      return json(route, 200, rows.map((r) => Object.fromEntries(asked.map((c) => [c, r[c]]))));
    }
    if (path === '/rest/v1/gym_exercise_images' && method === 'GET') {
      if (behaviour.mediaFails) return json(route, 500, { code: 'XX000', message: 'boom' });
      const gymId = wanted(url, 'gym_id');
      return json(route, 200, mock.pictures.filter((r) => r.gym_id === gymId).sort((a, b) => a.exercise_id.localeCompare(b.exercise_id) || a.position - b.position).map((r) => ({ exercise_id: r.exercise_id, public_id: r.public_id, position: r.position })));
    }
    if (path === '/rest/v1/rpc/set_gym_exercise_pictures') {
      mock.rpcs.push({ name: 'set_gym_exercise_pictures', body: record });
      if (behaviour.savePictures === 'forbidden' || !isManager(String(record.p_gym_id))) return error(route, 403, '42501', 'forbidden');
      if (behaviour.savePictures === 'too_many_pictures_in_gym') return error(route, 400, '23514', 'too_many_pictures_in_gym');
      if (behaviour.savePictures === 'reload_needed') return error(route, 400, '22023', 'reload_needed');
      const ids = record.p_public_ids as string[];
      const gymId = String(record.p_gym_id);
      // A library id must be in the library; a shelf id on this gym's own shelf (the composite foreign keys).
      const known = (id: string) => catalog.some((c) => c.public_id === id) || mock.shelf.some((r) => r.gym_id === gymId && `gym-pictures/${r.id}` === id);
      if (ids.some((id) => !known(id))) return error(route, 409, '23503', 'insert or update on table "gym_exercise_images" violates foreign key constraint');
      const exerciseId = String(record.p_exercise_id);
      for (let i = mock.pictures.length - 1; i >= 0; i--) {
        const r = mock.pictures[i];
        if (r && r.gym_id === gymId && r.exercise_id === exerciseId) mock.pictures.splice(i, 1);
      }
      ids.forEach((id, i) => mock.pictures.push({ gym_id: gymId, exercise_id: exerciseId, public_id: id, position: i + 1 }));
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    if (path === '/rest/v1/rpc/list_gym_pictures') {
      mock.rpcs.push({ name: 'list_gym_pictures', body: record });
      const gymId = String(record.p_gym_id);
      if (behaviour.pictureFunction.list === 'fails') return error(route, 500, 'XX000', 'boom');
      if (behaviour.pictureFunction.list === 'forbidden' || !isManager(gymId)) return error(route, 403, '42501', 'forbidden');
      const rows = mock.shelf.filter((r) => r.gym_id === gymId).sort((a, b) => b.created_at.localeCompare(a.created_at));
      return json(route, 200, rows.map((r) => ({
        id: r.id,
        public_id: `gym-pictures/${r.id}`,
        width: r.width ?? 1200,
        height: r.height ?? 800,
        bytes: r.bytes ?? 150_000,
        created_at: r.created_at,
        used_by: new Set(mock.pictures.filter((p) => p.gym_id === gymId && p.public_id === `gym-pictures/${r.id}`).map((p) => p.exercise_id)).size,
      })));
    }
    if (path === '/functions/v1/gym_pictures/upload') {
      // multipart/form-data: the text of the body is enough to read the two fields (never kept).
      const text = route.request().postDataBuffer()?.toString('latin1') ?? '';
      const gymId = /name="gym_id"\r\n\r\n([^\r]*)/.exec(text)?.[1] ?? '';
      const fileType = /name="file"; filename="[^"]*"\r\nContent-Type: ([^\r]*)/.exec(text)?.[1] ?? '';
      mock.shelfUploads.push({ gym_id: gymId, fileType, size: route.request().postDataBuffer()?.length ?? 0 });
      if (behaviour.pictureFunction.delayMs) await new Promise((resolve) => setTimeout(resolve, behaviour.pictureFunction.delayMs));
      const answer = behaviour.pictureFunction.upload ?? 'ok';
      const refusals = { bad_request: 400, forbidden: 403, shelf_full: 409, too_many_uploads: 429, too_large: 413, unsupported_type: 415, upload_failed: 502, uploads_off: 503 } as const;
      if (answer === 'unreachable') return route.abort('failed');
      if (answer !== 'ok') return json(route, refusals[answer], { error: answer });
      if (!isManager(gymId)) return json(route, 403, { error: 'forbidden' });
      const id = randomUUID();
      mock.shelf.push({ id, gym_id: gymId, created_at: new Date().toISOString(), width: 1200, height: 800, bytes: 90_000 });
      return json(route, 200, { id, public_id: `gym-pictures/${id}`, width: 1200, height: 800 });
    }
    if (path === '/functions/v1/gym_pictures/delete') {
      const row = mock.shelf.find((r) => r.id === record.id);
      const answer = behaviour.pictureFunction.delete ?? 'ok';
      if (answer === 'forbidden' || (row && !isManager(row.gym_id))) return json(route, 403, { error: 'forbidden' });
      if (answer === 'not_found' || !row) return json(route, 404, { error: 'not_found' });
      mock.shelf.splice(mock.shelf.indexOf(row), 1);
      // The foreign key cascades into every exercise's list.
      for (let i = mock.pictures.length - 1; i >= 0; i--) if (mock.pictures[i]?.public_id === `gym-pictures/${row.id}`) mock.pictures.splice(i, 1);
      return json(route, 200, { ok: true });
    }
    if (path === '/rest/v1/gym_exercise_steps' && method === 'GET') {
      if (behaviour.mediaFails) return json(route, 500, { code: 'XX000', message: 'boom' });
      const gymId = wanted(url, 'gym_id');
      const exerciseId = url.searchParams.has('exercise_id') ? wanted(url, 'exercise_id') : null;
      const rows = mock.steps.filter((r) => r.gym_id === gymId && (exerciseId === null || r.exercise_id === exerciseId)).sort((a, b) => a.position - b.position);
      // The badge read asks for exercise_id only; the page asks for the texts.
      const select = url.searchParams.get('select') ?? '';
      return json(route, 200, select === 'exercise_id' ? rows.map((r) => ({ exercise_id: r.exercise_id })) : rows.map((r) => ({ position: r.position, text_ar: r.text_ar, text_en: r.text_en })));
    }
    if (path === '/rest/v1/rpc/set_gym_exercise_steps') {
      mock.rpcs.push({ name: 'set_gym_exercise_steps', body: record });
      if (behaviour.saveSteps === 'forbidden' || !isManager(String(record.p_gym_id))) return error(route, 403, '42501', 'forbidden');
      if (behaviour.saveSteps === 'too_many_steps_in_gym') return error(route, 400, '23514', 'too_many_steps_in_gym');
      const list = record.p_steps as { ar?: string; en?: string }[];
      if (!Array.isArray(list) || list.length > 8) return error(route, 400, '23514', 'too_many_steps');
      const gymId = String(record.p_gym_id);
      const exerciseId = String(record.p_exercise_id);
      for (let i = mock.steps.length - 1; i >= 0; i--) {
        const r = mock.steps[i];
        if (r && r.gym_id === gymId && r.exercise_id === exerciseId) mock.steps.splice(i, 1);
      }
      list.forEach((st, i) => mock.steps.push({ gym_id: gymId, exercise_id: exerciseId, position: i + 1, text_ar: st.ar ?? '', text_en: st.en ?? '' }));
      return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
    }
    if (path === '/rest/v1/gym_exercise_videos') {
      const gymId = wanted(url, 'gym_id');
      const exerciseId = wanted(url, 'exercise_id');
      if (method === 'GET') {
        if (behaviour.mediaFails) return json(route, 500, { code: 'XX000', message: 'boom' });
        return json(route, 200, mock.videos.filter((r) => r.gym_id === gymId).map((r) => ({ exercise_id: r.exercise_id, video_id: r.video_id, start_seconds: r.start_seconds, end_seconds: r.end_seconds })));
      }
      if (behaviour.saveVideo === 'forbidden') return error(route, 403, '42501', 'new row violates row-level security policy');
      if (method === 'POST') {
        if (!isManager(String(record.gym_id))) return error(route, 403, '42501', 'new row violates row-level security policy');
        if (mock.videos.some((v) => v.gym_id === record.gym_id && v.exercise_id === record.exercise_id)) return error(route, 409, '23505', 'duplicate key value violates unique constraint "gym_exercise_videos_one_per_exercise"');
        mock.videos.push({ gym_id: String(record.gym_id), exercise_id: String(record.exercise_id), video_id: String(record.video_id), start_seconds: (record.start_seconds as number | null) ?? null, end_seconds: (record.end_seconds as number | null) ?? null });
        return route.fulfill({ status: 201, headers: { 'access-control-allow-origin': '*' } });
      }
      if (method === 'PATCH') {
        // Only the columns 0017 lets anyone update.
        if (Object.keys(record).some((k) => !['video_id', 'start_seconds', 'end_seconds'].includes(k))) return error(route, 403, '42501', 'permission denied for table gym_exercise_videos');
        const row = mock.videos.find((v) => v.gym_id === gymId && v.exercise_id === exerciseId);
        if (!row) return json(route, 200, []);
        Object.assign(row, record);
        return json(route, 200, [{ exercise_id: row.exercise_id }]);
      }
      if (method === 'DELETE') {
        const i = mock.videos.findIndex((v) => v.gym_id === gymId && v.exercise_id === exerciseId);
        if (i >= 0) mock.videos.splice(i, 1);
        return route.fulfill({ status: 204, headers: { 'access-control-allow-origin': '*' } });
      }
    }
    // ---- D5: progress views (0012) and gym settings (0005, 0008) ----
    if (path.startsWith('/rest/v1/member_') && method === 'GET') {
      if (behaviour.progressFails) return json(route, 500, { code: 'XX000', message: 'boom' });
      // RLS of the views: active members only; a captain sees trainees only.
      const visible = (id: string) => {
        const m = mock.members.find((x) => x.id === id);
        const me = gyms.find((g) => g.id === m?.gym_id);
        return !!m && !!me && m.status === 'active' && canFor('members_view', m);
      };
      const one = wanted(url, 'membership_id');
      const gymId = wanted(url, 'gym_id');
      const ids = one ? [one] : mock.members.filter((m) => m.gym_id === gymId).map((m) => m.id);
      const rows = ids.filter(visible).flatMap((id) => {
        const p = options.progress?.[id] ?? {};
        switch (path) {
          case '/rest/v1/member_progress_summary': {
            const base = { membership_id: id, level: 'beginner', best_level: 'beginner', streak_weeks: 0, comeback: false, weeks_to_next: 4, workouts_total: 0, first_workout_at: null, last_workout_at: null };
            return [{ ...base, ...p.summary }];
          }
          case '/rest/v1/member_weekly_attendance':
            // The dashboard no longer reads it (weeks are derived from the workouts).
            return [];
          case '/rest/v1/member_session_stats': {
            // finished_at=gte.<iso>, order by finished_at desc, limit n (as the dashboard asks).
            const since = /^gte\.(.+)$/.exec(url.searchParams.get('finished_at') ?? '')?.[1];
            const from = since ? new Date(since).getTime() : Number.NEGATIVE_INFINITY;
            const limit = Number(url.searchParams.get('limit') ?? '1000');
            return (p.sessions ?? [])
              .filter((r) => new Date(String(r.finished_at)).getTime() >= from)
              .sort((a, b) => new Date(String(b.finished_at)).getTime() - new Date(String(a.finished_at)).getTime())
              .slice(0, limit);
          }
          case '/rest/v1/member_exercise_progress': {
            // The view always has the cardio columns (migration 0067).
            const points: Record<string, unknown>[] = (p.points ?? []).map((r) => ({ cardio_secs: null, cardio_meters: null, is_cardio: false, ...r }));
            // The plan editor asks for the newest first, with a limit.
            if (url.searchParams.get('order') !== 'finished_at.desc') return points;
            return [...points]
              .sort((a, b) => new Date(String(b.finished_at)).getTime() - new Date(String(a.finished_at)).getTime())
              .slice(0, Number(url.searchParams.get('limit') ?? '1000'));
          }
          default:
            return [];
        }
      });
      return json(route, 200, rows);
    }
    if (path === '/rest/v1/gyms' && method === 'PATCH') {
      const id = wanted(url, 'id');
      const row = mock.gymRows[id];
      if (!row || !gyms.some((g) => g.id === id)) return json(route, 200, []);
      if (Object.keys(record).some((k) => !['name', 'logo_path', 'history_after_end', 'brand_color'].includes(k))) return error(route, 403, '42501', 'permission denied for table gyms');
      if (typeof record.name === 'string' && (record.name.length < 1 || Array.from(record.name).length > 60 || record.name !== record.name.trim())) return error(route, 400, '23514', 'new row for relation "gyms" violates check constraint "gyms_name_check"');
      // Migration 0021: '#rrggbb' in lower case, channels at least 40 apart, or null; owners only.
      if ('brand_color' in record) {
        if (gyms.find((g) => g.id === id)?.role !== 'owner') return json(route, 200, []);
        const c = record.brand_color;
        const rgb = typeof c === 'string' && /^#[0-9a-f]{6}$/.test(c) ? [1, 3, 5].map((i) => parseInt(c.slice(i, i + 2), 16)) : null;
        if (c !== null && (!rgb || Math.max(...rgb) - Math.min(...rgb) < 40)) return error(route, 400, '23514', 'new row for relation "gyms" violates check constraint "gyms_brand_color_ok"');
      }
      Object.assign(row, record);
      return json(route, 200, [{ id }]);
    }
    if (path.startsWith('/storage/v1/object/gym-logos/') && (method === 'POST' || method === 'PUT')) {
      const objectPath = path.replace('/storage/v1/object/gym-logos/', '');
      // supabase-js sends a Blob as multipart/form-data: the file part carries the bytes and its type.
      let bytes = route.request().postDataBuffer() ?? Buffer.alloc(0);
      let type = route.request().headers()['content-type'] ?? '';
      const boundary = /boundary=(.+)$/.exec(type)?.[1];
      if (boundary) {
        const marker = Buffer.from(`--${boundary}`);
        let start = 0;
        for (;;) {
          const at = bytes.indexOf(marker, start);
          if (at < 0) break;
          const next = bytes.indexOf(marker, at + marker.length);
          const part = bytes.subarray(at + marker.length, next < 0 ? bytes.length : next);
          const split = part.indexOf('\r\n\r\n');
          const headers = part.subarray(0, Math.max(0, split)).toString('latin1');
          const partType = /content-type:\s*([^\r\n]+)/i.exec(headers)?.[1];
          if (partType && split >= 0 && next >= 0) {
            type = partType.trim();
            bytes = part.subarray(split + 4, part.length - 2);
            break;
          }
          start = at + marker.length;
        }
      }
      if (!/^[0-9a-f-]{36}\/logo\.(png|jpe?g)$/.test(objectPath) || !gyms.some((g) => objectPath.startsWith(`${g.id}/`))) return json(route, 403, { statusCode: '403', error: 'Unauthorized', message: 'new row violates row-level security policy' });
      if (bytes.length > 524_288) return json(route, 413, { statusCode: '413', error: 'Payload too large', message: 'The object exceeded the maximum allowed size' });
      mock.uploads.push({ path: objectPath, contentType: type, size: bytes.length, head: [...bytes.subarray(0, 8)] });
      uploaded.set(objectPath, bytes);
      return json(route, 200, { Key: `gym-logos/${objectPath}`, Id: uid(++idCounter) });
    }
    if (path === '/storage/v1/object/gym-logos' && method === 'DELETE') {
      for (const pref of (record.prefixes as string[] | undefined) ?? []) {
        mock.removed.push(pref);
        uploaded.delete(pref);
      }
      return json(route, 200, []);
    }
    if (path.startsWith('/storage/v1/object/') && method === 'GET') {
      const objectPath = path.replace(/^\/storage\/v1\/object\/(authenticated\/)?gym-logos\//, '');
      const mine = uploaded.get(objectPath);
      if (mine) {
        mock.storage.push(path.replace('/storage/v1/object/', ''));
        return route.fulfill({ status: 200, contentType: objectPath.endsWith('png') ? 'image/png' : 'image/jpeg', headers: { 'access-control-allow-origin': '*' }, body: mine });
      }
    }
    if (path.startsWith('/storage/v1/object/') && method === 'GET') {
      mock.storage.push(path.replace('/storage/v1/object/', ''));
      if (behaviour.logoFile === 'missing') return json(route, 404, { statusCode: '404', error: 'not_found', message: 'Object not found' });
      return route.fulfill({ status: 200, contentType: 'image/png', headers: { 'access-control-allow-origin': '*' }, body: LOGO_PNG });
    }
    return json(route, 404, { code: 'PGRST205', message: `not mocked: ${method} ${path}` });
  });
  return mock;
}

/** Puts a stored session in the browser before the page loads (as supabase-js keeps it). */
export async function signedInBefore(page: Page, anonymous = false): Promise<void> {
  const key = `sb-abcdefghijklmnopqrst-auth-token`;
  const value = JSON.stringify(fakeSession(EMAIL, anonymous));
  await page.addInitScript(([k, v]) => {
    window.localStorage.setItem(k, v);
  }, [key, value] as const);
}

/** Language and theme for a test, as the dashboard stores them. */
export async function prefs(page: Page, lang: 'en' | 'ar', theme: 'light' | 'dark'): Promise<void> {
  await page.addInitScript((v) => {
    window.localStorage.setItem('azm.dashboard.prefs.v1', v);
  }, JSON.stringify({ lang, theme }));
}

export const test = base;
export { expect };
