import { useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import { asksDistance, distanceText, formatClock, resolveCardio, switchUnit, type CardioProblem, type CardioRaw } from '../plans/cardioEntry';
import type { CardioTarget, PlanExercise } from '../plans/model';
import { Icon } from './icons';

// Time and distance of one cardio exercise in a plan, in the row under it
// (docs/designs/cardio_logging.md, "Coach's web"). An empty field is a target
// that is off; one must stay. A value is written when the field is left (or
// Enter); text that can't be read stays, with a message, and keeps Save off.

export interface CardioProps {
  readonly editable: boolean;
  /** While a save runs. */
  readonly disabled: boolean;
  /** Typed text not written to the plan yet, by coachKey(day, exercise). */
  readonly raw: ReadonlyMap<string, CardioRaw>;
  readonly onRaw: (dayId: string, exerciseId: string, raw: CardioRaw) => void;
  /** The client's newest result of each exercise is read from here for the "Last" line. */
  readonly last: ReadonlyMap<string, { readonly isCardio: boolean; readonly cardioSecs: number | null; readonly cardioMeters: number | null; readonly finishedAt: Date }>;
}

const TIME_ERROR: Record<CardioProblem, MessageKey> = {
  empty: 'cardio.needOne',
  notANumber: 'cardio.timeFormat',
  tooPrecise: 'cardio.timeFormat',
  outOfRange: 'cardio.timeRange',
};

const distanceError = (problem: CardioProblem, inMeters: boolean): MessageKey => {
  if (problem === 'outOfRange') return inMeters ? 'cardio.metersRange' : 'cardio.kmRange';
  if (inMeters) return 'cardio.metersFormat';
  return problem === 'tooPrecise' ? 'cardio.kmPrecise' : 'cardio.kmFormat';
};

interface Props {
  readonly dayId: string;
  readonly exercise: PlanExercise;
  readonly name: string;
  readonly raw: CardioRaw | undefined;
  readonly disabled: boolean;
  readonly onRaw: (raw: CardioRaw) => void;
  readonly onTargets: (cardio: CardioTarget) => void;
}

export function CardioFields({ dayId, exercise, name, raw, disabled, onRaw, onTargets }: Props) {
  const { t } = useI18n();
  // The field being typed in: its message waits until the typing stops.
  const [typing, setTyping] = useState<keyof CardioRaw | null>(null);
  const inMeters = exercise.inMeters === true;
  const found = resolveCardio(exercise, raw);
  const withDistance = asksDistance(exercise.id, exercise, raw);
  const id = `cardio-${dayId}-${exercise.id}`;

  const commit = (which: keyof CardioRaw, text: string) => {
    setTyping(null);
    const r = resolveCardio(exercise, { ...raw, [which]: text });
    if (r.next) onTargets(r.next);
    onRaw(r.left);
  };
  const message = (which: keyof CardioRaw): MessageKey | null => {
    if (raw?.[which] === undefined || typing === which) return null;
    const problem = found[which];
    if (problem) return which === 'time' ? TIME_ERROR[problem] : distanceError(problem, inMeters);
    return found.none ? (withDistance ? 'cardio.needOne' : 'cardio.timeFormat') : null;
  };

  const box = (which: keyof CardioRaw, stored: string, label: MessageKey, labelFor: MessageKey, mode: 'text' | 'numeric' | 'decimal', placeholder: string) => {
    const error = message(which);
    return (
      <input
        id={`${id}-${which}`}
        // Not type=number: it reports bad input as empty, which would turn the target off.
        type="text"
        inputMode={mode}
        class={`in cardio-in${error ? ' bad' : ''}`}
        dir="ltr"
        autoComplete="off"
        placeholder={placeholder}
        value={raw?.[which] ?? stored}
        disabled={disabled}
        aria-label={t(labelFor, { name })}
        title={t(label)}
        aria-invalid={error !== null}
        aria-describedby={error ? `${id}-${which}-err` : undefined}
        onInput={(ev) => {
          setTyping(which);
          onRaw({ ...raw, [which]: ev.currentTarget.value });
        }}
        onChange={(ev) => { commit(which, ev.currentTarget.value); }}
        onBlur={(ev) => {
          if (raw?.[which] !== undefined) commit(which, ev.currentTarget.value);
        }}
      />
    );
  };
  const errorLine = (which: keyof CardioRaw) => {
    const error = message(which);
    return error ? (
      <span class="errt" role="alert" id={`${id}-${which}-err`}>
        <Icon name="alert" />
        {t(error)}
      </span>
    ) : null;
  };

  return (
    // The time field opens the full keyboard: a phone's number pad has no colon.
    <div class="cardio-fields">
      <div class="cardio-f">
        <label class="cap" for={`${id}-time`}>{t('cardio.time')}</label>
        {box('time', exercise.secs === undefined ? '' : formatClock(exercise.secs), 'cardio.time', 'cardio.timeFor', 'text', 'mm:ss')}
        {errorLine('time')}
      </div>
      {withDistance ? (
        <div class="cardio-f">
          <label class="cap" for={`${id}-distance`}>{t('cardio.distance')}</label>
          <div class="cardio-dist">
            {box('distance', exercise.meters === undefined ? '' : distanceText(exercise.meters, inMeters), 'cardio.distance', 'cardio.distanceFor', inMeters ? 'numeric' : 'decimal', t('cardio.optional'))}
            <select
              class="in sel-in cardio-unit"
              aria-label={t('cardio.unitFor', { name })}
              value={inMeters ? 'm' : 'km'}
              disabled={disabled}
              onChange={(ev) => {
                const r = switchUnit(exercise, raw, ev.currentTarget.value === 'm');
                onTargets(r.next);
                onRaw(r.left);
              }}
            >
              <option value="km">{t('cardio.unitKm')}</option>
              <option value="m">{t('cardio.unitM')}</option>
            </select>
          </div>
          {errorLine('distance')}
        </div>
      ) : null}
    </div>
  );
}
