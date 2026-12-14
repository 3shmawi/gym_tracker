import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, translate, type MessageKey } from '../i18n';
import { qrPath } from '../desk/qrSvg';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { formatDate } from '../ui/memberText';
import { usePrint } from '../ui/PrintSheet';
import type { CheckinCodeInfo, DeskOwnerRepository } from './api';

// "Self check-in QR" (docs/designs/gym_desk.md §6.14): the QR the gym hangs by
// the door. Printing makes a NEW code (the old printed one stops working) and
// shows the QR once; the code lives in this component's state only, never in
// storage, logs or the URL. The QR holds `azm-checkin:<code>`, not a link.

/** What the QR says; the app reads this prefix. */
export const checkinPayload = (code: string): string => `azm-checkin:${code}`;

function Qr({ code, label }: { readonly code: string; readonly label: string }) {
  const { size, d } = qrPath(checkinPayload(code));
  const quiet = 4;
  const side = size + quiet * 2;
  return (
    <svg class="qr-svg" viewBox={`0 0 ${side} ${side}`} role="img" aria-label={label} shape-rendering="crispEdges">
      <rect width={side} height={side} fill="#fff" />
      <path d={d} fill="#000" transform={`translate(${quiet} ${quiet})`} />
    </svg>
  );
}

type Info = { readonly state: 'loading' } | { readonly state: 'failed' } | { readonly state: 'ready'; readonly info: CheckinCodeInfo };

export function CheckinQrCard({ gym, desk, online, failureKey }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean; readonly failureKey: (failure: Failure) => MessageKey }) {
  const { t, lang } = useI18n();
  const [info, setInfo] = useState<Info>({ state: 'loading' });
  const [confirm, setConfirm] = useState(false);
  const [busy, setBusy] = useState(false);
  const [shown, setShown] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const print = usePrint();
  const live = useRef(true);

  const load = useCallback(async () => {
    const result = await desk.checkinInfo(gym.id);
    if (!live.current) return;
    setInfo(result.ok ? { state: 'ready', info: result.value } : { state: 'failed' });
  }, [desk, gym.id]);

  useEffect(() => {
    live.current = true;
    void load();
    return () => {
      live.current = false;
    };
  }, [load]);

  const rotate = async () => {
    if (busy) return;
    setBusy(true);
    setError(null);
    const result = await desk.rotateCheckin(gym.id);
    if (!live.current) return;
    setBusy(false);
    if (!result.ok) {
      setError(t(failureKey(result.failure)));
      return;
    }
    setConfirm(false);
    setShown(result.value.code);
    void load();
  };

  const toggleFar = async (on: boolean) => {
    if (info.state !== 'ready') return;
    const before = info.info;
    setInfo({ state: 'ready', info: { ...before, farAlert: on } });
    const result = await desk.setFarAlert(gym.id, on);
    if (!live.current) return;
    if (!result.ok) {
      setInfo({ state: 'ready', info: before });
      setError(t(failureKey(result.failure)));
    }
  };

  const ready = info.state === 'ready' ? info.info : null;
  const qrLabel = t('owd.qr.label', { gym: gym.name });
  return (
    <section class="panel" aria-labelledby="owd-qr" data-testid="checkin-qr">
      <div class="owd-head">
        <span class="owd-ic" aria-hidden="true"><Icon name="scan" /></span>
        <div class="meta">
          <h2 class="h2" id="owd-qr">{t('owd.qr.title')}</h2>
          <p class="sub">{t('owd.qr.body')}</p>
        </div>
      </div>
      {info.state === 'failed' ? <p class="errt" role="alert"><Icon name="alert" />{t('owd.errServer')}</p> : null}
      {ready ? (
        <p class="cap" data-testid="qr-state">
          {ready.rotatedAt ? t('owd.qr.last', { date: formatDate(lang, ready.rotatedAt) }) : t('owd.qr.never')}
        </p>
      ) : null}
      {error && !confirm ? <p class="errt" role="alert"><Icon name="alert" />{error}</p> : null}
      <label class="chk">
        <input type="checkbox" data-testid="far-alert" checked={ready?.farAlert ?? true} disabled={!online || ready === null} onChange={(event) => void toggleFar(event.currentTarget.checked)} />
        <span>
          <b>{t('owd.qr.far')}</b>
          <span class="cap">{t('owd.qr.farHint')}</span>
        </span>
      </label>
      <div class="acts-row">
        <button type="button" class="btn pri" data-testid="qr-print" disabled={!online || ready === null} onClick={() => { setError(null); setConfirm(true); }}>
          {ready?.exists ? t('owd.qr.change') : t('owd.qr.make')}
        </button>
      </div>

      {confirm ? (
        <Dialog titleId="owd-qr-confirm" onClose={() => { if (!busy) setConfirm(false); }}>
          <h2 class="h2" id="owd-qr-confirm">{t('owd.qr.confirmTitle')}</h2>
          <p class="sub">{t(ready?.exists ? 'owd.qr.confirmChange' : 'owd.qr.confirmMake')}</p>
          {error ? <div class="banner err" role="alert"><Icon name="alert" />{error}</div> : null}
          <div class="acts">
            <button type="button" class="btn" disabled={busy} onClick={() => { setConfirm(false); }}>{t('owd.lockCancel')}</button>
            <button type="button" class="btn pri" data-testid="qr-confirm" disabled={busy || !online} onClick={() => void rotate()}>
              {busy ? t('owd.working') : t('owd.qr.confirm')}
            </button>
          </div>
        </Dialog>
      ) : null}

      {shown !== null ? (
        <Dialog titleId="owd-qr-sheet" onClose={() => { setShown(null); }} initialFocus="[data-print]" className="owd-qr-dialog">
          <h2 class="h2" id="owd-qr-sheet">{t('owd.qr.sheetTitle')}</h2>
          <div class="owd-qr-box" data-testid="qr-sheet">
            <Qr code={shown} label={qrLabel} />
          </div>
          <p class="sub">{t('owd.qr.once')}</p>
          <div class="acts">
            <button type="button" class="btn" onClick={() => { setShown(null); }}>{t('owd.qr.close')}</button>
            <button type="button" class="btn pri" data-print data-testid="qr-do-print" onClick={print.request}>{t('owd.qr.print')}</button>
          </div>
        </Dialog>
      ) : null}
      {print.printing && shown !== null ? (
        <section class="print-sheet" aria-hidden="true">
          <div class="print-page print-one">
            <div class="pcard print-checkin">
              <div class="g plain">{gym.name}</div>
              <Qr code={shown} label={qrLabel} />
              <div class="l" lang="en" dir="ltr">{translate('en', 'owd.qr.scan')}</div>
              <div class="l" lang="ar" dir="rtl">{translate('ar', 'owd.qr.scan')}</div>
            </div>
          </div>
        </section>
      ) : null}
    </section>
  );
}
