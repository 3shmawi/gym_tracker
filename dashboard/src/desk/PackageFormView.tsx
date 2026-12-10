import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n, type MessageKey } from '../i18n';

export type PackageField = 'name' | 'days' | 'sessions' | 'freeze' | 'price';

/** What the person typed: numbers are text until `savePackage` checks them. */
export interface PackageValues {
  name: string;
  days: string;
  /** Empty: open (no session limit). */
  sessions: string;
  freeze: string;
  /** Pounds. */
  price: string;
  private: boolean;
  active: boolean;
}

export const EMPTY_PACKAGE: PackageValues = { name: '', days: '30', sessions: '', freeze: '30', price: '', private: false, active: true };

export interface PackageFormProps {
  mode: 'new' | 'edit';
  initial: PackageValues;
  errors: Partial<Record<PackageField, MessageKey>>;
  general: MessageKey | null;
  busy: boolean;
  onSubmit: (values: PackageValues) => void;
  onCancel: () => void;
}

/** The new / edit package form: a dialog, Enter saves, Esc cancels, errors under their field. */
export function PackageFormView({ mode, initial, errors, general, busy, onSubmit, onCancel }: PackageFormProps) {
  const { t } = useI18n();
  const [values, setValues] = useState<PackageValues>(initial);
  const set = <K extends keyof PackageValues>(key: K, value: PackageValues[K]): void => {
    setValues((current) => ({ ...current, [key]: value }));
  };
  const aria = (field: PackageField) => ({ 'aria-invalid': errors[field] !== undefined, 'aria-describedby': errors[field] === undefined ? undefined : `dk-pf-${field}-err` });
  const fieldError = (field: PackageField) => {
    const key = errors[field];
    return key === undefined ? null : (
      <p id={`dk-pf-${field}-err`} class="errt" role="alert">
        {t(key)}
      </p>
    );
  };
  const number = (field: PackageField, key: 'days' | 'sessions' | 'freeze', label: MessageKey, required: boolean) => (
    <div class="field">
      <label for={`dk-pf-${field}`}>{t(label)}</label>
      <input id={`dk-pf-${field}`} class={`in narrow-field${errors[field] === undefined ? '' : ' bad'}`} dir="ltr" inputMode="numeric" autoComplete="off" aria-required={required} value={values[key]} onInput={(e) => { set(key, e.currentTarget.value); }} {...aria(field)} />
      {fieldError(field)}
    </div>
  );
  return (
    <Dialog titleId="dk-pf-title" onClose={onCancel} initialFocus="#dk-pf-name" className="dk-form">
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy) onSubmit(values);
        }}
      >
        <div class="stack-sm">
          <h2 id="dk-pf-title" class="h2">
            {t(mode === 'new' ? 'dk.set.pkg.new' : 'dk.set.pkg.edit')}
          </h2>
          {mode === 'edit' ? <p class="cap">{t('dk.set.pkg.editNote')}</p> : null}
        </div>
        {general === null ? null : (
          <p class="errt" role="alert">
            {t(general)}
          </p>
        )}
        <div class="field">
          <label for="dk-pf-name">{t('dk.set.pkg.name')}</label>
          <input id="dk-pf-name" class={`in${errors.name === undefined ? '' : ' bad'}`} dir="auto" autoComplete="off" aria-required="true" value={values.name} onInput={(e) => { set('name', e.currentTarget.value); }} {...aria('name')} />
          {fieldError('name')}
        </div>
        <div class="dk-pf-row">
          {number('days', 'days', 'dk.set.pkg.days', true)}
          {number('sessions', 'sessions', 'dk.set.pkg.sessionsField', false)}
        </div>
        <div class="dk-pf-row">
          {number('freeze', 'freeze', 'dk.set.pkg.freezeField', true)}
          <div class="field">
            <label for="dk-pf-price">{t('dk.set.pkg.priceField')}</label>
            <input id="dk-pf-price" class={`in narrow-field${errors.price === undefined ? '' : ' bad'}`} dir="ltr" inputMode="decimal" autoComplete="off" aria-required="true" value={values.price} onInput={(e) => { set('price', e.currentTarget.value); }} {...aria('price')} />
            {fieldError('price')}
          </div>
        </div>
        <label class="chk plain-pad">
          <input type="checkbox" checked={values.private} onChange={(e) => { set('private', e.currentTarget.checked); }} />
          <span>{t('dk.set.pkg.private')}</span>
        </label>
        {mode === 'edit' ? (
          <label class="chk plain-pad">
            <input type="checkbox" checked={values.active} onChange={(e) => { set('active', e.currentTarget.checked); }} />
            <span>{t('dk.set.pkg.activeField')}</span>
          </label>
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
