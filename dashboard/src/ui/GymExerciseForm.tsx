import { useState } from 'preact/hooks';
import { exerciseInputOf, exerciseProblem, subSections, topSections, UNITS, type ExerciseInput, type GymExercise, type GymSection } from '../exercises/gymSections';
import { gymSectionsFailureKey } from '../exercises/useGymSections';
import type { Failure } from '../core/failure';
import { linkHandler, pathOf, type Route } from '../app/router';
import { useI18n, type MessageKey } from '../i18n';
import { cleanPlanName, LIMITS, nameProblem, type StrengthUnit } from '../plans/model';
import { Dialog } from './Dialog';
import { Icon } from './icons';
import { gymSectionLabel } from './sectionTitle';

// The fields of a gym's own exercise (names, section, targets), shared by the
// "New exercise" dialog and the exercise page's edit card. Text is kept as
// typed; `exerciseInputOf` + `exerciseProblem` decide what can be saved.

export interface ExerciseDraft {
  readonly ar: string;
  readonly en: string;
  readonly sectionId: string;
  readonly sets: string;
  readonly reps: string;
  readonly rest: string;
  readonly step: string;
  readonly unit: StrengthUnit;
}

export const blankDraft = (sectionId = ''): ExerciseDraft => ({
  ar: '',
  en: '',
  sectionId,
  sets: String(LIMITS.newSets),
  reps: String(LIMITS.newReps),
  rest: String(LIMITS.newRest),
  step: String(LIMITS.newWeightStep),
  unit: 'kg',
});

export const draftFor = (e: GymExercise): ExerciseDraft => ({
  ar: e.name.ar,
  en: e.name.en,
  sectionId: e.sectionId,
  sets: String(e.sets),
  reps: String(e.reps),
  rest: String(e.rest),
  step: String(e.step),
  unit: e.unit,
});

export const sameDraft = (a: ExerciseDraft, b: ExerciseDraft): boolean =>
  cleanPlanName(a.ar) === cleanPlanName(b.ar) && cleanPlanName(a.en) === cleanPlanName(b.en) && a.sectionId === b.sectionId && a.sets === b.sets && a.reps === b.reps && a.rest === b.rest && a.step === b.step && a.unit === b.unit;

/** What can be saved from the draft, or null. */
export function draftInput(draft: ExerciseDraft, sections: readonly GymSection[]): ExerciseInput | null {
  const input = exerciseInputOf(draft);
  return input && exerciseProblem(input, sections) === null ? input : null;
}

const UNIT_KEY: Record<StrengthUnit, MessageKey> = { kg: 'plan.unitKg', plate: 'plan.unitPlate', reps: 'plan.unitReps', seconds: 'plan.unitSeconds' };
const SETS = Array.from({ length: LIMITS.maxSets - LIMITS.minSets + 1 }, (_, i) => LIMITS.minSets + i);
const RESTS = Array.from({ length: LIMITS.maxRest / LIMITS.restStep + 1 }, (_, i) => i * LIMITS.restStep);

/** The select of sections: top-level ones, their sub-sections indented. */
export function SectionSelect({ id, label, value, sections, placeholder, invalid, describedBy, onChange }: { readonly id: string; readonly label: string; readonly value: string; readonly sections: readonly GymSection[]; readonly placeholder?: string | undefined; readonly invalid?: boolean | undefined; readonly describedBy?: string | undefined; readonly onChange: (sectionId: string) => void }) {
  const { lang } = useI18n();
  return (
    <div class="field">
      <label for={id}>{label}</label>
      <select id={id} class={`in${invalid ? ' bad' : ''}`} value={value} aria-invalid={invalid ? true : undefined} aria-describedby={describedBy} onChange={(e) => { onChange(e.currentTarget.value); }}>
        {placeholder !== undefined ? <option value="">{placeholder}</option> : null}
        {topSections(sections).flatMap((top) => [
          <option key={top.id} value={top.id}>{gymSectionLabel(lang, top, false)}</option>,
          ...subSections(sections, top.id).map((sub) => <option key={sub.id} value={sub.id}>{gymSectionLabel(lang, sub, true)}</option>),
        ])}
      </select>
    </div>
  );
}

