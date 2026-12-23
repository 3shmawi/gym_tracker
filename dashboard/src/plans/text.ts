import type { Failure } from '../core/failure';
import { numberLocale, type I18n, type MessageKey } from '../i18n';
import type { Change, TargetField } from './diff';
import type { CardioTarget, PlanName } from './model';
import type { EditError } from './edit';

// Fixed messages for the plan pages: one per failure, never the server's text.

export function planFailureKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'offline':
      return 'plan.errOffline';
    case 'forbidden':
      return 'plan.errForbidden';
    case 'session_ended':
      return 'fail.session';
    case 'rate_limited':
      return 'fail.rateLimited';
    case 'invalid':
    case 'not_found':
      return 'plan.errInvalid';
    case 'conflict':
      return failure.reason === 'plan_changed' ? 'conflict.title' : 'plan.errInvalid';
    default:
      return 'plan.errServer';
  }
}

export function editErrorKey(error: EditError): MessageKey {
  switch (error) {
    case 'too_many':
      return 'plan.limitExercises';
    case 'last_day':
      return 'plan.lastDay';
    case 'duplicate':
      return 'plan.duplicate';
    case 'invalid_name':
      return 'name.empty';
    case 'kind_changed':
      return 'plan.kindChanged';
    case 'not_found':
    case 'invalid_coach_field':
      return 'plan.errInvalid';
  }
}

export const nameIn = (lang: I18n['lang'], name: PlanName): string => (lang === 'ar' ? name.ar : name.en);

const FIELD_KEY: Record<TargetField, MessageKey> = {
  sets: 'diff.f.sets',
  reps: 'diff.f.reps',
  top: 'diff.f.top',
  rest: 'diff.f.rest',
  step: 'diff.f.step',
  unit: 'diff.f.unit',
  superset: 'diff.f.superset',
  coachNote: 'diff.f.coachNote',
  targetWeight: 'diff.f.targetWeight',
  secs: 'diff.f.secs',
  meters: 'diff.f.meters',
  // Written in km or m: the same word as the distance.
  inMeters: 'diff.f.meters',
};

/** One readable line per change, in the page's language. */
export function changeLine({ t, lang }: Pick<I18n, 't' | 'lang'>, c: Change): string {
  const n = (name: PlanName) => nameIn(lang, name);
  switch (c.kind) {
    case 'day_added':
      return t('diff.dayAdded', { day: n(c.day) });
    case 'day_removed':
      return t('diff.dayRemoved', { day: n(c.day) });
    case 'day_renamed':
      return t('diff.dayRenamed', { from: n(c.from), to: n(c.to) });
    case 'days_reordered':
      return t('diff.daysReordered');
    case 'exercise_added':
      return t('diff.exerciseAdded', { day: n(c.day), exercise: n(c.exercise) });
    case 'exercise_removed':
      return t('diff.exerciseRemoved', { day: n(c.day), exercise: n(c.exercise) });
    case 'exercise_renamed':
      return t('diff.exerciseRenamed', { day: n(c.day), from: n(c.from), to: n(c.to) });
    case 'exercises_reordered':
      return t('diff.exercisesReordered', { day: n(c.day) });
    case 'targets_changed':
      return t('diff.targets', { day: n(c.day), exercise: n(c.exercise), fields: [...new Set(c.fields.map((f) => t(FIELD_KEY[f])))].join(lang === 'ar' ? '، ' : ', ') });
  }
}

const two = (n: number) => String(n).padStart(2, '0');

/** Whole minutes read "20 min"; anything else reads as a clock, "29:40" or "1:05:30". */
function cardioTime(t: I18n['t'], secs: number): string {
  if (secs % 60 === 0) return t('cardio.min', { n: String(secs / 60) });
  const h = Math.floor(secs / 3600);
  const m = Math.floor(secs / 60) % 60;
  return h > 0 ? `${h}:${two(m)}:${two(secs % 60)}` : `${m}:${two(secs % 60)}`;
}

/** What a cardio exercise asks for: a time, a distance, or a distance within a time. */
export function cardioTarget({ t, lang }: Pick<I18n, 't' | 'lang'>, { secs, meters, inMeters }: CardioTarget): string {
  // Given to t() as text, without grouping: "2000 m", never "2,000 m".
  const num = (v: number) => new Intl.NumberFormat(numberLocale(lang), { maximumFractionDigits: 2, useGrouping: false }).format(v);
  const time = secs === undefined ? null : cardioTime(t, secs);
  if (meters === undefined) return time ?? '';
  const distance = inMeters ? t('cardio.m', { n: num(meters) }) : t('cardio.km', { n: num(meters / 1000) });
  return time === null ? distance : t('cardio.both', { distance, time });
}
