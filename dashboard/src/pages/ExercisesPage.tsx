import { useState } from 'preact/hooks';
import { linkHandler, navigate, pathOf, type Route } from '../app/router';
import { cleanName } from '../core/text';
import { asListed, matchesQuery } from '../exercises/catalog';
import { LIBRARY } from '../exercises/library';
import { gymExerciseLike, nextPosition, type GymSectionsData, type GymSectionsRepository } from '../exercises/gymSections';
import { arrangeForGym } from '../exercises/sections';
import type { MediaRepository } from '../exercises/media';
import type { ExerciseLike, GymMedia } from '../exercises/types';
import { useCustomExercises, useGymMedia } from '../exercises/useGymMedia';
import { useGymSections } from '../exercises/useGymSections';
import type { ManagedGym } from '../gyms/gyms';
import { can } from '../gyms/permissions';
import { useI18n, type I18n } from '../i18n';
import { Icon } from '../ui/icons';
import { NewExerciseDialog } from '../ui/GymExerciseForm';
import { ExerciseThumb } from '../ui/Picture';
import { arrangedTitle, groupTitle } from '../ui/sectionTitle';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';

type Tab = 'all' | 'mine' | 'no_video' | 'no_pictures';
const TABS: readonly Tab[] = ['all', 'mine', 'no_pictures', 'no_video'];
const SEARCH_MAX = 60;
const LISTED = LIBRARY.map(asListed);

const hasMine = (media: GymMedia, e: ExerciseLike) => media.pictures.has(e.id) || media.videos.has(e.id);
const hasNoVideo = (media: GymMedia, e: ExerciseLike) => !media.videos.has(e.id) && !e.libraryVideo;
const inTab = (media: GymMedia, e: ExerciseLike, tab: Tab) =>
  tab === 'all' || (tab === 'mine' ? hasMine(media, e) : tab === 'no_pictures' ? !media.pictures.has(e.id) : hasNoVideo(media, e));

/** Both names, the one of the page's language first. */
export function exerciseNames(lang: I18n['lang'], e: Pick<ExerciseLike, 'en' | 'ar'>): { primary: string; secondary: string; secondaryLang: 'en' | 'ar' } {
  return lang === 'ar' ? { primary: e.ar, secondary: e.en, secondaryLang: 'en' } : { primary: e.en, secondary: e.ar, secondaryLang: 'ar' };
}

