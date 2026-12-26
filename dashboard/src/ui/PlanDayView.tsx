import { isGymExerciseId, isLibraryId } from '../exercises/catalog';
import { Fragment } from 'preact';
import { numberLocale, useI18n } from '../i18n';
import type { Targets } from '../plans/edit';
import { kindsDiffer, type ExerciseDiff } from '../plans/templateDiff';
import { LIMITS, type PlanDay, type PlanExercise, type StrengthUnit } from '../plans/model';
import { cardioDistance, cardioTarget, nameIn } from '../plans/text';
import { formatClock } from '../plans/cardioEntry';
import { CardioFields, type CardioProps } from './CardioFields';
import { CoachFields, coachKey, hasCoachRow, type CoachProps } from './CoachFields';
import { Icon } from './icons';
import { formatDate } from './memberText';
import { ExerciseThumb } from './Picture';
import { useTargetsText } from './TemplateParts';

// One day of a plan: its name and actions, and a table of its exercises with
// the targets edited in place (board "Dashboard 6"). Pure view: data in,
// callbacks out. Numbers are clamped to the plan limits when they are
// committed (Enter or leaving the field), like the app's steppers.

type Move = 'earlier' | 'later';

interface Props {
  readonly day: PlanDay;
  readonly index: number;
  readonly dayCount: number;
  readonly editable: boolean;
  readonly covers: ReadonlyMap<string, readonly string[]>;
  readonly cloudName: string | null;
  readonly onDay: (action: 'rename' | 'delete' | Move) => void;
  readonly onAdd: () => void;
  readonly onTargets: (exerciseId: string, targets: Targets) => void;
  readonly onSuperset: (exerciseId: string, on: boolean) => void;
  readonly onExercise: (exerciseId: string, action: 'rename' | 'delete' | Move) => void;
  /** D4: exercises of this day that differ from the template, by exercise id. */
  readonly differs?: ReadonlyMap<string, ExerciseDiff>;
  readonly onReset?: (exerciseId: string) => void;
  /** The coach's note and target weight under each exercise; absent = not shown. */
  readonly coach?: CoachProps;
  /** Time and distance of cardio exercises; absent = their target is only read. */
  readonly cardio?: CardioProps;
}

// Seconds is not offered: a captain could otherwise give it to a member on an
// app that reads it as kg (docs/designs/plank_hold.md). A plan that has it
// shows and keeps it.
const UNITS: readonly StrengthUnit[] = ['kg', 'plate', 'reps'];

function NumberCell({ value, min, max, step, label, disabled, onCommit }: { readonly value: number; readonly min: number; readonly max: number; readonly step: number; readonly label: string; readonly disabled: boolean; readonly onCommit: (v: number) => void }) {
  // Uncontrolled: a re-render of the page (pictures arriving, another field
  // saved) must never wipe what is being typed. A new stored value remounts it.
  return (
    <input
      key={value}
      class="in num-in"
      type="number"
      inputMode="numeric"
      min={min}
      max={max}
      step={step}
      defaultValue={String(value)}
      aria-label={label}
      disabled={disabled}
      onChange={(event) => {
        const el = event.currentTarget;
        const raw = Number(el.value);
        const next = Number.isFinite(raw) && el.value.trim() !== '' ? Math.min(max, Math.max(min, Math.round(raw))) : value;
        el.value = String(next);
        if (next !== value) onCommit(next);
      }}
    />
  );
}

