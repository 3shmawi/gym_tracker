import { useAutoRefresh } from './useAutoRefresh';
import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { Failure } from '../core/failure';
import type { Lang } from '../core/prefs';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type I18n, type MessageKey } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { formatDate } from '../ui/memberText';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import { activeDesk, type DeskEntry, type DeskOwnerRepository, type PairingCode } from './api';
import { CheckinQrCard } from './CheckinQrCard';
import { PairingCodeCard } from './PairingCodeCard';
import { PayOptionsCard } from './PayOptionsCard';

// The owner's Desk page (docs/designs/gym_desk.md §6.2, §6.4): who the front
// desk PC is, a code to move it to a new PC, and the "stolen or lost" lock.
// Owner only (the RPCs check it too).

type T = I18n['t'];

type Status =
  | { readonly state: 'loading' }
  | { readonly state: 'failed'; readonly failure: Failure }
  | { readonly state: 'ready'; readonly desks: readonly DeskEntry[] };

type Code = { readonly state: 'making' } | { readonly state: 'shown'; readonly code: PairingCode; readonly startedAt: number } | null;

type Notice = { readonly tone: 'ok' | 'err'; readonly text: string };

function errorKey(failure: Failure): MessageKey {
  switch (failure.kind) {
    case 'forbidden':
      return 'owd.errForbidden';
    case 'offline':
      return 'owd.errOffline';
    default:
      return 'owd.errServer';
  }
}

/** "2 minutes ago" / "in the gym's language". Never negative: a clock that runs ahead reads as "now". */
export function relativeAgo(lang: Lang, at: Date, now: Date): string {
  const rtf = new Intl.RelativeTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en', { numeric: 'auto' });
  const seconds = Math.max(0, Math.floor((now.getTime() - at.getTime()) / 1000));
  if (seconds < 60) return rtf.format(0, 'second');
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return rtf.format(-minutes, 'minute');
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return rtf.format(-hours, 'hour');
  return rtf.format(-Math.floor(hours / 24), 'day');
}

function syncText(t: T, lang: Lang, desk: DeskEntry, now: Date): string {
  return desk.lastSeenAt ? t('owd.lastSync', { when: relativeAgo(lang, desk.lastSeenAt, now) }) : t('owd.neverSynced');
}

