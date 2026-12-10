import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { MessageKey } from '../i18n';
import { browserDecode, cameraFailure, encodeSquare, PhotoError, photoFromFile, stopStream, type CameraApi, type CameraInfo, type DecodeDeps, type EncodedPhoto } from './photoCapture';
import { PhotoDialogView, type CameraState, type TakenPhoto } from './PhotoDialogView';

export interface PhotoDialogProps {
  camera: CameraApi;
  name: string;
  barcode: string;
  /** Saves the photo; a thrown error keeps the dialog open with a message. */
  onUse: (bytes: Uint8Array) => Promise<void>;
  onCancel: () => void;
  /** Canvas and decoding, injectable for tests. */
  codec?: DecodeDeps;
}

const ERROR_KEY: Record<PhotoError['code'], MessageKey> = {
  too_large: 'dk.ph.err.tooLarge',
  file_too_big: 'dk.ph.err.fileBig',
  not_image: 'dk.ph.err.notImage',
  encode_failed: 'dk.ph.err.encode',
};

const errorOf = (error: unknown): MessageKey => (error instanceof PhotoError ? ERROR_KEY[error.code] : 'dk.ph.err.encode');

const isTypingTarget = (target: EventTarget | null): boolean => target instanceof HTMLElement && ['BUTTON', 'SELECT', 'INPUT', 'TEXTAREA', 'A'].includes(target.tagName);

/**
 * Board Photo, the logic: opens the camera (and lists the cameras once the
 * browser shows their names), takes the picture (Space), keeps it until "Use
 * photo" (Enter), and stops every track when it closes.
 */
export function PhotoDialog({ camera, name, barcode, onUse, onCancel, codec = browserDecode }: PhotoDialogProps) {
  const [state, setState] = useState<CameraState>('starting');
  const [cameras, setCameras] = useState<CameraInfo[]>([]);
  const [deviceId, setDeviceId] = useState<string | null>(null);
  const [taken, setTaken] = useState<(TakenPhoto & { bytes: Uint8Array }) | null>(null);
  const [error, setError] = useState<MessageKey | null>(null);
  const [saving, setSaving] = useState(false);
  const video = useRef<HTMLVideoElement>(null);
  const file = useRef<HTMLInputElement>(null);
  const stream = useRef<MediaStream | null>(null);
  const turn = useRef(0);

  const start = useCallback(
    async (wanted: string | null): Promise<void> => {
      turn.current += 1;
      const mine = turn.current;
      stopStream(stream.current);
      stream.current = null;
      setState('starting');
      setError(null);
      try {
        const opened = await camera.open(wanted);
        if (turn.current !== mine) {
          stopStream(opened);
          return;
        }
        stream.current = opened;
        setState('live');
        const list = await camera.devices().catch((): CameraInfo[] => []);
        if (turn.current !== mine) return;
        setCameras(list);
        setDeviceId(wanted ?? opened.getVideoTracks()[0]?.getSettings().deviceId ?? list[0]?.deviceId ?? null);
      } catch (failure: unknown) {
        if (turn.current === mine) setState(cameraFailure(failure));
      }
    },
    [camera],
  );

  useEffect(() => {
    void start(null);
    return () => {
      turn.current += 1;
      stopStream(stream.current);
      stream.current = null;
    };
  }, [start]);

  // The preview element exists only while the camera side is shown: attach the stream each time.
  useEffect(() => {
    if (state === 'live' && taken === null && video.current !== null) video.current.srcObject = stream.current;
  }, [state, taken]);

  // The main button of each step has the focus (Space and Enter then also work as its own click).
  useEffect(() => {
    document.getElementById('dk-ph-primary')?.focus();
  }, [state, taken !== null]);

  const show = (photo: EncodedPhoto): void => {
    setTaken((old) => {
      if (old !== null) URL.revokeObjectURL(old.url);
      return {
        bytes: photo.bytes,
        url: URL.createObjectURL(new Blob([photo.bytes as BlobPart], { type: 'image/jpeg' })),
        kb: Math.max(1, Math.round(photo.bytes.length / 1024)),
        width: photo.width,
        height: photo.height,
      };
    });
    setError(null);
  };

  const takenUrl = useRef<string | null>(null);
  takenUrl.current = taken?.url ?? null;
  useEffect(
    () => () => {
      if (takenUrl.current !== null) URL.revokeObjectURL(takenUrl.current);
    },
    [],
  );

  const take = (): void => {
    const el = video.current;
    if (state !== 'live' || el === null || !(el.videoWidth > 0)) {
      if (state === 'live') setError('dk.ph.err.encode');
      return;
    }
    encodeSquare(el, el.videoWidth, el.videoHeight, codec).then(show, (failure: unknown) => {
      setError(errorOf(failure));
    });
  };

  const retake = (): void => {
    setTaken((old) => {
      if (old !== null) URL.revokeObjectURL(old.url);
      return null;
    });
    setError(null);
  };

  const use = (): void => {
    if (taken === null || saving) return;
    setSaving(true);
    setError(null);
    onUse(taken.bytes)
      .catch(() => {
        setError('dk.ph.err.save');
      })
      .finally(() => {
        setSaving(false);
      });
  };

  const fromFile = (picked: File): void => {
    photoFromFile(picked, codec).then(show, (failure: unknown) => {
      setError(errorOf(failure));
    });
  };

  // Space takes, Enter uses (not while a button, list or field has the key).
  const latest = useRef({ take, use, state, taken });
  latest.current = { take, use, state, taken };
  useEffect(() => {
    const onKey = (event: KeyboardEvent): void => {
      if (event.ctrlKey || event.metaKey || event.altKey || isTypingTarget(event.target)) return;
      const now = latest.current;
      if ((event.key === ' ' || event.code === 'Space') && now.taken === null && now.state === 'live') {
        event.preventDefault();
        now.take();
      } else if (event.key === 'Enter' && now.taken !== null) {
        event.preventDefault();
        now.use();
      }
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, []);

  return (
    <PhotoDialogView
      name={name}
      barcode={barcode}
      camera={state}
      cameras={cameras}
      deviceId={deviceId}
      taken={taken}
      error={error}
      saving={saving}
      videoRef={video}
      fileRef={file}
      onDevice={(id) => {
        setDeviceId(id);
        void start(id);
      }}
      onTake={take}
      onRetake={retake}
      onUse={use}
      onCancel={onCancel}
      onRetry={() => {
        void start(deviceId);
      }}
      onPickFile={() => {
        file.current?.click();
      }}
      onFile={fromFile}
    />
  );
}
