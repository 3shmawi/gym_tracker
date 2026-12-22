import { useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import type { MediaRepository } from './media';
import { firstImageFile, prepareProblemKey, prepareUpload, SHELF_MAX, UPLOAD_ACCEPT, UPLOADS_PER_DAY, uploadFailureKey, uploadsOff, type Prepared } from './upload';

// "Upload your own picture" (docs/designs/gym_uploaded_pictures.md §3, §10):
// a tile that takes a file (button, drop or paste anywhere on the page), shows
// a canvas preview with Rotate, then sends it. The picture joins the edited
// list; the person still presses Save. Previews are drawn on a canvas: the CSP
// has no blob: or data: in img-src, on purpose.

type Phase = 'idle' | 'preparing' | 'ready' | 'rotating' | 'uploading';
interface Draft {
  readonly source: Blob;
  readonly turns: number;
  readonly picture: Prepared;
}
type UploadNote = { readonly tone: 'ok' | 'err'; readonly key: MessageKey } | null;

interface Props {
  readonly gymId: string;
  readonly media: MediaRepository;
  readonly online: boolean;
  /** The edited list already holds the most pictures: the upload stays on the shelf only. */
  readonly listFull: boolean;
  /** Goes up by one each time the page asks to bring the person here. */
  readonly focusRequest?: number;
  /** A picture was stored: add it to the edited list. */
  readonly onUploaded: (publicId: string) => void;
  /** The shelf changed: reload it if it is shown. */
  readonly onShelfChanged: () => void;
}

/** A canvas drawing of the prepared picture (at most 480 px wide), for the preview. */
function PreviewCanvas({ blob, label }: { readonly blob: Blob; readonly label: string }) {
  const ref = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const live = { alive: true };
    void (async () => {
      try {
        const bitmap = await createImageBitmap(blob);
        const c = ref.current;
        const ctx = c?.getContext('2d');
        if (!live.alive || !c || !ctx) {
          bitmap.close();
          return;
        }
        const s = Math.min(1, 480 / bitmap.width);
        c.width = Math.max(1, Math.round(bitmap.width * s));
        c.height = Math.max(1, Math.round(bitmap.height * s));
        ctx.drawImage(bitmap, 0, 0, c.width, c.height);
        bitmap.close();
      } catch {
        // No preview; the picture can still be sent.
      }
    })();
    return () => {
      live.alive = false;
    };
  }, [blob]);
  return <canvas ref={ref} role="img" aria-label={label} />;
}

/** True when a paste target takes typed text (then a pasted image is left to it). */
const isTextField = (el: EventTarget | null): boolean => el instanceof HTMLElement && (el.isContentEditable || el instanceof HTMLTextAreaElement || (el instanceof HTMLInputElement && el.type !== 'file' && el.type !== 'button'));

