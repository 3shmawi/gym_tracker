import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n, type MessageKey } from '../i18n';
import { PERMISSIONS } from '../desksync/staff';
import { PERM_TEXT } from './permText';

export type StaffField = 'name' | 'permissions' | 'pin' | 'repeat' | 'ownerPin';

/** What the person typed. The PIN fields are cleared after every attempt and never leave this form but through `onSubmit`. */
export interface StaffValues {
  name: string;
  permissions: string[];
  active: boolean;
  pin: string;
  repeat: string;
  ownerPin: string;
}

export const EMPTY_STAFF: StaffValues = { name: '', permissions: [], active: true, pin: '', repeat: '', ownerPin: '' };

export interface StaffFormProps {
  mode: 'new' | 'edit';
  /** The row being edited is the owner: only its name can change. */
  ownerRow: boolean;
  /** The person at the counter is the owner (the owner PIN field is "your PIN"). */
  signedInOwner: boolean;
  initial: StaffValues;
  errors: Partial<Record<StaffField, MessageKey>>;
  general: MessageKey | null;
  busy: boolean;
  onSubmit: (values: StaffValues) => void;
  onCancel: () => void;
}

/** Six-digit PIN boxes: password fields, numeric keyboard, nothing remembered. */
export function PinInput({ id, label, value, error, onInput }: { readonly id: string; readonly label: string; readonly value: string; readonly error: MessageKey | undefined; readonly onInput: (value: string) => void }) {
  const { t } = useI18n();
  return (
    <div class="field">
      <label for={id}>{label}</label>
      <input id={id} class={`in dk-pin-in${error === undefined ? '' : ' bad'}`} type="password" inputMode="numeric" autoComplete="off" maxLength={6} dir="ltr" value={value} aria-invalid={error !== undefined} aria-describedby={error === undefined ? undefined : `${id}-err`} onInput={(e) => { onInput(e.currentTarget.value); }} />
      {error === undefined ? null : (
        <p id={`${id}-err`} class="errt" role="alert">
          {t(error)}
        </p>
      )}
    </div>
  );
}

/** The new / edit staff form: name, the nine permissions, active, and (new) the PIN. */
export function StaffFormView({ mode, ownerRow, signedInOwner, initial, errors, general, busy, onSubmit, onCancel }: StaffFormProps) {
  const { t } = useI18n();
  const [values, setValues] = useState<StaffValues>(initial);
  const set = <K extends keyof StaffValues>(key: K, value: StaffValues[K]): void => {
    setValues((current) => ({ ...current, [key]: value }));
  };
  const toggle = (permission: string, on: boolean): void => {
    setValues((current) => ({ ...current, permissions: on ? [...current.permissions, permission] : current.permissions.filter((p) => p !== permission) }));
  };
  const nameError = errors.name;
  return (
    <Dialog titleId="dk-sf-title" onClose={onCancel} initialFocus="#dk-sf-name" className="dk-form">
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          if (busy) return;
          const sent = values;
          // The PINs are not kept: whatever the answer, they are typed again.
          setValues((current) => ({ ...current, pin: '', repeat: '', ownerPin: '' }));
          onSubmit(sent);
        }}
      >
        <h2 id="dk-sf-title" class="h2">
          {t(mode === 'new' ? 'dk.set.staff.new' : 'dk.set.staff.edit')}
        </h2>
        {general === null ? null : (
          <p class="errt" role="alert">
            {t(general)}
          </p>
        )}
        <div class="field">
          <label for="dk-sf-name">{t('dk.set.staff.name')}</label>
          <input id="dk-sf-name" class={`in${nameError === undefined ? '' : ' bad'}`} dir="auto" autoComplete="off" aria-required="true" value={values.name} aria-invalid={nameError !== undefined} aria-describedby={nameError === undefined ? undefined : 'dk-sf-name-err'} onInput={(e) => { set('name', e.currentTarget.value); }} />
          {nameError === undefined ? null : (
            <p id="dk-sf-name-err" class="errt" role="alert">
              {t(nameError)}
            </p>
          )}
        </div>
        {ownerRow ? null : (
          <>
            <fieldset class="dk-fieldset">
              <legend>{t('dk.set.staff.perms')}</legend>
              {PERMISSIONS.map((p) => (
                <label key={p} class="chk plain-pad">
                  <input type="checkbox" checked={values.permissions.includes(p)} onChange={(e) => { toggle(p, e.currentTarget.checked); }} />
                  <span>
                    <b>{t(PERM_TEXT[p].label)}</b>
                    <span class="cap">{t(PERM_TEXT[p].hint)}</span>
                  </span>
                </label>
              ))}
              {errors.permissions === undefined ? null : (
                <p class="errt" role="alert">
                  {t(errors.permissions)}
                </p>
              )}
            </fieldset>
            {mode === 'edit' ? (
              <label class="chk plain-pad">
                <input type="checkbox" checked={values.active} onChange={(e) => { set('active', e.currentTarget.checked); }} />
                <span>{t('dk.set.staff.active')}</span>
              </label>
            ) : null}
          </>
        )}
        {mode === 'new' ? (
          <>
            <PinInput id="dk-sf-pin" label={t('dk.set.pin.new')} value={values.pin} error={errors.pin} onInput={(v) => { set('pin', v); }} />
            <PinInput id="dk-sf-repeat" label={t('dk.set.pin.repeat')} value={values.repeat} error={errors.repeat} onInput={(v) => { set('repeat', v); }} />
            <PinInput id="dk-sf-owner" label={t(signedInOwner ? 'dk.set.pin.ownerOwn' : 'dk.set.pin.owner')} value={values.ownerPin} error={errors.ownerPin} onInput={(v) => { set('ownerPin', v); }} />
          </>
        ) : null}
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="submit" class="btn pri" disabled={busy}>
            {t('dk.set.save')} <kbd>Enter</kbd>
          </button>
        </div>
      </form>
    </Dialog>
  );
}

