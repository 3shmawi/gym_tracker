import { useEffect } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import { checkinPayload, qrPath } from './qrSvg';

/** What the door QR panel shows: still reading, nothing saved, the saved code was replaced online, or the code. */
export type DoorState = { readonly kind: 'loading' } | { readonly kind: 'none' } | { readonly kind: 'changed' } | { readonly kind: 'qr'; readonly code: string };

/** The panel of the check-in screen (docs/designs/desk_door_code.md): data and callbacks only. */
export interface DoorPanelProps {
  readonly open: boolean;
  readonly state: DoorState;
  /** Only the owner gets the button to Settings (the code is added there with the owner PIN). */
  readonly canOpenSettings: boolean;
  readonly onToggle: () => void;
  readonly onClose: () => void;
  readonly onSettings: () => void;
}

/** The button in the page head that opens or closes the panel. */
export function DoorButton({ door }: { readonly door: DoorPanelProps }) {
  const { t } = useI18n();
  return (
    <button type="button" class="btn sm" aria-expanded={door.open} aria-controls="dk-door" onClick={door.onToggle}>
      <Icon name="scan" /> {t('dk.door.button')}
    </button>
  );
}

function Qr({ code, label }: { readonly code: string; readonly label: string }) {
  const { size, d } = qrPath(checkinPayload(code));
  const quiet = 4;
  const side = size + quiet * 2;
  return (
    <svg class="dk-door-qr" viewBox={`0 0 ${side} ${side}`} role="img" aria-label={label} shape-rendering="crispEdges">
      <rect width={side} height={side} fill="#fff" />
      <path d={d} fill="#000" transform={`translate(${quiet} ${quiet})`} />
    </svg>
  );
}

/** The QR, large, with what to do; closes with its button or Escape. Not a dialog: the scan field keeps working beside it. */
export function DoorQrView({ door }: { readonly door: DoorPanelProps }) {
  const { t } = useI18n();
  const { onClose } = door;
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented) return;
      if (document.querySelector('[role="dialog"]') !== null) return;
      // A typed text in a field (the scan field clears itself on Escape) is not for this panel.
      const target = event.target;
      if (target instanceof HTMLInputElement || target instanceof HTMLTextAreaElement) {
        if (target.value !== '') return;
      }
      onClose();
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, [onClose]);
  const { state } = door;
  let body;
  if (state.kind === 'qr') {
    body = (
      <>
        <div class="dk-door-box">
          <Qr code={state.code} label={t('dk.door.qr.label')} />
        </div>
        <p class="dk-door-cap">{t('dk.door.caption')}</p>
      </>
    );
  } else if (state.kind === 'loading') {
    body = <div class="dk-spinner" role="progressbar" aria-label={t('dk.loading.title')} />;
  } else {
    body = (
      <>
        <p class="sub" role="status">
          {t(state.kind === 'changed' ? 'dk.door.changed' : 'dk.door.none')}
        </p>
        {door.canOpenSettings ? (
          <button type="button" class="btn pri" onClick={door.onSettings}>
            {t('dk.door.toSettings')}
          </button>
        ) : null}
      </>
    );
  }
  return (
    <aside id="dk-door" class="dk-card-s dk-door" aria-labelledby="dk-door-h">
      <div class="dk-card-head">
        <h2 id="dk-door-h" class="h2">
          {t('dk.door.title')}
        </h2>
        <button type="button" class="btn sm" onClick={onClose}>
          {t('dk.close')} <kbd>Esc</kbd>
        </button>
      </div>
      <div class="dk-door-body">{body}</div>
    </aside>
  );
}
