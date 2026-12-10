import type { Ref } from 'preact';
import { useI18n, type MessageKey } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import type { CameraInfo } from './photoCapture';

/** What the camera side shows when nothing was taken. */
export type CameraState = 'starting' | 'live' | 'none' | 'blocked' | 'error';

export interface TakenPhoto {
  url: string;
  kb: number;
  width: number;
  height: number;
}

export interface PhotoDialogViewProps {
  name: string;
  barcode: string;
  camera: CameraState;
  cameras: readonly CameraInfo[];
  deviceId: string | null;
  /** A photo was taken or picked and waits for "Use photo". */
  taken: TakenPhoto | null;
  error: MessageKey | null;
  saving: boolean;
  videoRef: Ref<HTMLVideoElement>;
  fileRef: Ref<HTMLInputElement>;
  onDevice: (deviceId: string) => void;
  onTake: () => void;
  onRetake: () => void;
  onUse: () => void;
  onCancel: () => void;
  onRetry: () => void;
  onPickFile: () => void;
  onFile: (file: File) => void;
}

const PROBLEM: Record<'none' | 'blocked' | 'error', { title: MessageKey; body: MessageKey }> = {
  none: { title: 'dk.ph.none.title', body: 'dk.ph.none.body' },
  blocked: { title: 'dk.ph.blocked.title', body: 'dk.ph.blocked.body' },
  error: { title: 'dk.ph.error.title', body: 'dk.ph.error.body' },
};

/** Board Photo: the live preview with the oval guide, the taken photo, and the camera problems. */
export function PhotoDialogView(props: PhotoDialogViewProps) {
  const { t } = useI18n();
  const { camera, taken, error, saving } = props;
  const [first = '', ...rest] = t('dk.ph.title').split(' ');
  const problem = camera === 'none' || camera === 'blocked' || camera === 'error' ? PROBLEM[camera] : null;

  return (
    <Dialog titleId="dk-ph-title" onClose={props.onCancel} className="dk-ph-dialog" initialFocus="#dk-ph-primary">
      <div class="stack">
        <div>
          <h2 id="dk-ph-title" class="h2">
            {first} <span class="acc">{rest.join(' ')}</span>
          </h2>
          <p class="sub dk-ph-kicker">
            <bdi>{props.name}</bdi> · <bdi dir="ltr">{props.barcode}</bdi>
          </p>
        </div>

        {taken === null ? (
          <>
            {props.cameras.length > 1 ? (
              <div class="field">
                <label for="dk-ph-camera">{t('dk.ph.camera')}</label>
                <select id="dk-ph-camera" class="in" value={props.deviceId ?? ''} onChange={(e) => { props.onDevice(e.currentTarget.value); }}>
                  {props.cameras.map((c, index) => (
                    <option key={c.deviceId} value={c.deviceId}>
                      {c.label === '' ? `${t('dk.ph.camera')} ${String(index + 1)}` : c.label}
                    </option>
                  ))}
                </select>
              </div>
            ) : null}
            {problem === null ? (
              <div class="dk-ph-stage">
                <video ref={props.videoRef} class="dk-ph-video" autoplay muted playsInline aria-label={t('dk.ph.preview')} />
                <div class="dk-ph-guide" aria-hidden="true" />
                {camera === 'starting' ? (
                  <p class="dk-ph-wait" role="status">
                    {t('dk.ph.starting')}
                  </p>
                ) : (
                  <p class="dk-ph-hint">{t('dk.ph.guide')}</p>
                )}
              </div>
            ) : (
              <div class="dk-ph-problem" role="alert">
                <Icon name="alert" />
                <b>{t(problem.title)}</b>
                <p class="sub">{t(problem.body)}</p>
              </div>
            )}
          </>
        ) : (
          <div class="dk-ph-taken">
            <img class="dk-ph-thumb" src={taken.url} alt={t('dk.ph.taken')} width={160} height={160} />
            <span class="cap num" dir="ltr">
              {t('dk.ph.size', { w: taken.width, h: taken.height, kb: taken.kb })}
            </span>
          </div>
        )}

        {error === null ? null : (
          <p class="errt" role="alert">
            {t(error)}
          </p>
        )}
        <p class="cap">{t('dk.ph.note')}</p>

        <input ref={props.fileRef} type="file" hidden accept="image/jpeg,image/png" data-testid="dk-ph-file" onChange={(e) => {
          const file = e.currentTarget.files?.[0];
          e.currentTarget.value = '';
          if (file !== undefined) props.onFile(file);
        }} />
        <div class="acts">
          <button type="button" class="btn" onClick={props.onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="button" class="btn" disabled={saving} onClick={props.onPickFile}>
            {t('dk.ph.file')}
          </button>
          {taken !== null ? (
            <>
              <button type="button" class="btn" disabled={saving} onClick={props.onRetake}>
                {t('dk.ph.retake')}
              </button>
              <button id="dk-ph-primary" type="button" class="btn pri" disabled={saving} onClick={props.onUse}>
                {t('dk.ph.use')} <kbd>Enter</kbd>
              </button>
            </>
          ) : problem === null ? (
            <button id="dk-ph-primary" type="button" class="btn pri" disabled={camera !== 'live'} onClick={props.onTake}>
              {t('dk.ph.take')} <kbd>Space</kbd>
            </button>
          ) : (
            <button id="dk-ph-primary" type="button" class="btn pri" onClick={props.onRetry}>
              {t('dk.retry')}
            </button>
          )}
        </div>
      </div>
    </Dialog>
  );
}