export interface StaffPinFormProps {
  name: string;
  /** The row is the owner's own: the old owner PIN is asked. */
  ownerRow: boolean;
  signedInOwner: boolean;
  /** "The staff was saved; set the PIN again": shown above the fields. */
  note: MessageKey | null;
  errors: Partial<Record<'pin' | 'repeat' | 'ownerPin', MessageKey>>;
  general: MessageKey | null;
  busy: boolean;
  onSubmit: (values: { pin: string; repeat: string; ownerPin: string }) => void;
  onCancel: () => void;
}

/** "Change PIN": the new PIN twice and the owner's PIN (the one typed here is the approval). */
export function StaffPinView({ name, ownerRow, signedInOwner, note, errors, general, busy, onSubmit, onCancel }: StaffPinFormProps) {
  const { t } = useI18n();
  const [pin, setPin] = useState('');
  const [repeat, setRepeat] = useState('');
  const [ownerPin, setOwnerPin] = useState('');
  const ownerLabel: MessageKey = ownerRow ? 'dk.set.pin.ownerCurrent' : signedInOwner ? 'dk.set.pin.ownerOwn' : 'dk.set.pin.owner';
  return (
    <Dialog titleId="dk-sp-title" onClose={onCancel} initialFocus="#dk-sp-pin">
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          if (busy) return;
          const sent = { pin, repeat, ownerPin };
          setPin('');
          setRepeat('');
          setOwnerPin('');
          onSubmit(sent);
        }}
      >
        <h2 id="dk-sp-title" class="h2">
          <span dir="auto">{t('dk.set.pin.title', { name })}</span>
        </h2>
        {note === null ? null : <p class="sub">{t(note)}</p>}
        {general === null ? null : (
          <p class="errt" role="alert">
            {t(general)}
          </p>
        )}
        <PinInput id="dk-sp-pin" label={t('dk.set.pin.new')} value={pin} error={errors.pin} onInput={setPin} />
        <PinInput id="dk-sp-repeat" label={t('dk.set.pin.repeat')} value={repeat} error={errors.repeat} onInput={setRepeat} />
        <PinInput id="dk-sp-owner" label={t(ownerLabel)} value={ownerPin} error={errors.ownerPin} onInput={setOwnerPin} />
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="submit" class="btn pri" disabled={busy}>
            {t('dk.set.save')} <kbd>Enter</kbd>
          </button>
        </div>
      </form>
    </Dialog>
  );
}
