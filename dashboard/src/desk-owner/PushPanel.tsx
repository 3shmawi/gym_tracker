import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Icon } from '../ui/icons';
import type { PushService, PushState } from './push';

// "Alerts on this phone" on the owner's Alerts page (docs/designs/gym_desk.md §6.15,
// board 9). The permission is asked only when the button is pressed. The push
// address of the phone is never shown, logged or kept in the page.

type View =
  | { readonly kind: 'checking' }
  | { readonly kind: 'ready'; readonly state: PushState; readonly dismissed: boolean }
  | { readonly kind: 'working'; readonly from: PushState }
  | { readonly kind: 'error'; readonly was: PushState; readonly action: 'enable' | 'disable' };

/**
 * `weeklySwitch={false}` (a coach has no weekly summary) hides the weekly-summary switch and never reads it;
 * `lead` replaces the sentence under the title.
 */
export function PushPanel({ service, gymId, online, weeklySwitch = true, lead }: { readonly service: PushService; readonly gymId: string; readonly online: boolean; readonly weeklySwitch?: boolean; readonly lead?: string }) {
  const { t, lang } = useI18n();
  const [view, setView] = useState<View>({ kind: 'checking' });
  // The page may be left while the browser's prompt is open.
  const alive = useRef(true);
  useEffect(() => {
    alive.current = true;
    void service.status().then((state) => {
      if (alive.current) setView({ kind: 'ready', state, dismissed: false });
    });
    return () => {
      alive.current = false;
    };
  }, [service]);

  // The weekly-summary switch of this phone (migration 0047): known only while alerts are on.
  const [weekly, setWeekly] = useState<boolean | null>(null);
  const [weeklyBusy, setWeeklyBusy] = useState(false);
  const [weeklyFailed, setWeeklyFailed] = useState(false);
  const alertsOn = view.kind === 'ready' && view.state === 'on';
  useEffect(() => {
    if (!alertsOn || !weeklySwitch) {
      setWeekly(null);
      return;
    }
    let live = true;
    void service.weekly().then((result) => {
      if (live && result.ok) setWeekly(result.value);
    });
    return () => {
      live = false;
    };
  }, [service, alertsOn, weeklySwitch]);

  const flipWeekly = useCallback(
    async (next: boolean) => {
      setWeeklyBusy(true);
      setWeeklyFailed(false);
      const result = await service.setWeekly(next);
      if (!alive.current) return;
      setWeeklyBusy(false);
      if (result.ok) setWeekly(next);
      else setWeeklyFailed(true);
    },
    [service],
  );

  const run = useCallback(
    async (action: 'enable' | 'disable', from: PushState) => {
      setView({ kind: 'working', from });
      const result = await (action === 'enable' ? service.enable(gymId, lang) : service.disable());
      if (!alive.current) return;
      if (result.ok) setView({ kind: 'ready', state: result.value, dismissed: action === 'enable' && result.value === 'off' });
      else setView({ kind: 'error', was: from, action });
    },
    [service, gymId, lang],
  );

  if (view.kind === 'checking') return null;
  const state = view.kind === 'ready' ? view.state : view.kind === 'working' ? view.from : view.was;
  if (state === 'hidden') return null;

  const working = view.kind === 'working';
  const body = () => {
    if (state === 'ios_install') {
      return (
        <div class="stack-sm" data-testid="push-ios">
          <p class="h3">{t('owp.iosTitle')}</p>
          <p class="sub">{t('owp.iosBody')}</p>
          <ol class="plain-list push-steps">
            <li>{t('owp.iosStep1')}</li>
            <li>{t('owp.iosStep2')}</li>
            <li>{t('owp.iosStep3')}</li>
          </ol>
        </div>
      );
    }
    if (state === 'unsupported') return <p class="sub" data-testid="push-unsupported">{t('owp.unsupported')}</p>;
    if (state === 'denied') {
      return (
        <div class="stack-sm" data-testid="push-denied">
          <p class="h3">{t('owp.deniedTitle')}</p>
          <p class="sub">{t('owp.deniedBody')}</p>
        </div>
      );
    }
    if (state === 'on') {
      return (
        <div class="push-row">
          <div class="stack-sm grow">
            <p class="h3" data-testid="push-on">{t('owp.on')}</p>
            <p class="sub">{t('owp.onHint')}</p>
          </div>
          <button type="button" class="btn" data-testid="push-disable" disabled={!online || working} onClick={() => void run('disable', state)}>
            {t('owp.disable')}
          </button>
          {weekly !== null ? (
            <div class="stack-sm push-weekly">
              <label class="push-weekly-row">
                <input
                  type="checkbox"
                  role="switch"
                  data-testid="push-weekly"
                  checked={weekly}
                  disabled={!online || working || weeklyBusy}
                  aria-describedby="owp-weekly-hint"
                  onChange={(event) => void flipWeekly(event.currentTarget.checked)}
                />
                <span class="h3">{t('owp.weekly')}</span>
              </label>
              <p class="cap" id="owp-weekly-hint">{t('owp.weeklyHint')}</p>
              {weeklyFailed ? <p class="errt" role="alert" data-testid="push-weekly-error">{t('owp.weeklyErr')}</p> : null}
            </div>
          ) : null}
        </div>
      );
    }
    return (
      <div class="push-row">
        <button type="button" class="btn pri" data-testid="push-enable" disabled={!online || working} onClick={() => void run('enable', state)}>
          {t('owp.enable')}
        </button>
        {view.kind === 'ready' && view.dismissed ? <p class="cap" data-testid="push-dismissed">{t('owp.dismissed')}</p> : null}
      </div>
    );
  };

  return (
    <section class="panel push-panel" aria-labelledby="owp-title" data-testid="push-panel" data-state={working ? 'working' : view.kind === 'error' ? 'error' : state}>
      <div class="rep-alert">
        <span class="rep-ic" aria-hidden="true"><Icon name="bell" /></span>
        <div class="grow">
          <h2 class="h2" id="owp-title">{t('owp.title')}</h2>
          {state === 'off' || state === 'on' ? <p class="cap">{lead ?? t('owp.lead')}</p> : null}
        </div>
      </div>
      <div class="live" role="status">
        {working ? <p class="cap" data-testid="push-working">{t('owp.working')}</p> : null}
        {view.kind === 'error' ? (
          <div class="banner err" data-testid="push-error">
            <Icon name="alert" />
            <span>
              <b>{t('owp.errTitle')}</b> {t('owp.errBody')}
            </span>
            <button type="button" class="btn sm" data-testid="push-retry" disabled={!online} onClick={() => void run(view.action, state)}>
              {t('owp.retry')}
            </button>
          </div>
        ) : null}
      </div>
      {body()}
      {!online && (state === 'off' || state === 'on') ? <p class="cap">{t('owp.offline')}</p> : null}
    </section>
  );
}
