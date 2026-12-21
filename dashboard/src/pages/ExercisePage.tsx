import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import { linkHandler, navigate, navigateNow, pathOf, type Route } from '../app/router';
import type { Failure } from '../core/failure';
import { cleanName } from '../core/text';
import { asListed, isCustomId, isGymExerciseId, libraryExercise } from '../exercises/catalog';
import { gymExerciseLike, type GymSectionsRepository } from '../exercises/gymSections';
import { useGymSections } from '../exercises/useGymSections';
import { cleanStepText, STEP_MAX_LENGTH, STEPS_MAX, stepsProblem, type MediaRepository } from '../exercises/media';
import { addAll, addPicture, MAX_PICTURES, movePicture, removePicture, sameList, SHELF_ID, searchWords, togglePicture } from '../exercises/pictures';
import type { CatalogPicture, ExerciseLike, ExerciseStep, VideoRef } from '../exercises/types';
import { ShelfTab } from '../exercises/ShelfTab';
import { UploadPanel } from '../exercises/UploadPanel';
import { saveFailureKey, useCustomExercises, useGymMedia } from '../exercises/useGymMedia';
import { formatSeconds, parseYouTubeLink, watchUrl } from '../exercises/youtube';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { Picture } from '../ui/Picture';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { ExerciseSectionCard } from '../ui/ExerciseSectionCard';
import { ErrorView, LoadingView, NotFoundView } from '../ui/states';
import { exerciseNames } from './ExercisesPage';
import { useLeaveWarning } from './useMembersList';

// The box holds more than the parser accepts (2048), so a longer paste is refused, not cut.
const LINK_MAX = 4096;
const SEARCH_MAX = 120;

interface Props {
  readonly gym: ManagedGym;
  readonly exerciseId: string;
  readonly media: MediaRepository;
  readonly sections: GymSectionsRepository;
  readonly cloudName: string | null;
  readonly online: boolean;
}

