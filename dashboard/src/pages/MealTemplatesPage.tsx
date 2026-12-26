import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { coachingFailureText } from '../coaching/coachingText';
import { NAME_MAX, type Meal } from '../coaching/meals';
import { MealsPanel } from '../coaching/MealsPanel';
import { bodyOf, formOf, MAX_MEAL_TEMPLATES, mealsOf, targetsProblem, templateBodyOf, templateNameBad, type Body, type Form, type MealTemplate, type NutritionRepository, type Problem } from '../coaching/nutrition';
import { problemText } from '../coaching/nutritionText';
import { FieldError, TargetsFields, typedKcal, type TargetKey } from '../coaching/TargetsFields';
import { mealsSummary, targetSummary } from '../coaching/templateText';
import { useAutoRefresh } from '../desk-owner/useAutoRefresh';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { useLeaveWarning } from './useMembersList';

// A coaching space's meal templates (migration 0070, N2c): list, new, edit, duplicate, delete. Using one on a client
// is on the client's Nutrition tab. Behind the build switch VITE_NUTRITION.

type Loaded = { readonly state: 'loading' } | { readonly state: 'failed'; readonly failure: Failure } | { readonly state: 'ready'; readonly templates: readonly MealTemplate[] };

interface Draft {
  readonly id: string | null;
  readonly version: number;
  readonly body: Body | null;
  readonly name: string;
  readonly values: Form;
  readonly meals: readonly Meal[];
}

const draftOf = (template: MealTemplate | null): Draft => ({
  id: template?.id ?? null,
  version: template?.version ?? 0,
  body: template?.body ?? null,
  name: template?.name ?? '',
  values: formOf(template?.body ?? null),
  meals: mealsOf(template?.body ?? null) ?? [],
});

const key = (d: Draft): string => JSON.stringify([d.name, d.values, d.meals]);

function Editor({ gym, start, nutrition, online, onClose }: {
  readonly gym: ManagedGym;
  readonly start: MealTemplate | null;
  readonly nutrition: NutritionRepository;
  readonly online: boolean;
  /** `saved`: show the notice over the list. */
  readonly onClose: (saved: boolean) => void;
}) {
  const { t } = useI18n();
  const [draft, setDraft] = useState(() => draftOf(start));
  const [from, setFrom] = useState(() => key(draftOf(start)));
  const [problem, setProblem] = useState<Problem | null>(null);
  const [nameBad, setNameBad] = useState(false);
  const [failure, setFailure] = useState('');
  const [conflict, setConflict] = useState(false);
  const [busy, setBusy] = useState(false);
  const [leaving, setLeaving] = useState(false);
  const dirty = key(draft) !== from;
  useLeaveWarning(dirty, t('nutrition.tpl.leave'));

  const change = (over: Partial<Draft>) => {
    setDraft((cur) => ({ ...cur, ...over }));
    setProblem(null);
    setNameBad(false);
    setFailure('');
  };
  const type = (field: TargetKey, value: string) => {
    change({ values: { ...draft.values, [field]: value } });
  };

  const submit = () => {
    if (busy || !online) return;
    const badName = templateNameBad(draft.name);
    const bad = targetsProblem(draft.values);
    setNameBad(badName);
    setProblem(bad);
    setFailure('');
    if (badName || bad !== null) return;
    if (draft.meals.length === 0) {
      setFailure(t('nutrition.tpl.needMeals'));
      return;
    }
    const body = templateBodyOf(bodyOf(draft.body, draft.values, draft.meals));
    setBusy(true);
    void nutrition.saveTemplate(gym.id, draft.id, draft.version, draft.name.trim(), body).then((result) => {
      setBusy(false);
      if (!result.ok) {
        setFailure(coachingFailureText(t, result.failure));
        return;
      }
      if (result.value.ok) {
        onClose(true);
        return;
      }
      if (result.value.error === 'template_changed') setConflict(true);
      else setFailure(t(result.value.error === 'too_many_templates' ? 'nutrition.tpl.tooMany' : 'nutrition.err.meals'));
    });
  };

  const loadLatest = () => {
    setBusy(true);
    setFailure('');
    void nutrition.listTemplates(gym.id).then((result) => {
      setBusy(false);
      if (!result.ok) {
        setFailure(coachingFailureText(t, result.failure));
        return;
      }
      setConflict(false);
      const latest = result.value.find((x) => x.id === draft.id);
      if (!latest?.body) {
        // Gone: what is typed can be kept as a new one.
        setDraft((cur) => ({ ...cur, id: null, version: 0 }));
        setFailure(t('nutrition.tpl.gone'));
        return;
      }
      setDraft(draftOf(latest));
      setFrom(key(draftOf(latest)));
      setProblem(null);
      setNameBad(false);
    });
  };

  return (
    <section class="stack" data-testid="template-editor">
      <h1 class="h1">{start ? t('nutrition.tpl.editTitle') : t('nutrition.tpl.newTitle')}</h1>
      <div class="acts-row end">
        <button type="button" class="btn" data-testid="template-cancel" disabled={busy} onClick={() => { if (dirty) setLeaving(true); else onClose(false); }}>{t('name.cancel')}</button>
        <button type="submit" form="nut-form" class="btn pri" data-testid="template-save" disabled={busy || !online}>{busy ? t('nutrition.saving') : t('nutrition.tpl.save')}</button>
      </div>
      <div class="live" role="alert">
        {nameBad ? <FieldError text={t('nutrition.tpl.errName')} testId="template-problem" /> : problem !== null ? <FieldError text={problemText(t, problem)} testId="template-problem" /> : failure !== '' ? <FieldError text={failure} testId="template-failure" /> : null}
      </div>
      {conflict ? (
        <div class="banner err stack-xs" role="alert" data-testid="template-conflict">
          <span>{t('nutrition.tpl.changed')}</span>
          <button type="button" class="btn sm" data-testid="template-latest" disabled={busy || !online} onClick={loadLatest}>{t('nutrition.loadLatest')}</button>
        </div>
      ) : null}
      <section class="panel" aria-labelledby="nut-targets">
        <h2 class="h2" id="nut-targets">{t('nutrition.targets')}</h2>
        <form id="nut-form" class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }}>
          <div class="field">
            <label for="template-name">{t('nutrition.tpl.name')}</label>
            <input id="template-name" class={`in${nameBad ? ' bad' : ''}`} dir="auto" autocomplete="off" maxLength={NAME_MAX * 2} value={draft.name} aria-invalid={nameBad} data-testid="template-name" onInput={(event) => { change({ name: event.currentTarget.value }); }} />
          </div>
          <TargetsFields values={draft.values} problem={problem} onType={type} />
        </form>
      </section>
      <MealsPanel meals={draft.meals} target={typedKcal(draft.values)} onChange={(meals) => { change({ meals }); }} />
      {leaving ? (
        <ConfirmDialog title={t('nutrition.tpl.leaveTitle')} body={t('nutrition.tpl.leave')} action={t('nutrition.discard')} onClose={() => { setLeaving(false); }} onConfirm={() => { onClose(false); }} />
      ) : null}
    </section>
  );
}