export function UploadPanel({ gymId, media, online, listFull, focusRequest = 0, onUploaded, onShelfChanged }: Props) {
  const { t } = useI18n();
  const [phase, setPhase] = useState<Phase>('idle');
  const [draft, setDraft] = useState<Draft | null>(null);
  const [note, setNote] = useState<UploadNote>(null);
  const [off, setOff] = useState(false);
  const [over, setOver] = useState(false);
  const [failure, setFailure] = useState<Failure | null>(null);
  const input = useRef<HTMLInputElement>(null);
  const tile = useRef<HTMLButtonElement>(null);
  const token = useRef(0);
  const refocus = useRef(false);

  // The tile is gone while a preview shows: after Cancel or a finished upload, focus goes back to it.
  useEffect(() => {
    if (draft === null && refocus.current) {
      refocus.current = false;
      tile.current?.focus();
    }
  }, [draft]);

  // Asked for from the picture library: after its dialog gave focus back.
  useEffect(() => {
    if (focusRequest === 0) return;
    const id = setTimeout(() => { tile.current?.focus(); }, 0);
    return () => { clearTimeout(id); };
  }, [focusRequest]);

  const busy = phase === 'preparing' || phase === 'rotating' || phase === 'uploading';
  const canPick = online && !off && !busy && draft === null;

  const pick = async (file: Blob) => {
    const mine = ++token.current;
    setNote(null);
    setFailure(null);
    setPhase('preparing');
    const result = await prepareUpload(file, 0);
    if (mine !== token.current) return;
    if (!result.ok) {
      setPhase('idle');
      setNote({ tone: 'err', key: prepareProblemKey(result.problem) });
      return;
    }
    setDraft({ source: file, turns: 0, picture: result.picture });
    setPhase('ready');
  };

  const rotate = async () => {
    if (!draft) return;
    const mine = ++token.current;
    const turns = (draft.turns + 1) % 4;
    setNote(null);
    setPhase('rotating');
    const result = await prepareUpload(draft.source, turns);
    if (mine !== token.current) return;
    if (!result.ok) {
      setPhase('ready');
      setNote({ tone: 'err', key: prepareProblemKey(result.problem) });
      return;
    }
    setDraft({ source: draft.source, turns, picture: result.picture });
    setPhase('ready');
  };

  const cancel = () => {
    token.current++;
    setDraft(null);
    setNote(null);
    setPhase('idle');
    refocus.current = true;
  };

  const upload = async () => {
    if (!draft) return;
    const mine = ++token.current;
    setNote(null);
    setPhase('uploading');
    const result = await media.uploadPicture(gymId, draft.picture.blob);
    if (mine !== token.current) return;
    if (result.ok) {
      refocus.current = true;
      setDraft(null);
      setPhase('idle');
      setNote({ tone: 'ok', key: listFull ? 'up.addedShelfOnly' : 'up.added' });
      onUploaded(result.value.publicId);
      onShelfChanged();
      return;
    }
    if (uploadsOff(result.failure)) {
      setOff(true);
      setDraft(null);
      setPhase('idle');
      return;
    }
    setFailure(result.failure);
    setPhase('ready');
    setNote({ tone: 'err', key: uploadFailureKey(result.failure) });
  };

  // Paste anywhere on the page: the browser hands us the image itself (no server fetching of links).
  const pickRef = useRef(pick);
  pickRef.current = pick;
  useEffect(() => {
    if (off || !online || busy || draft !== null) return undefined;
    const onPaste = (event: ClipboardEvent) => {
      const data = event.clipboardData;
      if (!data) return;
      // A dialog is open over the page (the picture library): the paste is not for this tile.
      if (document.querySelector('[aria-modal="true"]')) return;
      const file = firstImageFile(data.files);
      if (!file) return;
      // Typing text into a box with an image on the clipboard too: leave it to the box.
      if (isTextField(event.target) && data.getData('text/plain') !== '') return;
      event.preventDefault();
      void pickRef.current(file);
    };
    document.addEventListener('paste', onPaste);
    return () => {
      document.removeEventListener('paste', onPaste);
    };
  }, [off, online, busy, draft]);

  const params = { max: failure?.reason === 'too_many_uploads' ? UPLOADS_PER_DAY : SHELF_MAX };

  return (
    <div class="up stack-sm" aria-labelledby="up-title" role="group">
      <h3 class="h3" id="up-title">{t('up.title')}</h3>
      {off ? (
        <p class="cap" role="status">{t('up.off')}</p>
      ) : (
        <>
          <input
            ref={input}
            type="file"
            hidden
            accept={UPLOAD_ACCEPT}
            onChange={(event) => {
              const file = event.currentTarget.files?.[0];
              event.currentTarget.value = '';
              if (file) void pick(file);
            }}
          />
          {draft === null ? (
            <button
              ref={tile}
              type="button"
              class={`drop up-tile${over ? ' over' : ''}`}
              disabled={!canPick}
              aria-busy={phase === 'preparing'}
              aria-describedby={`up-hints${!online ? ' up-offline' : ''}`}
              onClick={() => { input.current?.click(); }}
              onDragEnter={(event) => { event.preventDefault(); if (canPick) setOver(true); }}
              onDragOver={(event) => { event.preventDefault(); if (canPick) setOver(true); }}
              onDragLeave={() => { setOver(false); }}
              onDrop={(event) => {
                event.preventDefault();
                setOver(false);
                if (!canPick) return;
                const file = firstImageFile(event.dataTransfer?.files);
                if (file) void pick(file);
                else setNote({ tone: 'err', key: 'up.errType' });
              }}
            >
              <Icon name="image" />
              <span class="up-tile-text">
                <b>{phase === 'preparing' ? t('up.preparing') : over ? t('up.tileDrop') : t('up.tile')}</b>
                <span class="cap">{t('up.tileHint')}</span>
              </span>
            </button>
          ) : (
            <div class="up-preview" aria-busy={busy}>
              <PreviewCanvas blob={draft.picture.blob} label={t('up.previewLabel')} />
              <div class="acts-row">
                <button type="button" class="btn sm" disabled={busy} onClick={() => void rotate()}>
                  {t('up.rotate')}
                </button>
                <button type="button" class="btn pri sm" disabled={busy || !online} onClick={() => void upload()}>
                  {phase === 'uploading' ? t('up.uploading') : t('up.upload')}
                </button>
                <button type="button" class="btn ghost sm" disabled={phase === 'uploading'} onClick={cancel}>{t('up.cancel')}</button>
              </div>
            </div>
          )}
          <p class="cap" id="up-hints">
            {t('up.pasteHint')} {t('up.faceHint')}
          </p>
          {!online ? <p class="cap" id="up-offline">{t('up.offline')}</p> : null}
        </>
      )}
      <div class="live-slot" role={note?.tone === 'err' ? 'alert' : 'status'}>
        {note ? (
          <div class={`banner ${note.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={note.tone === 'ok' ? 'check' : 'alert'} />
            <span>{t(note.key, params)}</span>
          </div>
        ) : null}
      </div>
    </div>
  );
}