type Note = { readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null;

export function ExercisePage({ gym, exerciseId, media, sections, cloudName, online }: Props) {
  const { t } = useI18n();
  const lib = libraryExercise(exerciseId);
  const { data, reload, applyPictures, applyPictureDeleted, applyVideo, applySteps } = useGymMedia(media, gym.id);
  // One leave guard for every unsaved draft on the page (a later guard would replace an earlier one).
  const [picturesDirty, setPicturesDirty] = useState(false);
  const [stepsDirty, setStepsDirty] = useState(false);
  const [sectionDirty, setSectionDirty] = useState(false);
  useLeaveWarning(picturesDirty || stepsDirty || sectionDirty, t('ex.leave'));
  // The gym's own sections (migration 0032): where this exercise sits; a gx_ exercise is read from them.
  const gs = useGymSections(sections, gym.id);
  const gymData = gs.state.state === 'ready' ? gs.state.data : null;
  const gymExercise = isGymExerciseId(exerciseId) ? gymData?.exercises.find((e) => e.id === exerciseId) : undefined;
  // Written into a plan: its name comes from the plans (null while they load).
  const custom = useCustomExercises(media, gym.id);
  const own = lib ? undefined : (custom ?? []).find((e) => e.id === exerciseId);
  const exercise: ExerciseLike | undefined = lib ? asListed(lib) : gymExercise ? gymExerciseLike(gymExercise) : own;
  const back: Route = { name: 'exercises', gymId: gym.id };
  const manage: Route = { name: 'exerciseSections', gymId: gym.id };

  if (!exercise) {
    // A gym's own exercise is read from its sections: wait for them, or offer a retry.
    if (isGymExerciseId(exerciseId)) {
      if (gs.state.state === 'loading') return <section class="stack" data-gym={gym.id}><LoadingView /></section>;
      if (gs.state.state === 'failed') return <section class="stack" data-gym={gym.id}><ErrorView failure={gs.state.failure} onRetry={() => void gs.reload()} /></section>;
      return <NotFoundView onHome={() => { navigate(back); }} />;
    }
    // A plan id that is not (yet) known: wait for the plans, then show the
    // page by its id when the gym already has pictures or a video for it.
    if (!lib && isCustomId(exerciseId) && (custom === null || data.state === 'loading')) {
      return (
        <section class="stack" data-gym={gym.id}>
          <LoadingView />
        </section>
      );
    }
    const known = data.state === 'ready' && isCustomId(exerciseId) && (data.media.pictures.has(exerciseId) || data.media.videos.has(exerciseId));
    if (!known) return <NotFoundView onHome={() => { navigate(back); }} />;
    return renderExercise({ id: exerciseId, en: exerciseId, ar: exerciseId, muscle: null, libraryVideo: false, custom: true });
  }
  return renderExercise(exercise);

  function renderExercise(exercise: ExerciseLike) {
    const backLink = (
      <a class="btn ghost sm back" href={pathOf(back)} onClick={linkHandler(back)}>
        <span class="flip" aria-hidden="true"><Icon name="chevronLeft" /></span>
        {t('ex.back')}
      </a>
    );
    if (data.state !== 'ready') {
      return (
        <section class="stack" data-gym={gym.id}>
          {backLink}
          <Heading exercise={exercise} />
          {data.state === 'loading' ? <LoadingView /> : <ErrorView failure={data.failure} onRetry={() => void reload()} />}
        </section>
      );
  }

  const saved = data.media.pictures.get(exercise.id) ?? [];
  const video = data.media.videos.get(exercise.id) ?? null;
  return (
    <section class="stack" data-gym={gym.id}>
      {backLink}
      <Heading exercise={exercise} />
      <ExerciseSectionCard
        gymId={gym.id}
        exercise={exercise}
        gymExercise={gymExercise}
        state={gs.state}
        repo={sections}
        online={online}
        manage={manage}
        onChanged={gs.refresh}
        onDeleted={() => { navigateNow(back); }}
        onRetry={() => void gs.reload()}
        onDirty={setSectionDirty}
      />
      <PicturesPanel
        key={`p-${exercise.id}`}
        gymId={gym.id}
        exercise={exercise}
        saved={saved}
        media={media}
        cloudName={cloudName}
        online={online}
        onSaved={(list) => { applyPictures(exercise.id, list); }}
        onPictureDeleted={applyPictureDeleted}
        onDirty={setPicturesDirty}
      />
      <VideoPanel
        key={`v-${exercise.id}`}
        gymId={gym.id}
        exercise={exercise}
        video={video}
        media={media}
        online={online}
        onSaved={(v) => { applyVideo(exercise.id, v); }}
      />
      <StepsPanel
        key={`s-${exercise.id}`}
        gymId={gym.id}
        exercise={exercise}
        libSteps={lib?.steps ?? []}
        media={media}
        online={online}
        onSaved={(has) => { applySteps(exercise.id, has); }}
        onDirty={setStepsDirty}
      />
    </section>
  );
  }
}

function Heading({ exercise }: { readonly exercise: ExerciseLike }) {
  const { t, lang } = useI18n();
  const names = exerciseNames(lang, exercise);
  return (
    <div class="stack-sm">
      <h1 class="h1">{names.primary}</h1>
      <p class="sub">
        <span lang={names.secondaryLang}>{names.secondary}</span>
        {exercise.muscle ? ` · ${t(`ex.muscle.${exercise.muscle}`)}` : null}
        {exercise.custom ? <span class="badge own">{t('plan.ownExercise')}</span> : null}
        {exercise.gym ? <span class="badge own">{t('gs.gymBadge')}</span> : null}
        {' · '}
        <span class="num">{exercise.id}</span>
      </p>
    </div>
  );
}

// ------------------------------------------------------------- pictures ----

type Search =
  | { readonly state: 'idle' }
  | { readonly state: 'searching'; readonly query: string }
  | { readonly state: 'done'; readonly query: string; readonly results: readonly CatalogPicture[] }
  | { readonly state: 'failed'; readonly query: string; readonly offline: boolean };

interface PicturesProps {
  readonly gymId: string;
  readonly exercise: ExerciseLike;
  readonly saved: readonly string[];
  readonly media: MediaRepository;
  readonly cloudName: string | null;
  readonly online: boolean;
  readonly onSaved: (list: readonly string[]) => void;
  /** A shelf picture was deleted for good: the page's copy of every list drops it. */
  readonly onPictureDeleted: (publicId: string) => void;
  readonly onDirty: (dirty: boolean) => void;
}

type Source = 'library' | 'shelf';

function PicturesPanel({ gymId, exercise, saved, media, cloudName, online, onSaved, onPictureDeleted, onDirty }: PicturesProps) {
  const { t } = useI18n();
  const [draft, setDraft] = useState<readonly string[]>(saved);
  const [titles, setTitles] = useState<ReadonlyMap<string, CatalogPicture>>(new Map());
  const [saving, setSaving] = useState(false);
  const [note, setNote] = useState<Note>(null);
  const [search, setSearch] = useState<Search>({ state: 'idle' });
  const [query, setQuery] = useState(exercise.en);
  const [focus, setFocus] = useState<{ id: string; action: 'earlier' | 'later' } | null>(null);
  const [source, setSource] = useState<Source>('library');
  const [shelfKey, setShelfKey] = useState(0);
  const listRef = useRef<HTMLOListElement>(null);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const searchToken = useRef(0);

  const dirty = !sameList(draft, saved);
  useEffect(() => {
    onDirty(dirty);
    return () => { onDirty(false); };
  }, [dirty, onDirty]);

  // Titles of the saved pictures (for their names); search results add theirs.
  useEffect(() => {
    let alive = true;
    void media.describe(saved).then((result) => {
      if (!alive || !result.ok) return;
      setTitles((old) => {
        const next = new Map(old);
        for (const p of result.value) next.set(p.publicId, p);
        return next;
      });
    });
    return () => {
      alive = false;
    };
  }, [media, saved]);

  // Keep keyboard focus on the moved picture's button.
  useEffect(() => {
    if (!focus || !listRef.current) return;
    const item = [...listRef.current.querySelectorAll<HTMLElement>('[data-pic]')].find((el) => el.dataset.pic === focus.id);
    const wanted = item?.querySelector<HTMLButtonElement>(`[data-act="${focus.action}"]`);
    const other = item?.querySelector<HTMLButtonElement>(`[data-act="${focus.action === 'earlier' ? 'later' : 'earlier'}"]`);
    (wanted && !wanted.disabled ? wanted : other)?.focus();
    setFocus(null);
  }, [focus, draft]);

  const nameOf = (id: string) => {
    if (SHELF_ID.test(id)) return t('up.ownName');
    const p = titles.get(id);
    if (!p) return id.replace(/^exercises\//, '');
    return `${p.title} · ${p.frame === 'tension' ? t('pic.start') : t('pic.end')}`;
  };

  const change = (next: readonly string[]) => {
    setDraft(next);
    setNote(null);
  };

  const runSearch = async () => {
    const words = searchWords(query);
    if (words.length === 0) {
      setSearch({ state: 'idle' });
      return;
    }
    const mine = ++searchToken.current;
    const shown = cleanName(query);
    setSearch({ state: 'searching', query: shown });
    const result = await media.search(query);
    if (mine !== searchToken.current) return;
    if (!result.ok) {
      setSearch({ state: 'failed', query: shown, offline: result.failure.kind === 'offline' });
      return;
    }
    setTitles((old) => {
      const next = new Map(old);
      for (const p of result.value) next.set(p.publicId, p);
      return next;
    });
    setSearch({ state: 'done', query: shown, results: result.value });
  };

  const save = async () => {
    setSaving(true);
    setNote(null);
    const list = draft;
    const result = await media.savePictures(gymId, exercise.id, list);
    setSaving(false);
    if (result.ok) {
      onSaved(list);
      setNote({ tone: 'ok', key: 'pic.saved' });
    } else {
      setNote({ tone: 'err', key: saveFailureKey(result.failure) });
    }
  };

  const full = draft.length >= MAX_PICTURES;

  // Arrow keys move between the two tabs (and select, as the tabs are cheap to open).
  const tabKeys = (event: KeyboardEvent) => {
    const keys = ['ArrowLeft', 'ArrowRight', 'Home', 'End'];
    if (!keys.includes(event.key)) return;
    event.preventDefault();
    const next: Source = event.key === 'Home' ? 'library' : event.key === 'End' ? 'shelf' : source === 'library' ? 'shelf' : 'library';
    setSource(next);
    document.getElementById(`pic-tab-${next}`)?.focus();
  };

  return (
    <section class="panel" aria-labelledby="pics-title">
      <div class="row-between">
        <h2 class="h2" id="pics-title" ref={headingRef} tabIndex={-1}>
          {t('pic.title')} <span class="cap num">{t('pic.count', { count: draft.length, max: MAX_PICTURES })}</span>
        </h2>
        <div class="acts-row">
          {dirty ? (
            <button type="button" class="btn sm ghost" onClick={() => { change(saved); }} disabled={saving}>{t('pic.undo')}</button>
          ) : null}
          {draft.length > 0 ? (
            <button type="button" class="btn sm danger" onClick={() => { change([]); headingRef.current?.focus(); }} disabled={saving}>{t('pic.removeAll')}</button>
          ) : null}
          <button type="button" class="btn pri sm" onClick={() => void save()} disabled={!dirty || saving || !online} aria-describedby={!online ? 'pics-offline' : undefined}>
            {saving ? t('pic.saving') : t('pic.save')}
          </button>
        </div>
      </div>
      <p class="cap">{t('pic.hint')}</p>
      {!online ? <p class="cap" id="pics-offline">{t('pic.offlineHint')}</p> : null}

      {draft.length === 0 ? (
        <div class="drop pic-empty">
          <b>{t('pic.emptyTitle')}</b>
          <span class="cap">{t('pic.emptyBody', { max: MAX_PICTURES })}</span>
        </div>
      ) : (
        <ol class="pic-grid" ref={listRef} aria-label={t('pic.title')}>
          {draft.map((id, i) => {
            const name = nameOf(id);
            return (
              <li key={id} class="pic-card" data-pic={id}>
                <div class="pic-frame">
                  <Picture cloudName={cloudName} publicId={id} size="large" alt={t('pic.position', { n: i + 1, count: draft.length, name })} />
                  <span class={`badge pic-badge${i === 0 ? ' cover' : ''}`} aria-hidden="true">{i === 0 ? t('pic.cover') : <span class="num">{i + 1}</span>}</span>
                </div>
                <span class="cap plain-text">{name}</span>
                <div class="acts-row">
                  <button type="button" class="ib" data-act="earlier" aria-label={t('pic.earlier', { name })} disabled={i === 0 || saving} onClick={() => { change(movePicture(draft, id, -1)); setFocus({ id, action: 'earlier' }); }}>
                    <span class="flip"><Icon name="chevronLeft" /></span>
                  </button>
                  <button type="button" class="ib" data-act="later" aria-label={t('pic.later', { name })} disabled={i === draft.length - 1 || saving} onClick={() => { change(movePicture(draft, id, 1)); setFocus({ id, action: 'later' }); }}>
                    <span class="flip"><Icon name="chevronRight" /></span>
                  </button>
                  <span class="sp" />
                  <button type="button" class="ib danger" aria-label={t('pic.remove', { name })} disabled={saving} onClick={() => { change(removePicture(draft, id)); headingRef.current?.focus(); }}>
                    <Icon name="close" />
                  </button>
                </div>
              </li>
            );
          })}
        </ol>
      )}

      {full ? (
        <div class="banner off" role="status">
          <Icon name="info" />
          <span>{t('pic.full', { max: MAX_PICTURES })}</span>
        </div>
      ) : null}
      {dirty && !note ? <p class="live" role="status">{t('pic.unsaved')}</p> : null}
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
        {note ? (
          <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
            <span>{t(note.key, { max: MAX_PICTURES })}</span>
          </div>
        ) : null}
      </div>

      {cloudName ? (
        <UploadPanel
          gymId={gymId}
          media={media}
          online={online}
          listFull={full}
          onUploaded={(publicId) => { change(addPicture(draft, publicId)); }}
          onShelfChanged={() => { setShelfKey((k) => k + 1); }}
        />
      ) : null}

      <div class="pic-search stack-sm">
        <h3 class="h3">{t('pic.addTitle')}</h3>
        {cloudName ? (
          <div class="seg" role="tablist" aria-label={t('pic.tabsLabel')} onKeyDown={tabKeys}>
            {(['library', 'shelf'] as const).map((id) => (
              <button
                key={id}
                type="button"
                role="tab"
                id={`pic-tab-${id}`}
                aria-selected={source === id}
                aria-controls={`pic-panel-${id}`}
                tabIndex={source === id ? 0 : -1}
                class={source === id ? 'on' : ''}
                onClick={() => { setSource(id); }}
              >
                {id === 'library' ? t('pic.tabLibrary') : t('pic.tabShelf')}
              </button>
            ))}
          </div>
        ) : null}
        {source === 'library' || !cloudName ? (
          <div class="stack-sm" role={cloudName ? 'tabpanel' : undefined} id="pic-panel-library" aria-labelledby={cloudName ? 'pic-tab-library' : undefined}>
            <form
              role="search"
              class="toolbar"
              onSubmit={(event) => {
                event.preventDefault();
                void runSearch();
              }}
            >
              <div class="field grow">
                <label for="pic-search">{t('pic.searchLabel')}</label>
                <input id="pic-search" class="in" type="search" maxLength={SEARCH_MAX} value={query} onInput={(event) => { setQuery(event.currentTarget.value); }} />
              </div>
              <button type="submit" class="btn self-end" disabled={!online || search.state === 'searching'}>
                <Icon name="search" />
                {t('pic.searchGo')}
              </button>
            </form>
            <SearchResults
              search={search}
              online={online}
              draft={draft}
              cloudName={cloudName}
              onToggle={(id) => { change(togglePicture(draft, id)); }}
              onAddAll={(ids) => { change(addAll(draft, ids)); }}
              onRetry={() => void runSearch()}
            />
            {cloudName ? <p class="cap">{t('ex.credit')}</p> : null}
          </div>
        ) : (
          <div class="stack-sm" role="tabpanel" id="pic-panel-shelf" aria-labelledby="pic-tab-shelf">
            <ShelfTab
              gymId={gymId}
              media={media}
              cloudName={cloudName}
              online={online}
              refreshKey={shelfKey}
              draft={draft}
              listFull={full}
              onAdd={(id) => { change(addPicture(draft, id)); }}
              onDeleted={(id) => {
                setDraft((d) => removePicture(d, id));
                onPictureDeleted(id);
              }}
            />
          </div>
        )}
      </div>
    </section>
  );
}

interface ResultsProps {
  readonly search: Search;
  readonly online: boolean;
  readonly draft: readonly string[];
  readonly cloudName: string | null;
  readonly onToggle: (publicId: string) => void;
  readonly onAddAll: (publicIds: readonly string[]) => void;
  readonly onRetry: () => void;
}

function SearchResults({ search, online, draft, cloudName, onToggle, onAddAll, onRetry }: ResultsProps) {
  const { t } = useI18n();
  const groups = useMemo(() => {
    if (search.state !== 'done') return [];
    const byKey = new Map<string, CatalogPicture[]>();
    for (const p of search.results) {
      const list = byKey.get(p.exerciseKey) ?? [];
      list.push(p);
      byKey.set(p.exerciseKey, list);
    }
    // tension (start) before relaxation (end)
    return [...byKey.values()].map((list) => [...list].sort((a, b) => (a.frame === b.frame ? 0 : a.frame === 'tension' ? -1 : 1)));
  }, [search]);

  if (!online && search.state !== 'done') return <p class="cap" role="status">{t('pic.searchOffline')}</p>;
  switch (search.state) {
    case 'idle':
      return <p class="cap">{t('pic.searchIdle')}</p>;
    case 'searching':
      return <p class="cap" role="status" aria-busy="true">{t('pic.searching')}</p>;
    case 'failed':
      return (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{search.offline ? t('pic.searchOffline') : t('pic.searchFailed')}</span>
          <button type="button" class="btn sm" onClick={onRetry}>{t('state.retry')}</button>
        </div>
      );
    case 'done':
      break;
  }
  if (groups.length === 0) return <p class="cap" role="status">{t('pic.searchNone', { query: search.query })}</p>;
  const full = draft.length >= MAX_PICTURES;
  return (
    <>
      <p class="sr-only" role="status">{t('pic.results', { count: search.results.length })}</p>
      <ul class="res-grid">
        {groups.map((frames) => {
          const first = frames[0];
          if (!first) return null;
          const ids = frames.map((f) => f.publicId);
          const allIn = ids.every((id) => draft.includes(id));
          const room = MAX_PICTURES - draft.length >= ids.filter((id) => !draft.includes(id)).length;
          return (
            <li key={first.exerciseKey} class="res-card">
              <b class="cap res-title" lang="en">{first.title}</b>
              <div class="res-frames">
                {frames.map((f) => {
                  const on = draft.includes(f.publicId);
                  const frameName = f.frame === 'tension' ? t('pic.start') : t('pic.end');
                  return (
                    <button
                      key={f.publicId}
                      type="button"
                      class={`res-frame${on ? ' on' : ''}`}
                      aria-pressed={on}
                      aria-label={t('pic.frame', { frame: frameName, name: f.title })}
                      disabled={!on && full}
                      onClick={() => { onToggle(f.publicId); }}
                    >
                      <Picture cloudName={cloudName} publicId={f.publicId} size="thumb" alt="" />
                      <span class="res-label">
                        {on ? <Icon name="check" /> : null}
                        {frameName}
                      </span>
                    </button>
                  );
                })}
              </div>
              {frames.length > 1 ? (
                <button type="button" class="btn sm" disabled={allIn || !room} aria-label={allIn ? undefined : t('pic.addBothLabel', { name: first.title })} onClick={() => { onAddAll(ids); }}>
                  {allIn ? t('pic.bothAdded') : t('pic.addBoth')}
                </button>
              ) : null}
            </li>
          );
        })}
      </ul>
    </>
  );
}

// ---------------------------------------------------------------- video ----

interface VideoProps {
  readonly gymId: string;
  readonly exercise: ExerciseLike;
  readonly video: VideoRef | null;
  readonly media: MediaRepository;
  readonly online: boolean;
  readonly onSaved: (video: VideoRef | null) => void;
}

function sameVideo(a: VideoRef | null, b: VideoRef | null): boolean {
  return a !== null && b !== null && a.id === b.id && a.start === b.start && a.end === b.end;
}

function VideoTimes({ video }: { readonly video: VideoRef }) {
  const { t } = useI18n();
  const parts: string[] = [];
  if (video.start !== null) parts.push(t('vid.startsAt', { time: formatSeconds(video.start) }));
  if (video.end !== null) parts.push(t('vid.endsAt', { time: formatSeconds(video.end) }));
  return parts.length > 0 ? <span>{` · ${parts.join(' · ')}`}</span> : null;
}

function VideoPanel({ gymId, exercise, video, media, online, onSaved }: VideoProps) {
  const { t } = useI18n();
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState<'save' | 'remove' | null>(null);
  const [note, setNote] = useState<Note>(null);

  const typed = link.trim() !== '';
  const parsed = typed ? parseYouTubeLink(link) : null;
  const same = sameVideo(parsed, video);
  const open = video ? watchUrl(video) : null;

  const save = async () => {
    if (!parsed) return;
    setBusy('save');
    setNote(null);
    const result = await media.saveVideo(gymId, exercise.id, parsed, video !== null);
    setBusy(null);
    if (result.ok) {
      onSaved(parsed);
      setLink('');
      setNote({ tone: 'ok', key: 'vid.saved' });
    } else {
      setNote({ tone: 'err', key: saveFailureKey(result.failure) });
    }
  };

  const remove = async () => {
    setBusy('remove');
    setNote(null);
    const result = await media.removeVideo(gymId, exercise.id);
    setBusy(null);
    if (result.ok) {
      onSaved(null);
      setNote({ tone: 'ok', key: 'vid.removed' });
    } else {
      setNote({ tone: 'err', key: saveFailureKey(result.failure) });
    }
  };

  return (
    <section class="panel" aria-labelledby="vid-title">
      <h2 class="h2" id="vid-title">{t('vid.title')}</h2>
      {video ? (
        <div class="banner info">
          <Icon name="play" />
          <span class="grow">
            {t('vid.yours')}{' '}
            <span class="num">{t('vid.id', { id: video.id })}</span>
            <VideoTimes video={video} />
          </span>
          {open ? (
            <a class="btn sm" href={open} target="_blank" rel="noopener noreferrer">
              {t('vid.open')}
              <Icon name="external" />
              <span class="sr-only">{t('vid.newTab')}</span>
            </a>
          ) : null}
        </div>
      ) : (
        <div class="banner">
          <Icon name="info" />
          <span>{exercise.libraryVideo ? t('vid.library') : t('vid.none')}</span>
        </div>
      )}
      <div class="field">
        <label for="vid-link">{t('vid.paste')}</label>
        <input
          id="vid-link"
          class={`in${typed && !parsed ? ' bad' : ''}`}
          type="url"
          dir="ltr"
          inputMode="url"
          autoComplete="off"
          spellcheck={false}
          maxLength={LINK_MAX}
          placeholder="https://youtu.be/…"
          value={link}
          aria-invalid={typed && !parsed}
          aria-describedby="vid-hint vid-check"
          onInput={(event) => {
            setLink(event.currentTarget.value);
            setNote(null);
          }}
        />
        <span class="hint" id="vid-hint">{t('vid.pasteHint')}</span>
        <span id="vid-check" class="live-slot" role="status">
          {typed && parsed ? (
            <span class="okt">
              <Icon name="check" />
              <span>
                {same ? t('vid.same') : t('vid.ok', { id: parsed.id })}
                <VideoTimes video={parsed} />
              </span>
            </span>
          ) : null}
          {typed && !parsed ? (
            <span class="errt">
              <Icon name="alert" />
              <span>{t('vid.bad')}</span>
            </span>
          ) : null}
        </span>
      </div>
      <div class="acts-row">
        <button type="button" class="btn pri" disabled={!parsed || same || busy !== null || !online} onClick={() => void save()}>
          {busy === 'save' ? t('vid.saving') : t('vid.save')}
        </button>
        {video ? (
          <button type="button" class="btn danger" disabled={busy !== null || !online} onClick={() => void remove()}>
            {busy === 'remove' ? t('vid.saving') : t('vid.remove')}
          </button>
        ) : null}
      </div>
      {!online ? <p class="cap">{t('pic.offlineHint')}</p> : null}
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
        {note ? (
          <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
            <span>{t(note.key, { max: MAX_PICTURES })}</span>
          </div>
        ) : null}
      </div>
    </section>
  );
}

// ---------------------------------------------------------------- steps ----

interface DraftStep {
  /** Stable key while editing (a step has no id of its own). */
  readonly key: number;
  readonly ar: string;
  readonly en: string;
}

interface StepsProps {
  readonly gymId: string;
  readonly exercise: ExerciseLike;
  /** The app's built-in steps (empty for an exercise written into a plan). */
  readonly libSteps: readonly ExerciseStep[];
  readonly media: MediaRepository;
  readonly online: boolean;
  readonly onSaved: (hasSteps: boolean) => void;
  readonly onDirty: (dirty: boolean) => void;
}

type StepsLoad =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly steps: readonly ExerciseStep[] };

const cleanSteps = (steps: readonly ExerciseStep[]): ExerciseStep[] => steps.map((s) => ({ ar: cleanStepText(s.ar), en: cleanStepText(s.en) }));
const sameSteps = (a: readonly ExerciseStep[], b: readonly ExerciseStep[]) =>
  a.length === b.length && a.every((s, i) => { const o = b[i]; return o !== undefined && s.ar === o.ar && s.en === o.en; });

/** One saved step, as members see it: the text in each language it was written in. */
function StepText({ step }: { readonly step: ExerciseStep }) {
  return (
    <span class="step-read">
      {step.ar !== '' ? <span class="step-text" lang="ar" dir="rtl">{step.ar}</span> : null}
      {step.en !== '' ? <span class="step-text" lang="en" dir="ltr">{step.en}</span> : null}
    </span>
  );
}

function StepsPanel({ gymId, exercise, libSteps, media, online, onSaved, onDirty }: StepsProps) {
  const { t } = useI18n();
  const [load, setLoad] = useState<StepsLoad>({ state: 'loading' });
  const [mode, setMode] = useState<'view' | 'edit'>('view');
  const [draft, setDraft] = useState<readonly DraftStep[]>([]);
  const [base, setBase] = useState<readonly ExerciseStep[]>([]);
  const [saving, setSaving] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const [note, setNote] = useState<Note>(null);
  const [focus, setFocus] = useState<{ key: number; action: 'earlier' | 'later' } | null>(null);
  const keys = useRef(0);
  const listRef = useRef<HTMLOListElement>(null);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const token = useRef(0);

  const fetchSteps = async () => {
    const mine = ++token.current;
    setLoad({ state: 'loading' });
    const result = await media.steps(gymId, exercise.id);
    if (mine !== token.current) return;
    setLoad(result.ok ? { state: 'ready', steps: result.value } : { state: 'failed', failure: result.failure });
  };
  useEffect(() => {
    void fetchSteps();
    return () => { token.current++; };
  }, [media, gymId, exercise.id]);

  const saved = load.state === 'ready' ? load.steps : [];
  const asDraft = (steps: readonly ExerciseStep[]): DraftStep[] => steps.map((s) => ({ key: ++keys.current, ar: s.ar, en: s.en }));
  const plain = (list: readonly DraftStep[]): ExerciseStep[] => list.map((d) => ({ ar: d.ar, en: d.en }));

  const editing = mode === 'edit';
  const problem = editing ? stepsProblem(plain(draft)) : null;
  const dirty = editing && !sameSteps(cleanSteps(plain(draft)), base);
  useEffect(() => {
    onDirty(dirty);
    return () => { onDirty(false); };
  }, [dirty, onDirty]);

  // Keep keyboard focus on the moved step's button.
  useEffect(() => {
    if (!focus || !listRef.current) return;
    const item = [...listRef.current.querySelectorAll<HTMLElement>('[data-step]')].find((el) => el.dataset.step === String(focus.key));
    const wanted = item?.querySelector<HTMLButtonElement>(`[data-act="${focus.action}"]`);
    const other = item?.querySelector<HTMLButtonElement>(`[data-act="${focus.action === 'earlier' ? 'later' : 'earlier'}"]`);
    (wanted && !wanted.disabled ? wanted : other)?.focus();
    setFocus(null);
  }, [focus, draft]);

  const startEdit = () => {
    // The gym's steps, else the app's (so they can be adjusted rather than retyped).
    const from = saved.length > 0 ? saved : libSteps;
    setBase(cleanSteps(from));
    setDraft(asDraft(from));
    setNote(null);
    setMode('edit');
  };
  const cancel = () => {
    setMode('view');
    setNote(null);
    headingRef.current?.focus();
  };
  const change = (next: readonly DraftStep[]) => {
    setDraft(next);
    setNote(null);
  };
  const move = (index: number, by: -1 | 1) => {
    const to = index + by;
    const item = draft[index];
    if (!item || to < 0 || to >= draft.length) return;
    const next = [...draft];
    next.splice(index, 1);
    next.splice(to, 0, item);
    change(next);
    setFocus({ key: item.key, action: by < 0 ? 'earlier' : 'later' });
  };
  const edit = (key: number, patch: Partial<Pick<DraftStep, 'ar' | 'en'>>) => {
    change(draft.map((d) => (d.key === key ? { ...d, ...patch } : d)));
  };

  const persist = async (list: readonly ExerciseStep[], done: MessageKey) => {
    setSaving(true);
    setNote(null);
    const result = await media.saveSteps(gymId, exercise.id, list);
    setSaving(false);
    if (!result.ok) {
      setNote({ tone: 'err', key: saveFailureKey(result.failure) });
      return false;
    }
    const clean = cleanSteps(list);
    setLoad({ state: 'ready', steps: clean });
    setMode('view');
    setNote({ tone: 'ok', key: done });
    onSaved(clean.length > 0);
    headingRef.current?.focus();
    return true;
  };

  const full = draft.length >= STEPS_MAX;
  const problemKey: MessageKey | null = problem === 'too_many' ? 'steps.max' : problem === 'too_long' ? 'steps.tooLong' : problem === 'empty_step' ? 'steps.emptyStep' : null;
  const hasLib = libSteps.length > 0;
  const noteSlot = (
    <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
      {note ? (
        <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}>
          <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
          <span>{t(note.key, { max: STEPS_MAX })}</span>
        </div>
      ) : null}
    </div>
  );

  return (
    <section class="panel" aria-labelledby="steps-title">
      <div class="row-between">
        <h2 class="h2" id="steps-title" ref={headingRef} tabIndex={-1}>
          {t('steps.title')}
          {editing ? <> <span class="cap num">{t('steps.count', { count: draft.length, max: STEPS_MAX })}</span></> : null}
        </h2>
        <div class="acts-row">
          {editing ? (
            <>
              <button type="button" class="btn sm ghost" onClick={cancel} disabled={saving}>{t('steps.cancel')}</button>
              <button
                type="button"
                class="btn pri sm"
                onClick={() => void persist(draft.map((d) => ({ ar: d.ar, en: d.en })), 'steps.saved')}
                disabled={!dirty || problem !== null || saving || !online}
                aria-describedby={!online ? 'steps-offline' : undefined}
              >
                {saving ? t('steps.saving') : t('steps.save')}
              </button>
            </>
          ) : load.state === 'ready' ? (
            <>
              {saved.length > 0 ? (
                <button type="button" class="btn sm danger" onClick={() => { setConfirm(true); }} disabled={saving || !online}>
                  {hasLib ? t('steps.useApp') : t('steps.removeOwn')}
                </button>
              ) : null}
              <button type="button" class="btn sm" onClick={startEdit} disabled={saving}>
                <Icon name="pencil" />
                {saved.length > 0 || !hasLib ? t('steps.edit') : t('steps.editOwn')}
              </button>
            </>
          ) : null}
        </div>
      </div>
      {!online && editing ? <p class="cap" id="steps-offline">{t('pic.offlineHint')}</p> : null}

      {load.state === 'loading' ? <LoadingView /> : null}
      {load.state === 'failed' ? <ErrorView failure={load.failure} onRetry={() => void fetchSteps()} /> : null}

      {load.state === 'ready' && !editing ? (
        <>
          {saved.length > 0 ? (
            <>
              <p class="cap">{t('steps.hintYours')}</p>
              <ol class="step-list" aria-label={t('steps.title')}>
                {saved.map((step, i) => (
                  <li key={i} class="step-card"><b class="cap">{t('steps.label', { n: i + 1 })}</b><StepText step={step} /></li>
                ))}
              </ol>
            </>
          ) : hasLib ? (
            <>
              <p class="cap">{t('steps.appCaption')}</p>
              <ol class="step-list" aria-label={t('steps.title')}>
                {libSteps.map((step, i) => (
                  <li key={i} class="step-card"><b class="cap">{t('steps.label', { n: i + 1 })}</b><StepText step={step} /></li>
                ))}
              </ol>
            </>
          ) : (
            <div class="drop pic-empty">
              <b>{t('steps.none')}</b>
              <span class="cap">{t('steps.noneBody')}</span>
            </div>
          )}
          {noteSlot}
        </>
      ) : null}

      {load.state === 'ready' && editing ? (
        <>
          <p class="cap">{t('steps.editorHint')}</p>
          {draft.length === 0 ? (
            <div class="drop pic-empty"><span class="cap">{t('steps.editorEmpty')}</span></div>
          ) : (
            <ol class="step-list" ref={listRef} aria-label={t('steps.title')}>
              {draft.map((d, i) => {
                const n = i + 1;
                return (
                  <li key={d.key} class="step-card" data-step={d.key}>
                    <div class="row-between">
                      <b class="h3">{t('steps.label', { n })}</b>
                      <div class="acts-row">
                        <button type="button" class="ib" data-act="earlier" aria-label={t('steps.earlier', { n })} disabled={i === 0 || saving} onClick={() => { move(i, -1); }}>
                          <Icon name="chevronUp" />
                        </button>
                        <button type="button" class="ib" data-act="later" aria-label={t('steps.later', { n })} disabled={i === draft.length - 1 || saving} onClick={() => { move(i, 1); }}>
                          <Icon name="chevronDown" />
                        </button>
                        <button type="button" class="ib danger" aria-label={t('steps.remove', { n })} disabled={saving} onClick={() => { change(draft.filter((x) => x.key !== d.key)); headingRef.current?.focus(); }}>
                          <Icon name="close" />
                        </button>
                      </div>
                    </div>
                    <div class="field">
                      <label for={`step-ar-${d.key}`}>{t('steps.arLabel', { n })}</label>
                      <textarea id={`step-ar-${d.key}`} class="in step-in" lang="ar" dir="rtl" rows={3} maxLength={STEP_MAX_LENGTH} value={d.ar} onInput={(e) => { edit(d.key, { ar: e.currentTarget.value }); }} />
                    </div>
                    <div class="field">
                      <label for={`step-en-${d.key}`}>{t('steps.enLabel', { n })}</label>
                      <textarea id={`step-en-${d.key}`} class="in step-in" lang="en" dir="ltr" rows={3} maxLength={STEP_MAX_LENGTH} value={d.en} onInput={(e) => { edit(d.key, { en: e.currentTarget.value }); }} />
                    </div>
                  </li>
                );
              })}
            </ol>
          )}
          <div class="acts-row">
            <button type="button" class="btn sm" disabled={full || saving} aria-describedby={full ? 'steps-full' : undefined} onClick={() => { change([...draft, { key: ++keys.current, ar: '', en: '' }]); }}>
              <Icon name="plus" />
              {t('steps.add')}
            </button>
            {full ? <span class="cap" id="steps-full">{t('steps.max', { max: STEPS_MAX })}</span> : null}
          </div>
          {dirty && !note ? <p class="live" role="status">{t('steps.unsaved')}</p> : null}
          <div class="live-slot" role="alert">
            {problemKey ? (
              <span class="errt"><Icon name="alert" /><span>{t(problemKey, { max: problem === 'too_long' ? STEP_MAX_LENGTH : STEPS_MAX })}</span></span>
            ) : null}
          </div>
          {noteSlot}
        </>
      ) : null}

      {confirm ? (
        <ConfirmDialog
          title={hasLib ? t('steps.useAppTitle') : t('steps.removeOwn')}
          body={hasLib ? t('steps.useAppBody') : t('steps.removeOwnBody')}
          action={hasLib ? t('steps.useApp') : t('steps.removeOwn')}
          onClose={() => { setConfirm(false); }}
          onConfirm={() => {
            setConfirm(false);
            void persist([], hasLib ? 'steps.removed' : 'steps.removedNone');
          }}
        />
      ) : null}
    </section>
  );
}