export function DeskOwnerPage({ gym, desk, online }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean }) {
  const { t, lang } = useI18n();
  const [status, setStatus] = useState<Status>({ state: 'loading' });
  const [code, setCode] = useState<Code>(null);
  const [lockOpen, setLockOpen] = useState(false);
  const [locking, setLocking] = useState(false);
  const [lockError, setLockError] = useState<string | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [now, setNow] = useState(() => new Date());
  const token = useRef(0);

  const load = useCallback(
    async (quiet: boolean) => {
      const mine = ++token.current;
      if (!quiet) setStatus({ state: 'loading' });
      const result = await desk.status(gym.id);
      if (mine !== token.current) return;
      setNow(new Date());
      if (result.ok) setStatus({ state: 'ready', desks: result.value });
      else if (!quiet) setStatus({ state: 'failed', failure: result.failure });
    },
    [desk, gym.id],
  );

  useEffect(() => {
    void load(false);
    return () => {
      token.current++;
    };
  }, [load]);

  // The devices list refreshes itself (the quiet reload keeps what is shown and ignores a failure).
  useAutoRefresh(() => (status.state === 'ready' ? load(true) : undefined), { gymId: gym.id, kinds: ['desk'] });

  // "2 minutes ago" stays true while the page is open.
  useEffect(() => {
    const timer = setInterval(() => {
      setNow(new Date());
    }, 30_000);
    return () => {
      clearInterval(timer);
    };
  }, []);

  const makeCode = async () => {
    if (code?.state === 'making') return;
    setNotice(null);
    setCode({ state: 'making' });
    const result = await desk.createPairing(gym.id);
    if (result.ok) setCode({ state: 'shown', code: result.value, startedAt: Date.now() });
    else {
      setCode(null);
      setNotice({ tone: 'err', text: t(errorKey(result.failure)) });
    }
  };

  const active = status.state === 'ready' ? activeDesk(status.desks) : null;

  const lock = async () => {
    if (!active || locking) return;
    setLocking(true);
    setLockError(null);
    const result = await desk.revoke(gym.id, active.id);
    setLocking(false);
    if (!result.ok) {
      setLockError(t(errorKey(result.failure)));
      return;
    }
    setLockOpen(false);
    setCode(null);
    setNotice({ tone: 'ok', text: t('owd.locked') });
    void load(true);
  };

  const head = (
    <div class="stack-sm">
      <h1 class="h1">{t('owd.title')}</h1>
      <p class="sub">{t('owd.subtitle')}</p>
    </div>
  );

  if (status.state === 'loading') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <LoadingView />
      </section>
    );
  }
  if (status.state === 'failed') {
    return (
      <section class="stack" data-gym={gym.id}>
        {head}
        <ErrorView failure={status.failure} onRetry={() => void load(false)} />
      </section>
    );
  }

  const making = code?.state === 'making';
  const codeCard =
    code?.state === 'shown' ? <PairingCodeCard key={code.startedAt} code={code.code} startedAt={code.startedAt} online={online} busy={false} onNew={() => void makeCode()} /> : null;

  return (
    <section class="stack" data-gym={gym.id} data-testid="desk-owner">
      {head}

      {active ? (
        <section class="panel" aria-labelledby="owd-device" data-testid="desk-status">
          <div class="owd-head">
            <span class="owd-ic" aria-hidden="true"><Icon name="monitor" /></span>
            <div class="meta">
              <h2 class="h2" id="owd-device">{t('owd.deviceTitle')}</h2>
              <p class="owd-state" data-testid="desk-state">
                <b>{t('owd.stateWorking')}</b> · <span data-testid="desk-sync">{syncText(t, lang, active, now)}</span>
              </p>
            </div>
          </div>
          <dl class="owd-stats">
            <div>
              <dt>{t('owd.deviceLabel')}</dt>
              <dd data-testid="desk-device-name"><bdi>{active.deviceName}</bdi></dd>
            </div>
            {active.pairedAt ? (
              <div>
                <dt>{t('owd.pairedLabel')}</dt>
                <dd>{formatDate(lang, active.pairedAt)}</dd>
              </div>
            ) : null}
            {active.held > 0 ? (
              <div>
                <dt>{t('owd.heldLabel')}</dt>
                <dd class="num" data-testid="desk-held">{active.held}</dd>
              </div>
            ) : null}
          </dl>
          <div class="acts-row">
            <button type="button" class="btn pri" data-guide-target="pair-desk" data-testid="desk-move" disabled={!online || making} onClick={() => void makeCode()}>
              {making ? t('owd.working') : t('owd.move')}
            </button>
            <button
              type="button"
              class="btn danger"
              data-testid="desk-lock"
              disabled={!online}
              onClick={() => {
                setLockError(null);
                setLockOpen(true);
              }}
            >
              {t('owd.lock')}
            </button>
          </div>
        </section>
      ) : (
        <div class="panel" data-testid="desk-none">
          <StateBlock icon="monitor" title={t('owd.noneTitle')}>
            <p class="sub">{t('owd.noneBody')}</p>
            <button type="button" class="btn pri" data-guide-target="pair-desk" data-testid="desk-setup" disabled={!online || making} onClick={() => void makeCode()}>
              {making ? t('owd.working') : t('owd.setup')}
            </button>
          </StateBlock>
        </div>
      )}

      <div class="live" role={notice?.tone === 'err' ? 'alert' : 'status'}>
        {notice ? (
          <div class={`banner ${notice.tone === 'ok' ? 'ok' : 'err'}`}>
            <Icon name={notice.tone === 'ok' ? 'check' : 'alert'} />
            {notice.text}
          </div>
        ) : null}
      </div>

      {codeCard}

      <CheckinQrCard gym={gym} desk={desk} online={online} failureKey={errorKey} />

      <PayOptionsCard gym={gym} desk={desk} online={online} />

      {lockOpen && active ? (
        <Dialog
          titleId="owd-lock-title"
          onClose={() => {
            if (!locking) setLockOpen(false);
          }}
        >
          <h2 class="h2" id="owd-lock-title">{t('owd.lockTitle')}</h2>
          <div class="banner err">
            <Icon name="alert" />
            <span>{t('owd.lockBody')}</span>
          </div>
          <p data-testid="lock-device"><bdi>{active.deviceName}</bdi></p>
          {lockError ? <div class="banner err" role="alert"><Icon name="alert" />{lockError}</div> : null}
          <div class="acts">
            <button
              type="button"
              class="btn"
              disabled={locking}
              onClick={() => {
                setLockOpen(false);
              }}
            >
              {t('owd.lockCancel')}
            </button>
            <button type="button" class="btn danger" data-testid="lock-confirm" disabled={locking || !online} onClick={() => void lock()}>
              {locking ? t('owd.locking') : t('owd.lockConfirm')}
            </button>
          </div>
        </Dialog>
      ) : null}
    </section>
  );
}
