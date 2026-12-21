import { useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { Picture } from '../ui/Picture';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { ErrorView, LoadingView } from '../ui/states';
import type { MediaRepository } from './media';
import type { ShelfPicture } from './types';
import { SHELF_MAX, uploadFailureKey } from './upload';

// "Your pictures": the gym's shelf (docs/designs/gym_uploaded_pictures.md §10).
// Newest first; add one to the exercise's list, or delete it for good.

type Load =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly pictures: readonly ShelfPicture[] };

interface Props {
  readonly gymId: string;
  readonly media: MediaRepository;
  readonly cloudName: string | null;
  readonly online: boolean;
  /** Bumped when an upload finished: the shelf reloads. */
  readonly refreshKey: number;
  /** The edited list, for "In the list" and "The list is full". */
  readonly draft: readonly string[];
  readonly listFull: boolean;
  readonly onAdd: (publicId: string) => void;
  /** A picture was deleted for good (it left every list). */
  readonly onDeleted: (publicId: string) => void;
}

export function ShelfTab({ gymId, media, cloudName, online, refreshKey, draft, listFull, onAdd, onDeleted }: Props) {
  const { t } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [asking, setAsking] = useState<ShelfPicture | null>(null);
  const [deleting, setDeleting] = useState(false);
  const [note, setNote] = useState<{ readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null>(null);
  const token = useRef(0);
  const first = useRef(true);

  const fetchShelf = async (quiet: boolean) => {
    const mine = ++token.current;
    if (!quiet) setLoad({ state: 'loading' });
    const result = await media.listShelf(gymId);
    if (mine !== token.current) return;
    if (result.ok) setLoad({ state: 'ready', pictures: result.value });
    else setLoad((old) => (quiet && old.state === 'ready' ? old : { state: 'failed', failure: result.failure }));
  };

  useEffect(() => {
    // The first load shows the skeleton; a reload after an upload keeps the grid on screen.
    const quiet = !first.current;
    first.current = false;
    void fetchShelf(quiet);
    return () => {
      token.current++;
    };
  }, [media, gymId, refreshKey]);

  const confirmDelete = async () => {
    const target = asking;
    if (!target) return;
    setAsking(null);
    setDeleting(true);
    setNote(null);
    const result = await media.deletePicture(target.id);
    setDeleting(false);
    // Already gone (404) counts as deleted for this page: take it off the shelf and the list.
    if (result.ok || result.failure.kind === 'not_found') {
      setLoad((old) => (old.state === 'ready' ? { state: 'ready', pictures: old.pictures.filter((p) => p.id !== target.id) } : old));
      onDeleted(target.publicId);
      setNote(result.ok ? { tone: 'ok', key: 'up.deleted' } : { tone: 'err', key: 'up.errGone' });
    } else {
      setNote({ tone: 'err', key: uploadFailureKey(result.failure) });
    }
  };

  if (load.state === 'loading') return <LoadingView />;
  if (load.state === 'failed') return <ErrorView failure={load.failure} onRetry={() => void fetchShelf(false)} />;
  const pictures = load.pictures;

  return (
    <div class="stack-sm shelf">
      <p class="cap num" role="status">{t('up.shelfCount', { count: pictures.length, max: SHELF_MAX })}</p>
      {!online ? <p class="cap">{t('up.shelfOffline')}</p> : null}
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
        {note ? (
          <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
            <span>{t(note.key)}</span>
          </div>
        ) : null}
      </div>
      {pictures.length === 0 ? (
        <div class="drop pic-empty">
          <b>{t('up.shelfEmptyTitle')}</b>
          <span class="cap">{t('up.shelfEmptyBody')}</span>
        </div>
      ) : (
        <ul class="pic-grid shelf-grid" aria-label={t('pic.tabShelf')}>
          {pictures.map((p, i) => {
            const n = i + 1;
            const inList = draft.includes(p.publicId);
            return (
              <li key={p.id} class="pic-card" data-shelf={p.id}>
                <div class="pic-frame">
                  <Picture cloudName={cloudName} publicId={p.publicId} size="thumb" alt={t('up.shelfAlt', { n })} />
                </div>
                <span class="cap plain-text">{p.usedBy > 0 ? t('up.usedBy', { n: p.usedBy }) : t('up.unused')}</span>
                <div class="acts-row">
                  <button
                    type="button"
                    class="btn sm"
                    disabled={inList || listFull}
                    aria-label={inList ? undefined : t('up.addToListLabel', { n })}
                    onClick={() => { onAdd(p.publicId); }}
                  >
                    {inList ? <Icon name="check" /> : <Icon name="plus" />}
                    {inList ? t('up.inList') : listFull ? t('up.listFull') : t('up.addToList')}
                  </button>
                  <span class="sp" />
                  <button type="button" class="ib danger" aria-label={t('up.delete', { n })} disabled={!online || deleting} onClick={() => { setAsking(p); }}>
                    <Icon name="trash" />
                  </button>
                </div>
              </li>
            );
          })}
        </ul>
      )}
      {asking ? (
        <ConfirmDialog
          title={t('up.deleteTitle')}
          body={asking.usedBy > 0 ? t('up.deleteBodyUsed', { n: asking.usedBy }) : t('up.deleteBody')}
          action={t('up.deleteAction')}
          onClose={() => { setAsking(null); }}
          onConfirm={() => void confirmDelete()}
        />
      ) : null}
    </div>
  );
}
