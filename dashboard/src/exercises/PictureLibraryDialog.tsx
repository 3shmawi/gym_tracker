import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { Picture } from '../ui/Picture';
import { ErrorView, LoadingView } from '../ui/states';
import type { MediaRepository } from './media';
import { EQUIPMENT_KINDS, searchCatalog, MUSCLE_GROUPS, type CatalogExercise, type EquipmentKind, type MuscleGroup } from './pictureSearch';
import { MAX_PICTURES } from './pictures';
import type { CatalogPicture } from './types';

const SEARCH_MAX = 120;
const PAGE = 48;

type Load =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly catalog: readonly CatalogExercise[] };

interface Props {
  readonly media: MediaRepository;
  readonly cloudName: string | null;
  readonly online: boolean;
  readonly initialQuery: string;
  readonly draft: readonly string[];
  readonly onToggle: (publicId: string) => void;
  readonly onAddAll: (publicIds: readonly string[]) => void;
  /** The titles of the library's pictures, once loaded (the page names the chosen ones with them). */
  readonly onTitles?: (pictures: readonly CatalogPicture[]) => void;
  /** Closes the library and goes to "Upload your own picture"; left out when uploads are not there. */
  readonly onUpload?: (() => void) | undefined;
  readonly onClose: () => void;
}

interface CardProps {
  readonly exercise: CatalogExercise;
  readonly cloudName: string | null;
  readonly draft: readonly string[];
  readonly large: boolean;
  readonly onToggle: (publicId: string) => void;
  readonly onAddAll: (publicIds: readonly string[]) => void;
  readonly onView: () => void;
}

/** One exercise: its two frames as toggles, "Add both", and (in the list) "View large". The large view shows the frames big. */
function LibraryCard({ exercise, cloudName, draft, large, onToggle, onAddAll, onView }: CardProps) {
  const { t } = useI18n();
  const full = draft.length >= MAX_PICTURES;
  const ids = exercise.frames.map((f) => f.publicId);
  const allIn = ids.every((id) => draft.includes(id));
  const room = MAX_PICTURES - draft.length >= ids.filter((id) => !draft.includes(id)).length;
  const frameName = (f: CatalogPicture) => (f.frame === 'tension' ? t('pic.start') : t('pic.end'));
  const addBoth =
    exercise.frames.length > 1 ? (
      <button type="button" class="btn sm" disabled={allIn || !room} aria-label={allIn ? undefined : t('pic.addBothLabel', { name: exercise.title })} onClick={() => { onAddAll(ids); }}>
        {allIn ? t('pic.bothAdded') : t('pic.addBoth')}
      </button>
    ) : null;

  if (large) {
    return (
      <div class="stack-sm">
        <h3 class="h3 res-title" lang="en">{exercise.title}</h3>
        <div class="acts-row">
          {exercise.frames.map((f) => {
            const on = draft.includes(f.publicId);
            return (
              <button
                key={f.publicId}
                type="button"
                class="btn sm"
                aria-pressed={on}
                aria-label={t('pic.frame', { frame: frameName(f), name: f.title })}
                disabled={!on && full}
                onClick={() => { onToggle(f.publicId); }}
              >
                {on ? <Icon name="check" /> : null}
                {frameName(f)}
              </button>
            );
          })}
          {addBoth}
        </div>
        <div class="piclib-large">
          {exercise.frames.map((f) => (
            <figure key={f.publicId} class="piclib-fig">
              <Picture cloudName={cloudName} publicId={f.publicId} size="large" alt="" />
              <figcaption class="cap">{frameName(f)}</figcaption>
            </figure>
          ))}
        </div>
      </div>
    );
  }

  return (
    <li class="res-card">
      <b class="cap res-title" lang="en">{exercise.title}</b>
      <div class="res-frames">
        {exercise.frames.map((f) => {
          const on = draft.includes(f.publicId);
          return (
            <button
              key={f.publicId}
              type="button"
              class={`res-frame${on ? ' on' : ''}`}
              aria-pressed={on}
              aria-label={t('pic.frame', { frame: frameName(f), name: f.title })}
              disabled={!on && full}
              onClick={() => { onToggle(f.publicId); }}
            >
              <Picture cloudName={cloudName} publicId={f.publicId} size="thumb" alt="" />
              <span class="res-label">
                {on ? <Icon name="check" /> : null}
                {frameName(f)}
              </span>
            </button>
          );
        })}
      </div>
      {addBoth}
      <button type="button" class="btn sm ghost" data-view={exercise.exerciseKey} aria-label={t('piclib.viewLargeLabel', { name: exercise.title })} onClick={onView}>
        {t('piclib.viewLarge')}
      </button>
    </li>
  );
}

