import { useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { useLeaveWarning } from '../pages/useMembersList';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView } from '../ui/states';
import { calendarDate } from './checkinsText';
import type { Load } from './ClientsView';
import type { Meal } from './meals';
import { MealsPanel } from './MealsPanel';
import { bodyOf, formOf, mealsOf, NOTE_MAX, targetsProblem, templateBodyOf, weekDays, withTemplate, type Body, type Form, type MealTemplate, type Nutrition, type Plan, type Problem } from './nutrition';
import { dayRowText, litresText, problemText, shortWeekday } from './nutritionText';
import { TargetsFields, typedKcal, type TargetKey } from './TargetsFields';
import { SaveTemplateDialog, UseTemplateDialog } from './TemplateDialogs';

/** What the view shows: the plan, the share, the days and this browser's "today". */
export interface NutritionData extends Nutrition {
  readonly today: string;
}

export type Saved = { readonly ok: true; readonly version: number } | { readonly ok: false; readonly changed: boolean; readonly message: string };

/** Meal templates for this client's page (absent: no buttons). */
export interface TemplateActions {
  /** The templates, or the message to show. */
  readonly list: () => Promise<readonly MealTemplate[] | string>;
  /** A new template; resolves with the message when it did not work, or null. */
  readonly create: (name: string, body: Body) => Promise<string | null>;
}

export interface NutritionViewProps {
  readonly online: boolean;
  readonly clientName: string;
  readonly data: Load<NutritionData>;
  readonly templates?: TemplateActions;
  readonly onRetry: () => void;
  readonly onSave: (baseVersion: number, body: Body) => Promise<Saved>;
  /** Reads again for "Load the latest": the data, or the message to show. */
  readonly onLoadLatest: () => Promise<NutritionData | string>;
}

/** What the draft started from, and what it is now. */
interface FormState {
  readonly version: number;
  readonly body: Body | null;
  /** Set by "Use a template": the draft is built on this instead of the stored body. */
  readonly draft?: Body;
  readonly start: Form;
  readonly values: Form;
  /** undefined: the stored meals can't be read and are kept as they are. */
  readonly startMeals: readonly Meal[] | undefined;
  readonly meals: readonly Meal[] | undefined;
}

const fresh = (plan: Plan | null): FormState => {
  const form = formOf(plan?.body ?? null);
  const meals = mealsOf(plan?.body ?? null) ?? undefined;
  return { version: plan?.version ?? 0, body: plan?.body ?? null, start: form, values: form, startMeals: meals, meals };
};

const changed = (s: FormState): boolean =>
  s.draft !== undefined || (Object.keys(s.start) as (keyof Form)[]).some((k) => s.start[k] !== s.values[k]) || JSON.stringify(s.startMeals) !== JSON.stringify(s.meals);

