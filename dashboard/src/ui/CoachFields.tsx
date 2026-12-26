import { useLayoutEffect, useRef, useState } from 'preact/hooks';
import { numberLocale, useI18n } from '../i18n';
import { cleanCoachNote, coachNoteOk, LIMITS, parseTargetWeight, type PlanExercise, type Unit } from '../plans/model';
import type { ExercisePoint } from '../progress/progress';
import { leftCount } from '../progress/left';
import { Icon } from './icons';
import { formatDate } from './memberText';

// The coach's note and targets (weight, reps left) under one exercise of a client's plan
// (docs/designs/coach_exercise_notes.md, set_effort.md). Pure view: data in, callbacks out.
// The note is always rendered as text.

export type CoachField = 'weight' | 'note';

/** The text being typed; a field without one shows the stored value. */
export interface CoachRaw {
  readonly weight?: string;
  readonly note?: string;
}

export interface CoachProps {
  readonly editable: boolean;
  /** While a save runs. */
  readonly disabled: boolean;
  readonly raw: ReadonlyMap<string, CoachRaw>;
  /** Exercises whose target (weight or reps left) a unit change has just removed. */
  readonly unitDropped: ReadonlySet<string>;
  /** The client's newest result of each exercise, by exercise id. */
  readonly last: ReadonlyMap<string, ExercisePoint>;
  readonly onInput: (dayId: string, exerciseId: string, field: CoachField, raw: string) => void;
  readonly onBlur: (dayId: string, exerciseId: string, field: CoachField) => void;
  /** Reps left is picked from a list, so it is written at once; null removes it. */
  readonly onRir: (dayId: string, exerciseId: string, rir: number | null) => void;
}

export const coachKey = (dayId: string, exerciseId: string): string => `${dayId}/${exerciseId}`;

const weighted = (unit: Unit) => unit === 'kg' || unit === 'plate';
const rirChoices = Array.from({ length: LIMITS.maxTargetRir + 1 }, (_, i) => i);

/** Which typed values can't be saved. An empty one removes the value, so it is fine. */
export function coachProblems(raw: CoachRaw | undefined, unit: Unit): { readonly weight: boolean; readonly note: boolean } {
  const weight = raw?.weight?.trim() ?? '';
  const note = cleanCoachNote(raw?.note ?? '');
  return { weight: weight !== '' && parseTargetWeight(weight, unit) === null, note: note !== '' && !coachNoteOk(note) };
}

/** For someone who can't edit, an exercise with nothing has no second row. */
export function hasCoachRow(coach: CoachProps, exercise: PlanExercise): boolean {
  return coach.editable || exercise.coachNote !== undefined || exercise.targetWeight !== undefined || exercise.targetRir !== undefined;
}

interface Props {
  readonly dayId: string;
  readonly exercise: PlanExercise;
  readonly name: string;
  readonly coach: CoachProps;
}