/** The full-screen picture library: filters, live forgiving search, big preview. Picking edits the page's draft list. */
export function PictureLibraryDialog({ media, cloudName, online, initialQuery, draft, onToggle, onAddAll, onTitles, onUpload, onClose }: Props) {
  const { t } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [query, setQuery] = useState(initialQuery);
  const [muscle, setMuscle] = useState<MuscleGroup | null>(null);
  const [equipment, setEquipment] = useState<EquipmentKind | null>(null);
  const [shown, setShown] = useState(PAGE);
  const [opened, setOpened] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const lastOpened = useRef<string | null>(null);
  const titles = useRef(onTitles);
  titles.current = onTitles;

  useEffect(() => {
    let alive = true;
    setLoad({ state: 'loading' });
    void media.catalog().then((result) => {
      if (!alive) return;
      if (!result.ok) {
        setLoad({ state: 'failed', failure: result.failure });
        return;
      }
      setLoad({ state: 'ready', catalog: result.value });
      titles.current?.(result.value.flatMap((e) => e.frames));
    });
    return () => {
      alive = false;
    };
  }, [media, attempt]);

  const catalog = load.state === 'ready' ? load.catalog : null;
  const { results, closest, unfiltered } = useMemo(() => searchCatalog(catalog ?? [], query, muscle, equipment), [catalog, query, muscle, equipment]);
  useEffect(() => { setShown(PAGE); }, [query, muscle, equipment]);

  // Back from the large view: focus returns to that card's "View large" button.
  useLayoutEffect(() => {
    if (opened !== null || lastOpened.current === null) return;
    const key = lastOpened.current;
    lastOpened.current = null;
    [...document.querySelectorAll<HTMLElement>('[data-view]')].find((el) => el.dataset.view === key)?.focus();
  }, [opened]);

  const clear = () => {
    setQuery('');
    setMuscle(null);
    setEquipment(null);
  };
  const open = (key: string) => {
    lastOpened.current = key;
    setOpened(key);
  };
  const full = draft.length >= MAX_PICTURES;
  const current = opened !== null ? catalog?.find((e) => e.exerciseKey === opened) : undefined;

  const chips = <V extends string>(label: string, values: readonly V[], selected: V | null, set: (v: V | null) => void, name: (v: V) => string) => (
    <div class="chips" role="group" aria-label={label}>
      <button type="button" class="chip" aria-pressed={selected === null} onClick={() => { set(null); }}>{t('piclib.all')}</button>
      {values.map((v) => (
        <button key={v} type="button" class="chip" aria-pressed={selected === v} onClick={() => { set(selected === v ? null : v); }}>{name(v)}</button>
      ))}
    </div>
  );

  // Ways on when the search does not have it: everything, or their own picture.
  const waysOn = (
    <div class="acts-row">
      <button type="button" class="btn sm" onClick={() => { clear(); document.querySelector<HTMLElement>('#piclib-search')?.focus(); }}>{t('piclib.clear')}</button>
      {onUpload ? (
        <button type="button" class="btn sm" onClick={onUpload}>
          <Icon name="image" />
          {t('up.title')}
        </button>
      ) : null}
    </div>
  );

  const body = () => {
    if (load.state === 'loading') return <LoadingView />;
    if (load.state === 'failed') {
      if (!online) {
        return (
          <div class="stack-sm">
            <p class="cap" role="status">{t('pic.searchOffline')}</p>
            <button type="button" class="btn sm" onClick={() => { setAttempt((n) => n + 1); }}>{t('state.retry')}</button>
          </div>
        );
      }
      return <ErrorView failure={load.failure} onRetry={() => { setAttempt((n) => n + 1); }} />;
    }
    if (current) {
      return (
        <div class="stack-sm">
          <button type="button" class="btn sm ghost piclib-back" onClick={() => { setOpened(null); }}>
            <span class="flip"><Icon name="chevronLeft" /></span>
            {t('piclib.back')}
          </button>
          <LibraryCard exercise={current} cloudName={cloudName} draft={draft} large onToggle={onToggle} onAddAll={onAddAll} onView={() => undefined} />
        </div>
      );
    }
    return (
      <div class="stack-sm">
        <p class="sr-only" role="status">{t('piclib.count', { count: results.length })}</p>
        {results.length === 0 ? (
          <div class="drop pic-empty piclib-empty">
            <b>{query.trim() === '' ? t('piclib.noneFilters') : t('piclib.none', { query: query.trim() })}</b>
            {unfiltered > 0 ? (
              <>
                <span class="cap">{t('piclib.noneFiltered', { count: unfiltered })}</span>
                <button type="button" class="btn pri sm" onClick={() => { setMuscle(null); setEquipment(null); }}>{t('piclib.clearFilters')}</button>
              </>
            ) : null}
            <span class="cap">{t(onUpload ? 'piclib.noneHint' : 'piclib.noneHintNoUpload')}</span>
            {waysOn}
          </div>
        ) : (
          <>
            {closest ? <p class="cap">{t('piclib.closest', { query: query.trim() })}</p> : null}
            <ul class="res-grid">
              {results.slice(0, shown).map((e) => (
                <LibraryCard key={e.exerciseKey} exercise={e} cloudName={cloudName} draft={draft} large={false} onToggle={onToggle} onAddAll={onAddAll} onView={() => { open(e.exerciseKey); }} />
              ))}
            </ul>
            {results.length > shown ? (
              <div>
                <button type="button" class="btn" onClick={() => { setShown((n) => n + PAGE); }}>{t('piclib.more', { count: results.length - shown })}</button>
              </div>
            ) : null}
            {query.trim() !== '' || muscle !== null || equipment !== null ? (
              <div class="stack-xs piclib-more">
                <span class="cap">{t('piclib.notIt')}</span>
                {waysOn}
              </div>
            ) : null}
          </>
        )}
        {cloudName ? <p class="cap">{t('ex.credit')}</p> : null}
      </div>
    );
  };

  return (
    <Dialog titleId="piclib-title" className="full piclib" initialFocus="#piclib-search" onClose={onClose}>
      <div class="piclib-head">
        <h2 id="piclib-title" class="h2">{t('piclib.title')}</h2>
        <span class="sp" />
        <button type="button" class="ib" aria-label={t('piclib.close')} onClick={onClose}>
          <Icon name="close" />
        </button>
      </div>
      <div class="piclib-filters">
        <div class="field">
          <label for="piclib-search">{t('piclib.searchLabel')}</label>
          <input id="piclib-search" class="in" type="search" maxLength={SEARCH_MAX} value={query} onInput={(event) => { setQuery(event.currentTarget.value); }} />
        </div>
        {chips(t('piclib.muscleLabel'), MUSCLE_GROUPS, muscle, setMuscle, (m) => t(`piclib.m.${m}`))}
        {chips(t('piclib.equipLabel'), EQUIPMENT_KINDS, equipment, setEquipment, (e) => t(`piclib.e.${e}`))}
      </div>
      <div class="piclib-body">{body()}</div>
      <div class="piclib-foot">
        <span class="cap" role="status">{t('piclib.chosen', { count: draft.length, max: MAX_PICTURES })}</span>
        {full ? <span class="cap">{t('pic.full', { max: MAX_PICTURES })}</span> : null}
        <span class="sp" />
        <button type="button" class="btn pri" onClick={onClose}>{t('piclib.done')}</button>
      </div>
    </Dialog>
  );
}