export function ExercisesPage({ gym, media, sections, cloudName }: { readonly gym: ManagedGym; readonly media: MediaRepository; readonly sections: GymSectionsRepository; readonly cloudName: string | null }) {
  const { t, lang } = useI18n();
  const { data, reload } = useGymMedia(media, gym.id);
  const custom = useCustomExercises(media, gym.id);
  const gs = useGymSections(sections, gym.id);
  const [tab, setTab] = useState<Tab>('all');
  const [query, setQuery] = useState('');
  // "Hidden" starts collapsed; every other section open.
  const [closed, setClosed] = useState<ReadonlySet<string>>(new Set(['hidden']));
  const [creating, setCreating] = useState(false);
  const manage: Route = { name: 'exerciseSections', gymId: gym.id };
  const canManage = can(gym, 'templates_exercises');

  const head = (
    <div class="stack-sm">
      <h1 class="h1">{t('ex.title')}</h1>
      <p class="sub">{t('ex.subtitle')}</p>
    </div>
  );
  if (data.state === 'loading') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <LoadingView />
      </section>
    );
  }
  if (data.state === 'failed') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <ErrorView failure={data.failure} onRetry={() => void reload()} />
      </section>
    );
  }

  const m = data.media;
  const needle = cleanName(query);
  // The library, then what members wrote into plans (and that has media already).
  const own = (custom ?? []).filter((e) => e.custom);
  // The gym's own sections are optional: when they cannot load the page is the phase 1 list, with a retry.
  const gymData: GymSectionsData | null = gs.state.state === 'ready' ? gs.state.data : null;
  const gymItems = (gymData?.exercises ?? []).filter((e) => !e.archived).map(gymExerciseLike);
  const all = [...LISTED, ...own, ...gymItems];
  const rows = all.filter((e) => inTab(m, e, tab) && matchesQuery(e, needle));
  const withPictures = all.filter((e) => m.pictures.has(e.id)).length;
  const withVideo = all.filter((e) => m.videos.has(e.id)).length;
  const countOf = (k: Tab) => all.filter((e) => inTab(m, e, k)).length;
  const tabLabel: Record<Tab, string> = { all: t('ex.tabAll'), mine: t('ex.tabMine'), no_video: t('ex.tabNoVideo'), no_pictures: t('ex.tabNoPictures') };

  const row = (e: ExerciseLike) => {
    const names = exerciseNames(lang, e);
    const pics = m.pictures.get(e.id) ?? [];
    const video = m.videos.has(e.id) ? 'yours' : e.libraryVideo ? 'library' : 'none';
    const route: Route = { name: 'exercise', gymId: gym.id, exerciseId: e.id };
    return (
      <li key={e.id}>
        <a class="panel ex-row" href={pathOf(route)} onClick={linkHandler(route)}>
          <ExerciseThumb cloudName={cloudName} cover={pics[0]} />
          <span class="meta">
            <b>{names.primary}</b>
            <span class="cap">
              <span lang={names.secondaryLang}>{names.secondary}</span>
              {e.custom || e.gym ? ' ' : null}
              {e.custom ? <span class="badge own">{t('plan.ownExercise')}</span> : null}
              {e.gym ? <span class="badge own">{t('gs.gymBadge')}</span> : null}
            </span>
          </span>
          <span class="badges ex-badges">
            <span class={`badge${pics.length > 0 ? ' keep' : ''}`}>
              {pics.length === 0 ? t('ex.picsApp') : pics.length === 1 ? t('ex.picsOne') : t('ex.picsMany', { count: pics.length })}
            </span>
            <span class={`badge${video === 'yours' ? ' keep' : video === 'none' ? ' warn' : ''}`}>
              {video === 'yours' ? t('ex.videoYours') : video === 'library' ? t('ex.videoLibrary') : t('ex.videoNone')}
            </span>
            {m.steps.has(e.id) ? <span class="badge keep">{t('ex.stepsYours')}</span> : null}
          </span>
          <span class="flip" aria-hidden="true"><Icon name="chevronRight" /></span>
        </a>
      </li>
    );
  };
  // A gym section with nothing in it still shows (so it can be found and deleted) unless something is searched or filtered.
  const arranged = arrangeForGym(rows, gymData, { keepEmptyGym: needle === '' && tab === 'all' });
  const jump = (id: string) => {
    setClosed((prev) => {
      if (!prev.has(id)) return prev;
      const next = new Set(prev);
      next.delete(id);
      return next;
    });
    setTimeout(() => {
      // jsdom has no scrollIntoView.
      // eslint-disable-next-line @typescript-eslint/no-unnecessary-condition
      document.getElementById(`ex-sec-${id}`)?.scrollIntoView?.({ block: 'start', behavior: 'smooth' });
    }, 0);
  };

  const empty =
    needle !== '' ? (
      <StateBlock icon="search" title={t('ex.noMatchTitle', { query: needle })}>
        <p class="sub">{t('ex.noMatchBody')}</p>
        <button type="button" class="btn" onClick={() => { setQuery(''); }}>{t('ex.clearSearch')}</button>
      </StateBlock>
    ) : (
      <StateBlock icon="dumbbell" title={t('ex.noneHereTitle')}>
        <p class="sub">{t('ex.noneHereBody')}</p>
        <button type="button" class="btn" onClick={() => { setTab('all'); }}>{t('ex.showAll')}</button>
      </StateBlock>
    );

  return (
    <section class="stack" data-gym={gym.id}>
      {head}
      {canManage ? (
        <div class="toolbar">
          <button type="button" class="btn pri" data-guide-target="add-exercise" disabled={gymData === null} onClick={() => { setCreating(true); }}>
            <Icon name="plus" />
            {t('gs.newExercise')}
          </button>
          <a class="btn" href={pathOf(manage)} onClick={linkHandler(manage)}>{t('gs.manage')}</a>
        </div>
      ) : null}
      {gs.state.state === 'failed' ? (
        <div class="banner err" role="alert">
          <Icon name="alert" />
          <span>{t('gs.loadFailed')}</span>
          <button type="button" class="btn sm" onClick={() => void gs.reload()}>{t('gs.retry')}</button>
        </div>
      ) : null}
      <div class="toolbar">
        <div class="field search">
          <label class="sr-only" for="exercise-search">{t('ex.search')}</label>
          <input
            id="exercise-search"
            class="in"
            type="search"
            placeholder={t('ex.search')}
            maxLength={SEARCH_MAX}
            value={query}
            onInput={(event) => { setQuery(event.currentTarget.value); }}
          />
        </div>
        <div class="seg" role="group" aria-label={t('ex.show')}>
          {TABS.map((k) => (
            <button key={k} type="button" class={tab === k ? 'on' : ''} aria-pressed={tab === k} onClick={() => { setTab(k); }}>
              {tabLabel[k]} <span class="num">{countOf(k)}</span>
            </button>
          ))}
        </div>
      </div>
      <p class="cap" role="status">
        {t('ex.summary', { shown: rows.length, total: all.length, pictures: withPictures, videos: withVideo })}
      </p>
      {rows.length > 0 && arranged.length > 1 ? (
        <nav class="chips" aria-label={t('ex.jumpTo')}>
          {arranged.map((sec) => (
            <button key={sec.key} type="button" class="chip" onClick={() => { jump(sec.key); }}>
              {arrangedTitle(t, lang, sec)} <span class="num">{sec.items.length}</span>
            </button>
          ))}
        </nav>
      ) : null}

      {rows.length === 0 ? (
        <div class="panel">{empty}</div>
      ) : (
        <div class="stack">
          {arranged.map((sec) => {
            const pictures = sec.items.filter((e) => m.pictures.has(e.id)).length;
            const videos = sec.items.filter((e) => m.videos.has(e.id)).length;
            // Sub-headings show when a section has several groups, or one of the gym's own sub-sections.
            const headed = sec.groups.length > 1 || sec.groups.some((g) => g.heading.kind === 'gym');
            return (
              <details
                key={sec.key}
                class="ex-sec"
                id={`ex-sec-${sec.key}`}
                open={needle !== '' || !closed.has(sec.key)}
                onToggle={(event) => {
                  if (needle !== '') return;
                  const isOpen = event.currentTarget.open;
                  setClosed((prev) => {
                    if (prev.has(sec.key) === !isOpen) return prev;
                    const next = new Set(prev);
                    if (isOpen) next.delete(sec.key);
                    else next.add(sec.key);
                    return next;
                  });
                }}
              >
                <summary>
                  <h2 class="h2 ex-sec-title">{arrangedTitle(t, lang, sec)}</h2>
                  <span class="cap">{t('ex.sectionCount', { count: sec.items.length, pictures, videos })}</span>
                </summary>
                {sec.kind === 'hidden' ? <p class="cap">{t('gs.hiddenNote')}</p> : null}
                {sec.kind === 'gym' && sec.items.length === 0 && sec.groups.length === 0 ? <p class="cap">{t('gs.sectionEmpty')}</p> : null}
                {sec.kind !== 'hidden' && sec.groups.length > 0 ? (
                  sec.groups.map((g) => {
                    const title = headed ? groupTitle(t, lang, g) : null;
                    return (
                      <div key={g.key} class="ex-group">
                        {title ? <h3 class="ex-sub">{title}</h3> : null}
                        {g.items.length === 0 ? <p class="cap">{t('gs.sectionEmpty')}</p> : <ul class="ex-list">{g.items.map(row)}</ul>}
                      </div>
                    );
                  })
                ) : sec.items.length > 0 ? (
                  <ul class="ex-list">{sec.items.map(row)}</ul>
                ) : null}
              </details>
            );
          })}
        </div>
      )}
      <p class="cap">{t('ex.note')}</p>
      {cloudName ? <p class="cap">{t('ex.credit')}</p> : null}
      {creating && gymData ? (
        <NewExerciseDialog
          sections={gymData.sections}
          manage={manage}
          onClose={() => { setCreating(false); }}
          onCreate={async (input) => {
            const position = nextPosition(gymData.exercises.filter((e) => e.sectionId === input.sectionId), 10_000);
            const result = await sections.addExercise(gym.id, input, gymData.sections, position);
            if (!result.ok) return result.failure;
            setCreating(false);
            navigate({ name: 'exercise', gymId: gym.id, exerciseId: result.value });
            return null;
          }}
        />
      ) : null}
    </section>
  );
}