export function GymExerciseFields({ prefix, draft, sections, tried, onChange }: { readonly prefix: string; readonly draft: ExerciseDraft; readonly sections: readonly GymSection[]; readonly tried: boolean; readonly onChange: (next: ExerciseDraft) => void }) {
  const { t } = useI18n();
  const set = <K extends keyof ExerciseDraft>(key: K, value: ExerciseDraft[K]) => { onChange({ ...draft, [key]: value }); };
  const arBad = nameProblem(draft.ar, false) === 'too_long';
  const enBad = nameProblem(draft.en, false) === 'too_long';
  const empty = cleanPlanName(draft.ar) === '' && cleanPlanName(draft.en) === '';
  const repsNumber = Number(draft.reps);
  const repsBad = draft.reps.trim() === '' || !Number.isInteger(repsNumber) || repsNumber < LIMITS.minReps || repsNumber > LIMITS.maxReps;
  const stepNumber = Number(draft.step);
  const steps = LIMITS.weightSteps.includes(stepNumber) ? LIMITS.weightSteps : [...LIMITS.weightSteps, stepNumber].sort((a, b) => a - b);
  const restNumber = Number(draft.rest);
  const rests = RESTS.includes(restNumber) ? RESTS : [...RESTS, restNumber].sort((a, b) => a - b);
  return (
    <>
      <div class="field">
        <label for={`${prefix}-ar`}>{t('name.ar')}</label>
        <input id={`${prefix}-ar`} class={`in${arBad ? ' bad' : ''}`} lang="ar" dir="rtl" value={draft.ar} maxLength={LIMITS.maxNameLength * 4} aria-invalid={arBad} aria-describedby={`${prefix}-hint ${prefix}-ar-err`} onInput={(e) => { set('ar', e.currentTarget.value); }} />
        <span id={`${prefix}-ar-err`} class="live-slot">{arBad ? <span class="errt"><Icon name="alert" />{t('name.tooLong')}</span> : null}</span>
      </div>
      <div class="field">
        <label for={`${prefix}-en`}>{t('name.en')}</label>
        <input id={`${prefix}-en`} class={`in${enBad ? ' bad' : ''}`} lang="en" dir="ltr" value={draft.en} maxLength={LIMITS.maxNameLength * 4} aria-invalid={enBad} aria-describedby={`${prefix}-hint ${prefix}-en-err`} onInput={(e) => { set('en', e.currentTarget.value); }} />
        <span id={`${prefix}-en-err`} class="live-slot">{enBad ? <span class="errt"><Icon name="alert" />{t('name.tooLong')}</span> : null}</span>
      </div>
      <span class="hint" id={`${prefix}-hint`}>{t('name.hint')}</span>
      <span class="live-slot" role="alert">{tried && empty ? <span class="errt"><Icon name="alert" />{t('name.empty')}</span> : null}</span>
      <SectionSelect
        id={`${prefix}-section`}
        label={t('gs.field.section')}
        value={draft.sectionId}
        sections={sections}
        placeholder={draft.sectionId === '' ? t('gs.pickSection') : undefined}
        invalid={tried && draft.sectionId === ''}
        describedBy={`${prefix}-section-err`}
        onChange={(v) => { set('sectionId', v); }}
      />
      <span id={`${prefix}-section-err`} class="live-slot" role="alert">{tried && draft.sectionId === '' ? <span class="errt"><Icon name="alert" />{t('gs.errSection')}</span> : null}</span>
      <div class="grid-2">
        <div class="field">
          <label for={`${prefix}-sets`}>{t('gs.field.sets')}</label>
          <select id={`${prefix}-sets`} class="in" value={draft.sets} onChange={(e) => { set('sets', e.currentTarget.value); }}>
            {SETS.map((n) => <option key={n} value={String(n)}>{n}</option>)}
          </select>
        </div>
        <div class="field">
          <label for={`${prefix}-reps`}>{t('gs.field.reps')}</label>
          <input id={`${prefix}-reps`} class={`in${repsBad ? ' bad' : ''}`} type="number" inputMode="numeric" min={LIMITS.minReps} max={LIMITS.maxReps} step={1} value={draft.reps} aria-invalid={repsBad} aria-describedby={`${prefix}-reps-err`} onInput={(e) => { set('reps', e.currentTarget.value); }} />
          <span id={`${prefix}-reps-err`} class="live-slot">{repsBad ? <span class="errt"><Icon name="alert" />{t('gs.errReps')}</span> : null}</span>
        </div>
        <div class="field">
          <label for={`${prefix}-rest`}>{t('gs.field.rest')}</label>
          <select id={`${prefix}-rest`} class="in" value={draft.rest} onChange={(e) => { set('rest', e.currentTarget.value); }}>
            {rests.map((n) => <option key={n} value={String(n)}>{t('gs.seconds', { count: n })}</option>)}
          </select>
        </div>
        <div class="field">
          <label for={`${prefix}-step`}>{t('gs.field.step')}</label>
          <select id={`${prefix}-step`} class="in" value={draft.step} onChange={(e) => { set('step', e.currentTarget.value); }}>
            {steps.map((n) => <option key={n} value={String(n)}>{t('plan.stepKg', { step: n })}</option>)}
          </select>
        </div>
      </div>
      <div class="field">
        <label for={`${prefix}-unit`}>{t('gs.field.unit')}</label>
        <select id={`${prefix}-unit`} class="in" value={draft.unit} onChange={(e) => { set('unit', e.currentTarget.value as StrengthUnit); }}>
          {UNITS.map((u) => <option key={u} value={u}>{t(UNIT_KEY[u])}</option>)}
        </select>
      </div>
    </>
  );
}