export function MealTemplatesPage({ gym, nutrition, online }: { readonly gym: ManagedGym; readonly nutrition: NutritionRepository; readonly online: boolean }) {
  const { t } = useI18n();
  const [data, setData] = useState<Loaded>({ state: 'loading' });
  const [editing, setEditing] = useState<{ readonly template: MealTemplate | null } | null>(null);
  const [deleting, setDeleting] = useState<MealTemplate | null>(null);
  const [note, setNote] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const token = useRef(0);

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setData({ state: 'loading' });
      const result = await nutrition.listTemplates(gym.id);
      if (mine !== token.current) return;
      if (result.ok) setData({ state: 'ready', templates: result.value });
      else if (!quiet) setData({ state: 'failed', failure: result.failure });
    },
    [nutrition, gym.id],
  );
  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);
  // The editor keeps its own draft, so a reload never overwrites it.
  const ready = useRef(false);
  ready.current = data.state === 'ready';
  useAutoRefresh(() => (ready.current ? load(true) : undefined), { gymId: gym.id, kinds: ['nutrition'] });

  if (editing) {
    return (
      <Editor
        gym={gym}
        start={editing.template}
        nutrition={nutrition}
        online={online}
        onClose={(saved) => {
          setEditing(null);
          setNote(saved ? { tone: 'ok', text: t('nutrition.tpl.saved') } : null);
          void load(true);
        }}
      />
    );
  }

  const list = data.state === 'ready' ? data.templates : [];
  const full = list.length >= MAX_MEAL_TEMPLATES;

  const run = async (action: () => Promise<string | null>, done: string) => {
    setBusy(true);
    setNote(null);
    const message = await action();
    setBusy(false);
    setDeleting(null);
    setNote(message === null ? { tone: 'ok', text: done } : { tone: 'err', text: message });
    await load(true);
  };

  const duplicate = (template: MealTemplate) => {
    const { body } = template;
    if (!body) return;
    const name = Array.from(t('nutrition.tpl.copyName', { name: template.name })).slice(0, NAME_MAX).join('').trim();
    void run(async () => {
      const result = await nutrition.saveTemplate(gym.id, null, 0, name, templateBodyOf(body));
      if (!result.ok) return coachingFailureText(t, result.failure);
      if (result.value.ok) return null;
      return t(result.value.error === 'too_many_templates' ? 'nutrition.tpl.tooMany' : 'nutrition.err.meals');
    }, t('nutrition.tpl.duplicated'));
  };

  return (
    <section class="stack" data-testid="meal-templates">
      <div class="row-between page-head">
        <div class="stack-sm">
          <h1 class="h1">{t('nutrition.tpl.title')}</h1>
          <p class="sub">{t('nutrition.tpl.subtitle')}</p>
        </div>
        <button type="button" class="btn pri" data-guide-target="new-meal-template" data-testid="template-new" disabled={data.state !== 'ready' || full || busy || !online} onClick={() => { setNote(null); setEditing({ template: null }); }}>
          <Icon name="plus" />{t('nutrition.tpl.new')}
        </button>
      </div>
      {full ? <p class="cap">{t('nutrition.tpl.tooMany')}</p> : null}
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'} data-testid="template-note">
        {note ? <div class={`banner ${note.tone}`}><Icon name={note.tone === 'ok' ? 'check' : 'alert'} /><span>{note.text}</span></div> : null}
      </div>
      {!online ? <p class="cap" role="status">{t('nutrition.offline')}</p> : null}
      {data.state === 'loading' ? (
        <LoadingView />
      ) : data.state === 'failed' ? (
        <ErrorView failure={data.failure} onRetry={() => void load(false)} />
      ) : list.length === 0 ? (
        <div class="panel" data-testid="template-empty">
          <StateBlock icon="copy" title={t('nutrition.tpl.emptyTitle')}>
            <p class="sub">{t('nutrition.tpl.emptyBody')}</p>
          </StateBlock>
        </div>
      ) : (
        <div class="tblbox">
          <table class="t stack-t" aria-label={t('nutrition.tpl.title')}>
            <thead>
              <tr>
                <th scope="col">{t('nutrition.tpl.colTemplate')}</th>
                <th scope="col">{t('nutrition.meals')}</th>
                <th scope="col">{t('nutrition.tpl.colTarget')}</th>
                <th scope="col"><span class="sr-only">{t('nutrition.tpl.colActions')}</span></th>
              </tr>
            </thead>
            <tbody>
              {list.map((template) => (
                <tr key={template.id} data-testid="template-row">
                  <th scope="row" class="nut-name"><bdi>{template.name}</bdi></th>
                  <td data-label={t('nutrition.meals')}>{template.body ? mealsSummary(t, template) : t('nutrition.tpl.unreadable')}</td>
                  <td data-label={t('nutrition.tpl.colTarget')}>{template.body ? targetSummary(t, template) : '—'}</td>
                  <td class="acts">
                    <div class="row-actions">
                      {template.body ? (
                        <>
                          <button type="button" class="btn sm" data-testid="template-edit" aria-label={t('nutrition.meal.editName', { name: template.name })} disabled={busy || !online} onClick={() => { setNote(null); setEditing({ template }); }}>{t('nutrition.col.edit')}</button>
                          <button type="button" class="btn sm" data-testid="template-duplicate" aria-label={t('nutrition.tpl.duplicateName', { name: template.name })} disabled={busy || full || !online} onClick={() => { duplicate(template); }}>{t('nutrition.tpl.duplicate')}</button>
                        </>
                      ) : null}
                      <button type="button" class="btn sm danger" data-testid="template-delete" aria-label={t('tpl.deleteName', { name: template.name })} disabled={busy || !online} onClick={() => { setDeleting(template); }}>{t('tpl.delete')}</button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {deleting ? (
        <ConfirmDialog
          title={t('tpl.deleteTitle', { name: deleting.name })}
          body={t('nutrition.tpl.deleteBody')}
          action={t('tpl.delete')}
          onClose={() => { setDeleting(null); }}
          onConfirm={() => {
            const { id } = deleting;
            setDeleting(null);
            void run(async () => {
              const result = await nutrition.deleteTemplate(id);
              return result.ok ? null : coachingFailureText(t, result.failure);
            }, t('tpl.deleted'));
          }}
        />
      ) : null}
    </section>
  );
}
