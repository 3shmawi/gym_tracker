import { useEffect, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { useLeaveWarning } from '../pages/useMembersList';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView } from '../ui/states';
import { calendarDate } from './checkinsText';
import type { Load } from './ClientsView';
import { bodyOf, formOf, kcal, NOTE_MAX, parseGrams, shownKcal, targetsProblem, weekDays, type Body, type Form, type Nutrition, type Plan, type Problem } from './nutrition';
import { dayText, litresText, problemText, shortWeekday } from './nutritionText';

/** What the view shows: the plan, the share, the days and this browser's "today". */
export interface NutritionData extends Nutrition {
  readonly today: string;
}

export type Saved = { readonly ok: true; readonly version: number } | { readonly ok: false; readonly changed: boolean; readonly message: string };

export interface NutritionViewProps {
  readonly online: boolean;
  readonly clientName: string;
  readonly data: Load<NutritionData>;
  readonly onRetry: () => void;
  readonly onSave: (baseVersion: number, body: Body) => Promise<Saved>;
  /** Reads again for "Load the latest": the data, or the message to show. */
  readonly onLoadLatest: () => Promise<NutritionData | string>;
}

/** What the form started from, and what is typed now. */
interface FormState {
  readonly version: number;
  readonly body: Body | null;
  readonly start: Form;
  readonly values: Form;
}

const fresh = (plan: Plan | null): FormState => {
  const form = formOf(plan?.body ?? null);
  return { version: plan?.version ?? 0, body: plan?.body ?? null, start: form, values: form };
};

const changed = (s: FormState): boolean => (Object.keys(s.start) as (keyof Form)[]).some((k) => s.start[k] !== s.values[k]);

const MACROS = [
  ['protein', 'nutrition.protein'],
  ['carbs', 'nutrition.carbs'],
  ['fat', 'nutrition.fat'],
  ['water', 'nutrition.water'],
] as const;

function Targets({ props, data }: { readonly props: NutritionViewProps; readonly data: NutritionData }) {
  const { t } = useI18n();
  const [form, setForm] = useState(() => fresh(data.plan));
  const [problem, setProblem] = useState<Problem | null>(null);
  const [failure, setFailure] = useState('');
  const [conflict, setConflict] = useState(false);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const dirty = changed(form);
  useLeaveWarning(dirty, t('nutrition.leave'));
  // A reload never overwrites unsaved changes (and keeps their base version); an untouched form takes the new values.
  useEffect(() => {
    setForm((cur) => (changed(cur) ? cur : fresh(data.plan)));
  }, [data.plan]);

  const { values } = form;
  const type = (key: keyof Form, value: string) => {
    setForm((cur) => ({ ...cur, values: { ...cur.values, [key]: value } }));
    setProblem(null);
    setSaved(false);
  };
  const clear = () => {
    setProblem(null);
    setFailure('');
    setConflict(false);
    setSaved(false);
  };

  const submit = () => {
    if (busy || !dirty || !props.online) return;
    const bad = targetsProblem(values);
    setFailure('');
    setSaved(false);
    setProblem(bad);
    if (bad !== null) return;
    const body = bodyOf(form.body, values);
    setBusy(true);
    void props.onSave(form.version, body).then((answer) => {
      setBusy(false);
      if (!answer.ok) {
        setConflict(answer.changed);
        setFailure(answer.changed ? '' : answer.message);
        return;
      }
      setConflict(false);
      setSaved(true);
      const next = fresh({ version: answer.version, body });
      // What was typed while the save ran stays.
      setForm((cur) => ({ ...next, values: cur.values === values ? next.values : cur.values }));
    });
  };

  // Back to the newest stored plan: right after a save that is the form's own base, until the reload arrives.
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

  const [protein, carbs, fat] = [parseGrams(values.protein), parseGrams(values.carbs), parseGrams(values.fat)];
  const total = protein !== null && carbs !== null && fat !== null ? kcal(protein, carbs, fat) : null;
  const noteLength = Array.from(values.note).length;

  return (
    <section class="panel" aria-labelledby="nut-targets" data-testid="nutrition-targets">
      <h2 class="h2" id="nut-targets">{t('nutrition.targets')}</h2>
      {data.plan === null ? <p class="cap" data-testid="nutrition-none">{t('nutrition.none')}</p> : null}
      <form class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }}>
        <div class="nut-fields">
          {MACROS.map(([key, label]) => (
            <div key={key} class="field">
              <label for={`nut-${key}`}>{t(label)}</label>
              <input id={`nut-${key}`} class={`in${problem === key ? ' bad' : ''}`} inputMode={key === 'water' ? 'decimal' : 'numeric'} autocomplete="off" dir="ltr" maxLength={8} value={values[key]} aria-invalid={problem === key} data-testid={`nutrition-${key}`} onInput={(event) => { type(key, event.currentTarget.value); }} />
            </div>
          ))}
        </div>
        {total !== null ? (
          <p class="sub" data-testid="nutrition-kcal">
            <b>{t('nutrition.kcal', { kcal: total })}</b> {t('nutrition.kcalSeen', { shown: shownKcal(total) })}
          </p>
        ) : null}
        <div class="field">
          <label for="nut-note">{t('nutrition.note', { name: props.clientName, n: noteLength })}</label>
          <textarea id="nut-note" class={`in coach-text${problem === 'note' || noteLength > NOTE_MAX ? ' bad' : ''}`} rows={3} dir="auto" value={values.note} aria-invalid={problem === 'note'} data-testid="nutrition-note" onInput={(event) => { type('note', event.currentTarget.value); }} />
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
        <div class="live" role="status" data-testid="nutrition-notice">{saved ? <span class="banner ok"><Icon name="check" /><span>{t('nutrition.saved', { name: props.clientName })}</span></span> : null}</div>
        <div class="acts-row end">
          {dirty ? (
            <button type="button" class="btn" data-testid="nutrition-discard" disabled={busy} onClick={discard}>{t('nutrition.discard')}</button>
          ) : null}
          <button type="submit" class="btn pri" data-testid="nutrition-save" disabled={!dirty || busy || !props.online}>{busy ? t('nutrition.saving') : t('nutrition.save')}</button>
        </div>
      </form>
    </section>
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
                  <span class={followed === null || followed === 'not_followed' ? 'nut-muted' : undefined}>{dayText(t, followed, day === today)}</span>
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

/** The client page's Nutrition tab: the daily targets the coach sets, and this week's answers. Plain text only. */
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
          <div class="nut-grid">
            <Targets props={props} data={data.value} />
            <Week clientName={props.clientName} data={data.value} />
          </div>
        </>
      )}
    </div>
  );
}