/** "New exercise": the fields in a dialog. With no gym section yet it asks for one first. */
export function NewExerciseDialog({ sections, manage, onCreate, onClose }: { readonly sections: readonly GymSection[]; readonly manage: Route; readonly onCreate: (input: ExerciseInput) => Promise<Failure | null>; readonly onClose: () => void }) {
  const { t } = useI18n();
  const [draft, setDraft] = useState<ExerciseDraft>(blankDraft());
  const [tried, setTried] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<MessageKey | null>(null);
  const submit = async () => {
    setTried(true);
    const input = draftInput(draft, sections);
    if (!input || busy) return;
    setBusy(true);
    setError(null);
    const failure = await onCreate(input);
    if (failure) {
      setBusy(false);
      setError(gymSectionsFailureKey(failure));
    }
  };
  if (sections.length === 0) {
    return (
      <Dialog titleId="newex-title" onClose={onClose}>
        <h2 class="h2 plain" id="newex-title">{t('gs.newExercise')}</h2>
        <p class="sub">{t('gs.noSections')}</p>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('name.cancel')}</button>
          <a class="btn pri" href={pathOf(manage)} onClick={linkHandler(manage)}>{t('gs.manage')}</a>
        </div>
      </Dialog>
    );
  }
  return (
    <Dialog titleId="newex-title" onClose={onClose}>
      <h2 class="h2 plain" id="newex-title">{t('gs.newExercise')}</h2>
      <form
        class="stack-sm"
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <GymExerciseFields prefix="newex" draft={draft} sections={sections} tried={tried} onChange={setDraft} />
        <span class="live-slot" role="alert">{error ? <span class="errt"><Icon name="alert" />{t(error)}</span> : null}</span>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('name.cancel')}</button>
          <button type="submit" class="btn pri" disabled={busy}>{t('gs.create')}</button>
        </div>
      </form>
    </Dialog>
  );
}