export function CoachFields({ dayId, exercise, name, coach }: Props) {
  const { t, lang } = useI18n();
  const key = coachKey(dayId, exercise.id);
  const raw = coach.raw.get(key);
  const dropped = coach.unitDropped.has(key);
  const [opened, setOpened] = useState(false);
  const box = useRef<HTMLDivElement>(null);
  const focusFirst = useRef(false);
  useLayoutEffect(() => {
    if (!focusFirst.current) return;
    focusFirst.current = false;
    box.current?.querySelector<HTMLElement>('input, select, textarea')?.focus();
  });

  const { unit, coachNote, targetWeight, targetRir } = exercise;
  const weightText = (w: number) => t(unit === 'plate' ? 'coach.plate' : 'coach.kg', { w });
  const newest = targetWeight === undefined || !weighted(unit) ? undefined : coach.last.get(exercise.id);
  // A cardio result has no weight.
  const last = newest?.isCardio ? undefined : newest;
  // Timed holds and cardio have no target here: only a note.
  const noteOnly = unit === 'cardio' || unit === 'seconds';
  const rirText = (r: number) => (r >= LIMITS.maxTargetRir ? t('coach.rirMax') : new Intl.NumberFormat(numberLocale(lang)).format(r));

  // Each value is isolated, so numbers keep their place in a right-to-left sentence.
  const lastLine = last ? (
    <p class="cap coach-last">
      <span>
        {t('coach.last').split(/(\{weight\}|\{reps\}|\{date\})/).map((part) => {
          if (part === '{weight}') return <bdi key={part}>{weightText(last.topWeight)}</bdi>;
          if (part === '{reps}') return <bdi key={part}>{new Intl.NumberFormat(numberLocale(lang)).format(last.repsAtTop)}</bdi>;
          if (part === '{date}') return <bdi key={part}>{formatDate(lang, last.finishedAt)}</bdi>;
          return part;
        })}
        {last.rirAtTop === null ? null : ` · ${t('prog.left', { count: leftCount(lang, last.rirAtTop) })}`}
      </span>
      {/* kg only: a workout stores no unit, so an old kg number could pass for a plate. */}
      {unit === 'kg' && targetWeight !== undefined && last.topWeight >= targetWeight ? (
        <span class="badge ok">
          <Icon name="check" />
          {t('coach.reached')}
        </span>
      ) : null}
    </p>
  ) : null;

  if (!coach.editable) {
    return (
      <div class="coach">
        {targetWeight !== undefined ? (
          <p class="coach-value">
            <b>{t('coach.weight')}: </b>
            <bdi>{weightText(targetWeight)}</bdi>
          </p>
        ) : null}
        {lastLine}
        {targetRir !== undefined ? (
          <p class="coach-value">
            <b>{t('coach.rir')}: </b>
            <bdi>{rirText(targetRir)}</bdi>
          </p>
        ) : null}
        {coachNote !== undefined ? (
          <div class="stack-xs">
            <b>{t('coach.note')}</b>
            <p class="coach-value note" dir="auto">{coachNote}</p>
          </div>
        ) : null}
      </div>
    );
  }

  const open = opened || dropped || raw !== undefined || coachNote !== undefined || targetWeight !== undefined || targetRir !== undefined;
  if (!open) {
    return (
      <div class="coach">
        <button type="button" class="btn sm" disabled={coach.disabled} aria-label={t(noteOnly ? 'coach.addNoteFor' : 'coach.addFor', { name })} onClick={() => { focusFirst.current = true; setOpened(true); }}>
          {t(noteOnly ? 'coach.addNote' : 'coach.add')}
        </button>
      </div>
    );
  }

  const problems = coachProblems(raw, unit);
  const weightValue = raw?.weight ?? (targetWeight === undefined ? '' : String(targetWeight));
  const noteValue = raw?.note ?? coachNote ?? '';
  const count = new Intl.NumberFormat(numberLocale(lang));
  const id = `coach-${dayId}-${exercise.id}`;
  return (
    <div class="coach" ref={box} onInput={() => { setOpened(true); }}>
      <div class="coach-fields">
        {weighted(unit) ? (
          <div class="field coach-weight">
            <label for={`${id}-weight`}>{t('coach.weight')}</label>
            <span class="coach-input">
              {/* Not type=number: it reports bad input as empty, which would remove the target. */}
              <input
                id={`${id}-weight`}
                type="text"
                inputMode="decimal"
                class={`in${problems.weight ? ' bad' : ''}`}
                dir="ltr"
                autoComplete="off"
                value={weightValue}
                disabled={coach.disabled}
                aria-label={t('coach.weightFor', { name })}
                aria-invalid={problems.weight}
                aria-describedby={`${id}-unit ${id}-weight-help${problems.weight ? ` ${id}-weight-err` : ''}`}
                onInput={(ev) => { coach.onInput(dayId, exercise.id, 'weight', ev.currentTarget.value); }}
                onBlur={() => { coach.onBlur(dayId, exercise.id, 'weight'); }}
              />
              <span class="cap" id={`${id}-unit`}>{t(unit === 'plate' ? 'coach.unitPlate' : 'coach.unitKg')}</span>
            </span>
            {problems.weight ? (
              <span class="errt" id={`${id}-weight-err`}>
                <Icon name="alert" />
                {t(unit === 'plate' ? 'coach.weightErrorPlate' : 'coach.weightErrorKg')}
              </span>
            ) : null}
            <span class="hint" id={`${id}-weight-help`}>{t('coach.weightHelp')}</span>
            {lastLine}
          </div>
        ) : null}
        {noteOnly ? null : (
          <div class="field coach-rir">
            <label for={`${id}-rir`}>{t('coach.rir')}</label>
            <select
              id={`${id}-rir`}
              class="in"
              value={targetRir === undefined ? '' : String(targetRir)}
              disabled={coach.disabled}
              aria-label={t('coach.rirFor', { name })}
              aria-describedby={`${id}-rir-help`}
              onChange={(ev) => {
                setOpened(true);
                coach.onRir(dayId, exercise.id, ev.currentTarget.value === '' ? null : Number(ev.currentTarget.value));
              }}
            >
              <option value="">{t('coach.rirNone')}</option>
              {rirChoices.map((r) => (
                <option key={r} value={String(r)}>{rirText(r)}</option>
              ))}
            </select>
            <span class="hint" id={`${id}-rir-help`}>{t('coach.rirHelp')}</span>
          </div>
        )}
        <div class="field coach-note">
          <label for={`${id}-note`}>{t('coach.note')}</label>
          <textarea
            id={`${id}-note`}
            class={`in coach-text${problems.note ? ' bad' : ''}`}
            rows={2}
            dir="auto"
            value={noteValue}
            disabled={coach.disabled}
            aria-label={t('coach.noteFor', { name })}
            aria-invalid={problems.note}
            aria-describedby={`${id}-count ${id}-note-help${problems.note ? ` ${id}-note-err` : ''}`}
            onInput={(ev) => { coach.onInput(dayId, exercise.id, 'note', ev.currentTarget.value); }}
            onBlur={() => { coach.onBlur(dayId, exercise.id, 'note'); }}
          />
          <span class="cap coach-count" id={`${id}-count`} dir="ltr">
            {count.format(Array.from(cleanCoachNote(noteValue)).length)}/{count.format(LIMITS.maxCoachNote)}
          </span>
          {problems.note ? (
            <span class="errt" id={`${id}-note-err`}>
              <Icon name="alert" />
              {t('coach.noteError')}
            </span>
          ) : null}
          <span class="hint" id={`${id}-note-help`}>{t('coach.noteHelp')}</span>
        </div>
      </div>
      <div class="live-slot" role="status">{dropped ? <span class="cap warn-text">{t('coach.unitChanged')}</span> : null}</div>
    </div>
  );
}