function Planner({ props, data }: { readonly props: NutritionViewProps; readonly data: NutritionData }) {
  const { t } = useI18n();
  const [form, setForm] = useState(() => fresh(data.plan));
  const [problem, setProblem] = useState<Problem | null>(null);
  const [failure, setFailure] = useState('');
  const [conflict, setConflict] = useState(false);
  const [notice, setNotice] = useState<'saved' | 'template' | null>(null);
  const [busy, setBusy] = useState(false);
  const [dialog, setDialog] = useState<'use' | 'save' | null>(null);
  const dirty = changed(form);
  useLeaveWarning(dirty, t('nutrition.leave'));
  // A reload never overwrites unsaved changes (and keeps their base version), nor what a meal's dialog was opened on;
  // an untouched draft takes the new values.
  const inDialog = useRef(false);
  useEffect(() => {
    setForm((cur) => (inDialog.current || changed(cur) ? cur : fresh(data.plan)));
  }, [data.plan]);

  const { values } = form;
  const touched = () => {
    setProblem(null);
    setFailure('');
    setNotice(null);
  };
  const type = (key: TargetKey | 'note', value: string) => {
    setForm((cur) => ({ ...cur, values: { ...cur.values, [key]: value } }));
    touched();
  };
  const clear = () => {
    touched();
    setConflict(false);
  };

  const save = (next: FormState) => {
    const bad = targetsProblem(next.values);
    setFailure('');
    setNotice(null);
    setProblem(bad);
    if (bad !== null) return;
    const body = bodyOf(next.draft ?? next.body, next.values, next.meals);
    setBusy(true);
    void props.onSave(next.version, body).then((answer) => {
      setBusy(false);
      if (!answer.ok) {
        setConflict(answer.changed);
        setFailure(answer.changed ? '' : answer.message);
        return;
      }
      setConflict(false);
      setNotice('saved');
      const saved = fresh({ version: answer.version, body });
      // What was typed while the save ran stays.
      setForm((cur) => ({ ...saved, values: cur.values === next.values ? saved.values : cur.values, meals: cur.meals === next.meals ? saved.meals : cur.meals }));
    });
  };

  const submit = () => {
    if (busy || !dirty || !props.online) return;
    save(form);
  };

  const use = (template: MealTemplate) => {
    setDialog(null);
    if (busy || !props.online || template.body === null) return;
    const draft = withTemplate(form.body, template.body, values.note);
    const next: FormState = { ...form, draft, values: formOf(draft), meals: mealsOf(draft) ?? undefined };
    setForm(next);
    save(next);
  };

  const openSaveTemplate = () => {
    touched();
    const bad = targetsProblem({ ...values, note: '' });
    setProblem(bad);
    if (bad !== null) return;
    if (!form.meals || form.meals.length === 0) {
      setFailure(t('nutrition.tpl.needMeals'));
      return;
    }
    setDialog('save');
  };

  const createTemplate = async (name: string): Promise<string | null> => {
    if (!props.templates) return null;
    const message = await props.templates.create(name, templateBodyOf(bodyOf(form.draft ?? form.body, { ...values, note: '' }, form.meals)));
    if (message === null) {
      setDialog(null);
      setNotice('template');
    }
    return message;
  };

  // Back to the newest stored plan: right after a save that is the draft's own base, until the reload arrives.
  const discard = () => {
    clear();
    setForm((cur) => (cur.body !== null && cur.version > (data.plan?.version ?? 0) ? fresh({ version: cur.version, body: cur.body }) : fresh(data.plan)));
  };

  const loadLatest = () => {
    setBusy(true);
    setFailure('');
    void props.onLoadLatest().then((latest) => {
      setBusy(false);
      if (typeof latest === 'string') {
        setFailure(latest);
        return;
      }
      clear();
      setForm(fresh(latest.plan));
    });
  };

  const noteLength = Array.from(values.note).length;

  return (
    <>
      <div class="acts-row end">
        {props.templates ? (
          <>
            <button type="button" class="btn" data-testid="nutrition-use-template" disabled={busy || !props.online} onClick={() => { setDialog('use'); }}>{t('nutrition.use.button')}</button>
            <button type="button" class="btn" data-testid="nutrition-save-template" disabled={busy || !props.online} onClick={openSaveTemplate}>{t('nutrition.tpl.saveAs')}</button>
          </>
        ) : null}
        {dirty ? (
          <button type="button" class="btn" data-testid="nutrition-discard" disabled={busy} onClick={discard}>{t('nutrition.discard')}</button>
        ) : null}
        <button type="submit" form="nut-form" class="btn pri" data-testid="nutrition-save" disabled={!dirty || busy || !props.online}>{busy ? t('nutrition.saving') : t('nutrition.save')}</button>
      </div>
      <div class="live" role="alert">
        {problem !== null ? <span class="errt" data-testid="nutrition-problem"><Icon name="alert" />{problemText(t, problem)}</span> : failure !== '' ? <span class="errt" data-testid="nutrition-failure"><Icon name="alert" />{failure}</span> : null}
      </div>
      {conflict ? (
        <div class="banner err stack-xs" role="alert" data-testid="nutrition-conflict">
          <span>{t('nutrition.changed')}</span>
          <button type="button" class="btn sm" data-testid="nutrition-latest" disabled={busy || !props.online} onClick={loadLatest}>{t('nutrition.loadLatest')}</button>
        </div>
      ) : null}
      <div class="live" role="status" data-testid="nutrition-notice">
        {notice !== null ? <span class="banner ok"><Icon name="check" /><span>{notice === 'saved' ? t('nutrition.saved', { name: props.clientName }) : t('nutrition.tpl.saved')}</span></span> : null}
      </div>
      <div class="nut-grid">
        <section class="panel" aria-labelledby="nut-targets" data-testid="nutrition-targets">
          <h2 class="h2" id="nut-targets">{t('nutrition.targets')}</h2>
          {data.plan === null ? <p class="cap" data-testid="nutrition-none">{t('nutrition.none')}</p> : null}
          <form id="nut-form" class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }}>
            <TargetsFields values={values} problem={problem} onType={type} />
            <div class="field">
              <label for="nut-note">{t('nutrition.note', { name: props.clientName, n: noteLength })}</label>
              <textarea id="nut-note" class={`in coach-text${problem === 'note' || noteLength > NOTE_MAX ? ' bad' : ''}`} rows={3} dir="auto" value={values.note} aria-invalid={problem === 'note'} data-testid="nutrition-note" onInput={(event) => { type('note', event.currentTarget.value); }} />
            </div>
          </form>
        </section>
        <Week clientName={props.clientName} data={data} />
      </div>
      <MealsPanel meals={form.meals} target={typedKcal(values)} onChange={(meals) => { setForm((cur) => ({ ...cur, meals })); touched(); }} onDialog={(open) => { inDialog.current = open; }} />
      {dialog === 'use' && props.templates ? <UseTemplateDialog clientName={props.clientName} unsaved={dirty} online={props.online} load={props.templates.list} onUse={use} onClose={() => { setDialog(null); }} /> : null}
      {dialog === 'save' ? <SaveTemplateDialog online={props.online} onSave={createTemplate} onClose={() => { setDialog(null); }} /> : null}
    </>
  );
}

