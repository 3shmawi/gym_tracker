import { Dialog } from '../ui/Dialog';
import { Icon } from '../ui/icons';
import { useI18n } from '../i18n';
import type { StaffRow } from '../desksync/staff';
import { mmss } from './format';
import { PinDots, PinPad } from './PinPad';

export type SwitchMessage = { kind: 'wrong'; triesLeft: number } | { kind: 'no_pin' } | { kind: 'error' } | null;

export interface StaffSwitchProps {
  staff: StaffRow[];
  selectedId: string | null;
  /** How many digits are typed (the digits stay in the page's state, never in the DOM). */
  digits: number;
  busy: boolean;
  message: SwitchMessage;
  /** The selected person's PIN is locked until this time. */
  lock: { name: string; until: number } | null;
  now: number;
  /** F12 over the shell (closable), or the lock screen at start (not). */
  closable: boolean;
  onSelect: (id: string) => void;
  onDigit: (digit: string) => void;
  onClear: () => void;
  onConfirm: () => void;
  onClose: () => void;
  onOther: () => void;
}

const initial = (name: string): string => Array.from(name.trim())[0] ?? '?';

/** Who is at the desk: the staff list and the PIN pad (board 1, F12). */
export function StaffSwitchView(props: StaffSwitchProps) {
  const { t } = useI18n();
  const body = <SwitchBody {...props} />;
  if (!props.closable) {
    return (
      <main class="dk-lockscreen">
        <section class="dk-switch ink" aria-labelledby="dk-sw-title">
          {body}
        </section>
      </main>
    );
  }
  return (
    <Dialog titleId="dk-sw-title" onClose={props.onClose} className="ink dk-switch">
      {body}
      <button type="button" class="btn ghost dk-quiet" onClick={props.onClose}>
        {t('dk.close')} <kbd>Esc</kbd>
      </button>
    </Dialog>
  );
}

function SwitchBody({ staff, selectedId, digits, busy, message, lock, now, closable, onSelect, onDigit, onClear, onConfirm, onOther }: StaffSwitchProps) {
  const { t } = useI18n();
  const selected = staff.find((s) => s.id === selectedId) ?? null;
  const Heading = closable ? 'h2' : 'h1';
  const locked = lock !== null && lock.until > now;
  return (
    <>
      <div class="dk-kicker">
        {t('dk.sw.kicker')} · <kbd>F12</kbd>
      </div>
      <Heading id="dk-sw-title" class="dk-h">
        {t('dk.sw.title')}
      </Heading>
      {staff.length === 0 ? <p class="dk-muted">{t('dk.sw.empty')}</p> : null}
      <fieldset class="dk-staff-list">
        <legend class="sr-only">{t('dk.sw.group')}</legend>
        {staff.map((s) => (
          <label key={s.id} class="dk-staff">
            <input type="radio" name="dk-staff" class="sr-only" checked={s.id === selectedId} onChange={() => { onSelect(s.id); }} />
            <span class="dk-av" aria-hidden="true">
              {initial(s.name)}
            </span>
            <span class="dk-staff-text">
              <b class="plain">{s.name}</b>
              <span>{t(s.role === 'owner' ? 'dk.sw.roleSub.owner' : 'dk.sw.roleSub.staff')}</span>
            </span>
          </label>
        ))}
      </fieldset>
      {selected === null ? null : locked ? (
        <div class="dk-locked">
          <div class="dk-lock-ic" aria-hidden="true">
            <Icon name="lock" />
          </div>
          <h3 class="dk-h3">{t('dk.lock.title')}</h3>
          <p class="dk-muted">{t('dk.lock.body', { name: lock.name })}</p>
          <div class="dk-timer" role="timer" dir="ltr" aria-label={t('dk.lock.timer')}>
            {mmss(lock.until - now)}
          </div>
          <p class="dk-muted sm">{t('dk.lock.next')}</p>
          <button type="button" class="btn dk-wide" onClick={onOther}>
            {t('dk.lock.other')}
          </button>
        </div>
      ) : (
        <>
          <div class="dk-pin-for">{t('dk.sw.pinFor', { name: selected.name })}</div>
          <PinDots count={digits} />
          {message === null ? null : (
            <p class="dk-msg" role="alert">
              {message.kind === 'wrong' ? t('dk.sw.wrong', { n: message.triesLeft }) : message.kind === 'no_pin' ? t('dk.sw.noPin') : t('dk.sw.error')}
            </p>
          )}
          <PinPad onDigit={onDigit} onClear={onClear} onConfirm={onConfirm} disabled={busy} />
          <p class="dk-muted sm dk-center">{t('dk.sw.hint')}</p>
        </>
      )}
    </>
  );
}
