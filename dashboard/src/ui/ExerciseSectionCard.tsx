import { useEffect, useState } from 'preact/hooks';
import { linkHandler, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { placeOf, SUB_SECTIONS } from '../exercises/sections';
import type { GymExercise, GymSection, GymSectionsData, GymSectionsRepository } from '../exercises/gymSections';
import { gymSectionsFailureKey, type GymSectionsState } from '../exercises/useGymSections';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from './icons';
import { draftFor, draftInput, GymExerciseFields, sameDraft, SectionSelect, type ExerciseDraft } from './GymExerciseForm';
import { ConfirmDialog } from './PlanDialogs';
import { builtInPath, gymName } from './sectionTitle';
import { LoadingView } from './states';
import type { ExerciseLike } from '../exercises/types';

// The "Section" card at the top of an exercise's page (migration 0032):
// - a library or plan-written exercise: where it is, move it into one of the
//   gym's sections, back to its own, hide it from the gym's list or show it;
// - a gym's own exercise: edit its names, targets and section, archive it,
//   or delete it for good (0033; an archived one can only be deleted).

type Note = { readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null;

interface Props {
  readonly gymId: string;
  readonly exercise: ExerciseLike;
  /** The gym's own exercise, when this page is one. */
  readonly gymExercise: GymExercise | undefined;
  readonly state: GymSectionsState;
  readonly repo: GymSectionsRepository;
  readonly online: boolean;
  readonly manage: Route;
  readonly onChanged: () => Promise<void>;
  /** A gym exercise was deleted: this page has nothing left to show. */
  readonly onDeleted: () => void;
  readonly onRetry: () => void;
  readonly onDirty: (dirty: boolean) => void;
}

/** "Warm-up" or "Warm-up › Cardio". */
export function sectionPath(lang: 'en' | 'ar', sections: readonly GymSection[], id: string, join: (a: string, b: string) => string): string | null {
  const section = sections.find((s) => s.id === id);
  if (!section) return null;
  const parent = section.parentId ? sections.find((s) => s.id === section.parentId) : undefined;
  return parent ? join(gymName(lang, parent.name), gymName(lang, section.name)) : gymName(lang, section.name);
}

export function ExerciseSectionCard(props: Props) {
  const { t } = useI18n();
  const { state } = props;
  return (
    <section class="panel" aria-labelledby="gs-card-title">
      <h2 class="h2" id="gs-card-title">{t('gs.card.title')}</h2>
      {state.state === 'loading' ? <LoadingView /> : null}
      {state.state === 'failed' ? (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{t('gs.loadFailed')}</span>
          <button type="button" class="btn sm" onClick={props.onRetry}>{t('gs.retry')}</button>
        </div>
      ) : null}
      {state.state === 'ready' ? (props.gymExercise ? <GymExerciseCard {...props} data={state.data} gymExercise={props.gymExercise} /> : <MoveCard {...props} data={state.data} />) : null}
    </section>
  );
}

type Inner = Props & { readonly data: GymSectionsData };

function useRunner(onChanged: () => Promise<void>) {
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<Note>(null);
  // `refresh` false: the caller leaves the page on success (a delete).
  const run = async (action: () => Promise<{ readonly ok: true } | { readonly ok: false; readonly failure: Failure }>, refresh = true) => {
    setBusy(true);
    setNote(null);
    const result = await action();
    if (result.ok) {
      if (!refresh) return true;
      await onChanged();
      setNote({ tone: 'ok', key: 'gs.saved' });
    } else {
      setNote({ tone: 'err', key: gymSectionsFailureKey(result.failure) });
    }
    setBusy(false);
    return result.ok;
  };
  return { busy, note, run, setNote };
}

function NoteLine({ note }: { readonly note: Note }) {
  const { t } = useI18n();
  return (
    <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
      {note ? <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}><Icon name={note.tone === 'ok' ? 'check' : 'alert'} /><span>{t(note.key)}</span></div> : null}
    </div>
  );
}

function MoveCard({ gymId, exercise, data, repo, online, manage, onChanged, onDirty }: Inner) {
  const { t, lang } = useI18n();
  const { busy, note, run } = useRunner(onChanged);
  const placement = data.placements.find((p) => p.exerciseId === exercise.id);
  const placed = placement?.sectionId ? placement.sectionId : null;
  const hidden = placement?.hidden === true;
  const [target, setTarget] = useState(placed ?? '');
  useEffect(() => { setTarget(placed ?? ''); }, [placed]);
  // This card has nothing unsaved (a move is one click).
  useEffect(() => { onDirty(false); }, []);

  const place = placed ? sectionPath(lang, data.sections, placed, (a, b) => t('gs.builtIn', { section: a, sub: b })) : null;
  const own = (() => {
    if (exercise.custom) return t('plan.ownExercise');
    const p = placeOf(exercise.id);
    if (!p) return t('plan.ownExercise');
    const sub = SUB_SECTIONS[p.muscle].length > 1 ? t(`ex.sub.${p.sub}`) : null;
    return builtInPath(t, t(`ex.muscle.${p.muscle}`), sub);
  })();
  const where = place ?? own;

  return (
    <div class="stack-sm">
      <p>{t('gs.card.in', { where })}</p>
      {hidden ? <p class="cap">{t('gs.card.hiddenNow')}</p> : null}
      {data.sections.length === 0 ? (
        <p class="cap">
          {t('gs.card.noSections')}{' '}
          <a href={pathOf(manage)} onClick={linkHandler(manage)}>{t('gs.manage')}</a>
        </p>
      ) : (
        <div class="acts-row move-row">
          <SectionSelect id="gs-move" label={t('gs.card.moveTo')} value={target} sections={data.sections} placeholder={t('gs.pickSection')} onChange={setTarget} />
          <button type="button" class="btn" disabled={busy || !online || target === '' || target === placed} onClick={() => void run(() => repo.place(gymId, exercise.id, target))}>
            {t('gs.card.move')}
          </button>
        </div>
      )}
      <div class="acts-row">
        {placed ? (
          <button type="button" class="btn" disabled={busy || !online} onClick={() => void run(() => repo.unplace(gymId, exercise.id))}>
            {t('gs.card.back')}
          </button>
        ) : null}
        <button type="button" class="btn" disabled={busy || !online} onClick={() => void run(() => repo.hide(gymId, exercise.id, !hidden))}>
          {hidden ? t('gs.card.show') : t('gs.card.hide')}
        </button>
      </div>
      <NoteLine note={note} />
      {!online ? <p class="cap">{t('plan.offlineHint')}</p> : null}
    </div>
  );
}

function GymExerciseCard(props: Inner & { readonly gymExercise: GymExercise }) {
  const { t, lang } = useI18n();
  const { gymId, gymExercise: gx, data, repo, online, onDirty } = props;
  const { busy, note, run } = useRunner(props.onChanged);
  const saved = draftFor(gx);
  const [draft, setDraft] = useState<ExerciseDraft>(saved);
  const [tried, setTried] = useState(false);
  const [archiving, setArchiving] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const dirty = !sameDraft(draft, saved);
  useEffect(() => {
    onDirty(dirty);
    return () => { onDirty(false); };
  }, [dirty]);
  // A save refreshes the exercise: the draft follows what is stored.
  const savedKey = JSON.stringify(saved);
  useEffect(() => { setDraft(draftFor(gx)); }, [savedKey]);

  const where = sectionPath(lang, data.sections, gx.sectionId, (a, b) => t('gs.builtIn', { section: a, sub: b })) ?? '';
  const name = lang === 'ar' ? gx.name.ar : gx.name.en;
  const deleteButton = (
    <button type="button" class="btn danger" disabled={busy || !online} onClick={() => { setDeleting(true); }}>{t('gs.card.delete')}</button>
  );
  const deleteDialog = deleting ? (
    <ConfirmDialog
      title={t('gs.card.deleteTitle', { name })}
      body={t('gs.card.deleteBody')}
      action={t('gs.card.delete')}
      onClose={() => { setDeleting(false); }}
      onConfirm={() => {
        setDeleting(false);
        void (async () => {
          if (await run(() => repo.deleteExercise(gymId, gx.id), false)) props.onDeleted();
        })();
      }}
    />
  ) : null;
  if (gx.archived) {
    return (
      <div class="stack-sm">
        <p>{t('gs.card.in', { where })}</p>
        <p class="cap">{t('gs.card.archived')}</p>
        <div class="acts-row">{deleteButton}</div>
        <NoteLine note={note} />
        {!online ? <p class="cap">{t('plan.offlineHint')}</p> : null}
        {deleteDialog}
      </div>
    );
  }
  const save = async () => {
    setTried(true);
    const input = draftInput(draft, data.sections);
    if (!input) return;
    await run(() => repo.updateExercise(gymId, gx.id, input, data.sections));
  };
  return (
    <div class="stack-sm">
      <p>{t('gs.card.in', { where })}</p>
      <h3 class="h3 plain">{t('gs.card.edit')}</h3>
      <form
        class="stack-sm"
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <GymExerciseFields prefix="gx" draft={draft} sections={data.sections} tried={tried} onChange={setDraft} />
        <div class="acts-row">
          <button type="submit" class="btn pri" disabled={busy || !online || !dirty}>{t('name.save')}</button>
          <button type="button" class="btn danger" disabled={busy || !online} onClick={() => { setArchiving(true); }}>{t('gs.card.archive')}</button>
          {deleteButton}
        </div>
      </form>
      <NoteLine note={note} />
      {!online ? <p class="cap">{t('plan.offlineHint')}</p> : null}
      {archiving ? (
        <ConfirmDialog
          title={t('gs.card.archiveTitle', { name })}
          body={t('gs.card.archiveBody')}
          action={t('gs.card.archive')}
          onClose={() => { setArchiving(false); }}
          onConfirm={() => {
            setArchiving(false);
            void run(() => repo.archiveExercise(gymId, gx.id));
          }}
        />
      ) : null}
      {deleteDialog}
    </div>
  );
}