function Week({ clientName, data }: { readonly clientName: string; readonly data: NutritionData }) {
  const { t, lang } = useI18n();
  const { since, today } = data;
  const byDay = new Map(data.days.map((d) => [d.day, d]));
  return (
    <section class="panel" aria-labelledby="nut-week" data-testid="nutrition-week">
      <h2 class="h2" id="nut-week">{t('nutrition.week')}</h2>
      {since === null ? (
        <p class="sub" data-testid="nutrition-unshared">{t('nutrition.unshared', { name: clientName })}</p>
      ) : (
        <>
          <ul class="nut-days">
            {weekDays(today, since).map((day) => {
              const row = byDay.get(day);
              const followed = row?.followed ?? null;
              const water = row?.waterMl ?? null;
              return (
                <li key={day} data-testid="nutrition-day" data-day={day}>
                  <b>{shortWeekday(lang, day)}</b>
                  <span class={(followed === null && !row?.meals) || followed === 'not_followed' ? 'nut-muted' : undefined}>{dayRowText(t, row, day === today)}</span>
                  {water !== null ? <span class="cap nowrap nut-water">{litresText(t, lang, water)}</span> : null}
                </li>
              );
            })}
          </ul>
          <p class="cap" data-testid="nutrition-since">{t('nutrition.since', { date: calendarDate(lang, since) })}</p>
        </>
      )}
    </section>
  );
}

/** The client page's Nutrition tab: the targets and meals the coach sets, and this week's answers. Plain text only. */
export function NutritionView(props: NutritionViewProps) {
  const { t } = useI18n();
  const { data } = props;
  return (
    <div class="stack" data-testid="nutrition-tab">
      {data.state === 'loading' ? (
        <LoadingView />
      ) : data.state === 'failed' ? (
        <ErrorView failure={data.failure} onRetry={props.onRetry} />
      ) : (
        <>
          {!props.online ? <p class="cap" role="status" data-testid="nutrition-offline">{t('nutrition.offline')}</p> : null}
          <Planner props={props} data={data.value} />
        </>
      )}
    </div>
  );
}