export function PlanDayView({ day, index, dayCount, editable, covers, cloudName, onDay, onAdd, onTargets, onSuperset, onExercise, differs, onReset, coach, cardio }: Props) {
  const { t, lang } = useI18n();
  const targets = useTargetsText();
  const dayName = nameIn(lang, day.name);
  const other = lang === 'ar' ? day.name.en : day.name.ar;
  const unitLabel: Record<StrengthUnit, string> = { kg: t('plan.unitKg'), plate: t('plan.unitPlate'), reps: t('plan.unitReps'), seconds: t('plan.unitSeconds') };
  const stepLabel = (s: number) => t('plan.stepKg', { step: new Intl.NumberFormat(numberLocale(lang)).format(s) });

  const row = (e: PlanExercise, i: number) => {
    const name = nameIn(lang, e.name);
    const second = lang === 'ar' ? e.name.en : e.name.ar;
    const last = i === day.exercises.length - 1;
    const diff = differs?.get(e.id);
    const steps = LIMITS.weightSteps.includes(e.step) ? LIMITS.weightSteps : [...LIMITS.weightSteps, e.step].sort((a, b) => a - b);
    const coachRow = coach !== undefined && hasCoachRow(coach, e);
    const marks = [e.superset ? 'paired' : '', diff ? 'differs' : ''];
    const cardioRow = cardio !== undefined && e.unit === 'cardio';
    const lastOne = cardioRow ? cardio.last.get(e.id) : undefined;
    const lastResult = lastOne?.isCardio
      ? [lastOne.cardioMeters === null ? null : cardioDistance({ t, lang }, lastOne.cardioMeters, e.inMeters === true), lastOne.cardioSecs === null ? null : formatClock(lastOne.cardioSecs)].filter((x) => x !== null)
      : [];
    const twoRows = coachRow || (cardioRow && (cardio.editable || lastResult.length > 0));
    return (
      <Fragment key={coachKey(day.id, e.id)}>
      <tr class={[...marks, twoRows ? 'has-coach' : ''].join(' ').trim() || undefined}>
        <td>
          <div class="who">
            <ExerciseThumb cloudName={cloudName} cover={covers.get(e.id)?.[0]} exerciseId={e.id} />
            <span class="stack-xs">
              <b class="plain">{name}</b>
              <span class="cap plain" lang={lang === 'ar' ? 'en' : 'ar'}>{second}</span>
              {isLibraryId(e.id) ? null : <span class="badge">{isGymExerciseId(e.id) ? t('gs.gymBadge') : t('plan.ownExercise')}</span>}
              {diff ? (
                <span class="acts-row">
                  <span class="badge tpl-badge">{t('tpl.templateValue', { value: targets(diff.template) })}</span>
                  {kindsDiffer(diff.template, diff.mine) ? (
                    <span class="cap">{t('plan.kindChanged')}</span>
                  ) : editable && onReset ? (
                    <button type="button" class="btn sm" aria-label={t('tpl.resetName', { name })} onClick={() => { onReset(e.id); }}>{t('tpl.reset')}</button>
                  ) : null}
                </span>
              ) : null}
            </span>
          </div>
        </td>
        <td data-label={t(e.unit === 'cardio' ? 'plan.colRounds' : 'plan.colSets')}>
          <NumberCell value={e.sets} min={LIMITS.minSets} max={LIMITS.maxSets} step={1} label={t(e.unit === 'cardio' ? 'plan.roundsFor' : 'plan.setsFor', { name })} disabled={!editable} onCommit={(v) => { onTargets(e.id, { sets: v }); }} />
        </td>
        <td data-label={e.unit === 'cardio' ? t('plan.colTarget') : t('plan.colReps')}>
          {e.unit === 'cardio' ? (
            <bdi>{cardioTarget({ t, lang }, e)}</bdi>
          ) : (
            <>
              <NumberCell value={e.reps} min={LIMITS.minReps} max={LIMITS.maxReps} step={1} label={t('plan.repsFor', { name })} disabled={!editable} onCommit={(v) => { onTargets(e.id, { reps: v }); }} />
              {/* A rep range set by the member in the app: shown, not edited here (docs/designs/rep_ranges.md). */}
              {e.top !== undefined && <span class="cap">{t('plan.repsUpTo', { top: e.top })}</span>}
            </>
          )}
        </td>
        <td data-label={t('plan.colRest')}>
          {e.superset ? (
            <span class="cap">{t('plan.pairRest')}</span>
          ) : (
            <NumberCell value={e.rest} min={LIMITS.minRest} max={LIMITS.maxRest} step={LIMITS.restStep} label={t('plan.restFor', { name })} disabled={!editable} onCommit={(v) => { onTargets(e.id, { rest: v }); }} />
          )}
        </td>
        {/* Cardio has no weight step and no unit: empty cells keep the columns, a phone's card leaves them out. */}
        {e.unit === 'cardio' ? (
          <td class="na" colSpan={2} />
        ) : (
          <>
            <td data-label={t('plan.colStep')}>
              {e.unit === 'kg' ? (
                <select class="in sel-in" aria-label={t('plan.stepFor', { name })} disabled={!editable} value={String(e.step)} onChange={(ev) => { onTargets(e.id, { step: Number(ev.currentTarget.value) }); }}>
                  {steps.map((s) => (
                    <option key={s} value={String(s)}>{stepLabel(s)}</option>
                  ))}
                </select>
              ) : (
                <span class="cap" aria-hidden="true">–</span>
              )}
            </td>
            <td data-label={t('plan.colUnit')}>
              <select class="in sel-in" aria-label={t('plan.unitFor', { name })} disabled={!editable} value={e.unit} onChange={(ev) => { onTargets(e.id, { unit: ev.currentTarget.value as StrengthUnit }); }}>
                {(e.unit === 'seconds' ? [...UNITS, 'seconds' as const] : UNITS).map((u) => (
                  <option key={u} value={u}>{unitLabel[u]}</option>
                ))}
              </select>
            </td>
          </>
        )}
        <td class="chk-cell" data-label={t('plan.colSuperset')}>
          <input type="checkbox" class="chk-in" aria-label={t('plan.supersetFor', { name })} checked={e.superset} disabled={!editable || last} onChange={(ev) => { onSuperset(e.id, ev.currentTarget.checked); }} />
        </td>
        <td class="end">
          {editable ? (
            <div class="acts-row row-acts">
              <button type="button" class="ib" aria-label={t('plan.exEarlier', { name })} disabled={i === 0} onClick={() => { onExercise(e.id, 'earlier'); }}>
                <span class="flip rot-up"><Icon name="chevronLeft" /></span>
              </button>
              <button type="button" class="ib" aria-label={t('plan.exLater', { name })} disabled={last} onClick={() => { onExercise(e.id, 'later'); }}>
                <span class="flip rot-up"><Icon name="chevronRight" /></span>
              </button>
              <button type="button" class="ib" aria-label={t('plan.exRename', { name })} onClick={() => { onExercise(e.id, 'rename'); }}>
                <Icon name="pencil" />
              </button>
              <button type="button" class="ib danger" aria-label={t('plan.exDelete', { name })} onClick={() => { onExercise(e.id, 'delete'); }}>
                <Icon name="close" />
              </button>
            </div>
          ) : null}
        </td>
      </tr>
      {twoRows ? (
        <tr class={['coach-row', ...marks].join(' ').trim()}>
          <td colSpan={8}>
            {cardioRow ? (
              <div class="cardio-line">
                {cardio.editable ? (
                  <CardioFields
                    dayId={day.id}
                    exercise={e}
                    name={name}
                    raw={cardio.raw.get(coachKey(day.id, e.id))}
                    disabled={cardio.disabled}
                    onRaw={(raw) => { cardio.onRaw(day.id, e.id, raw); }}
                    onTargets={(target) => { onTargets(e.id, { cardio: target }); }}
                  />
                ) : null}
                {lastOne && lastResult.length > 0 ? (
                  <p class="cap coach-last">
                    <span>
                      {t('cardio.last').split(/(\{result\}|\{date\})/).map((part) => {
                        if (part === '{result}') return <bdi key={part}>{lastResult.join(' · ')}</bdi>;
                        if (part === '{date}') return <bdi key={part}>{formatDate(lang, lastOne.finishedAt)}</bdi>;
                        return part;
                      })}
                    </span>
                  </p>
                ) : null}
                {coachRow ? <CoachFields dayId={day.id} exercise={e} name={name} coach={coach} /> : null}
              </div>
            ) : coachRow ? (
              <CoachFields dayId={day.id} exercise={e} name={name} coach={coach} />
            ) : null}
          </td>
        </tr>
      ) : null}
      </Fragment>
    );
  };

  return (
    <section class="panel" aria-labelledby="day-title">
      <div class="row-between">
        <div class="stack-xs">
          <h2 class="h2 plain" id="day-title">{dayName}</h2>
          <span class="cap plain" lang={lang === 'ar' ? 'en' : 'ar'}>{other}</span>
        </div>
        {editable ? (
          <div class="acts-row" role="group" aria-label={t('plan.dayActions', { name: dayName })}>
            <button type="button" class="ib" aria-label={t('plan.dayEarlier')} disabled={index === 0} onClick={() => { onDay('earlier'); }}>
              <span class="flip"><Icon name="chevronLeft" /></span>
            </button>
            <button type="button" class="ib" aria-label={t('plan.dayLater')} disabled={index === dayCount - 1} onClick={() => { onDay('later'); }}>
              <span class="flip"><Icon name="chevronRight" /></span>
            </button>
            <button type="button" class="btn sm" onClick={() => { onDay('rename'); }}>{t('plan.renameDay')}</button>
            <button type="button" class="btn sm danger" disabled={dayCount <= 1} onClick={() => { onDay('delete'); }}>{t('plan.deleteDay')}</button>
          </div>
        ) : null}
      </div>

      {day.exercises.length === 0 ? (
        <p class="sub">{t('plan.dayEmpty')}</p>
      ) : (
        <div class="tblbox plan-card-box">
          <table class="t plan-t stack-t">
            <thead>
              <tr>
                <th scope="col">{t('plan.colExercise')}</th>
                <th scope="col">{t('plan.colSets')}</th>
                <th scope="col">{t('plan.colReps')}</th>
                <th scope="col">{t('plan.colRest')}</th>
                <th scope="col">{t('plan.colStep')}</th>
                <th scope="col">{t('plan.colUnit')}</th>
                <th scope="col">{t('plan.colSuperset')}</th>
                <th scope="col"><span class="sr-only">{t('plan.colActions')}</span></th>
              </tr>
            </thead>
            <tbody>{day.exercises.map(row)}</tbody>
          </table>
        </div>
      )}
      {cardio !== undefined && day.exercises.some((e) => e.unit === 'cardio') ? <p class="cap cardio-note">{t('cardio.newApp')}</p> : null}
      {editable ? (
        <div class="acts-row">
          <button type="button" class="btn" disabled={day.exercises.length >= LIMITS.maxExercisesPerDay} onClick={onAdd}>
            <Icon name="plus" />
            {t('plan.addExercise')}
          </button>
          {day.exercises.length >= LIMITS.maxExercisesPerDay ? <span class="cap">{t('plan.limitExercises')}</span> : null}
        </div>
      ) : null}
    </section>
  );
}
