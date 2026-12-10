import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n, type MessageKey } from '../i18n';

export type FormField = 'name' | 'phone' | 'gender' | 'birth_year' | 'notes';

/** What the person typed: every field is text until `createCustomer` checks it. */
export interface FormValues {
  name: string;
  phone: string;
  gender: '' | 'm' | 'f';
  birth_year: string;
  notes: string;
}

export const EMPTY_FORM: FormValues = { name: '', phone: '', gender: '', birth_year: '', notes: '' };

export interface MemberFormProps {
  mode: 'new' | 'edit';
  initial: FormValues;
  errors: Partial<Record<FormField, MessageKey>>;
  /** An error that belongs to no field (read-only desk, not allowed, …). */
  general: MessageKey | null;
  busy: boolean;
  onSubmit: (values: FormValues) => void;
  onCancel: () => void;
}

/** The new / edit member form: a dialog, Enter saves, Esc cancels, errors under their field. */
export function MemberFormView({ mode, initial, errors, general, busy, onSubmit, onCancel }: MemberFormProps) {
  const { t } = useI18n();
  const [values, setValues] = useState<FormValues>(initial);
  const set = <K extends keyof FormValues>(key: K, value: FormValues[K]): void => {
    setValues((current) => ({ ...current, [key]: value }));
  };
  const fieldError = (field: FormField) => {
    const key = errors[field];
    return key === undefined ? null : (
      <p id={`dk-mf-${field}-err`} class="errt" role="alert">
        {t(key)}
      </p>
    );
  };
  const aria = (field: FormField) => ({ 'aria-invalid': errors[field] !== undefined, 'aria-describedby': errors[field] === undefined ? undefined : `dk-mf-${field}-err` });
  return (
    <Dialog titleId="dk-mf-title" onClose={onCancel} initialFocus="#dk-mf-name" className="dk-form">
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy) onSubmit(values);
        }}
      >
        <h2 id="dk-mf-title" class="h2">
          {t(mode === 'new' ? 'dk.mf.titleNew' : 'dk.mf.titleEdit')}
        </h2>
        {general === null ? null : (
          <p class="errt" role="alert">
            {t(general)}
          </p>
        )}
        <div class="field">
          <label for="dk-mf-name">{t('dk.mf.name')}</label>
          <input id="dk-mf-name" class={`in${errors.name === undefined ? '' : ' bad'}`} dir="auto" autoComplete="off" required aria-required="true" value={values.name} onInput={(e) => { set('name', e.currentTarget.value); }} {...aria('name')} />
          {fieldError('name')}
        </div>
        <div class="field">
          <label for="dk-mf-phone">{t('dk.mf.phone')}</label>
          <input id="dk-mf-phone" class={`in${errors.phone === undefined ? '' : ' bad'}`} dir="ltr" inputMode="tel" autoComplete="off" value={values.phone} onInput={(e) => { set('phone', e.currentTarget.value); }} {...aria('phone')} />
          {fieldError('phone')}
        </div>
        <fieldset class="dk-fieldset">
          <legend>{t('dk.mf.gender')}</legend>
          <div class="seg dk-radios">
            {(
              [
                ['', 'dk.mf.gender.none'],
                ['m', 'dk.mf.gender.m'],
                ['f', 'dk.mf.gender.f'],
              ] as const
            ).map(([value, label]) => (
              <label key={value} class={`dk-radio${values.gender === value ? ' on' : ''}`}>
                <input type="radio" name="dk-mf-gender" value={value} checked={values.gender === value} onChange={() => { set('gender', value); }} />
                {t(label)}
              </label>
            ))}
          </div>
          {fieldError('gender')}
        </fieldset>
        <div class="field">
          <label for="dk-mf-year">{t('dk.mf.birthYear')}</label>
          <input id="dk-mf-year" class={`in narrow-field${errors.birth_year === undefined ? '' : ' bad'}`} dir="ltr" inputMode="numeric" autoComplete="off" value={values.birth_year} onInput={(e) => { set('birth_year', e.currentTarget.value); }} {...aria('birth_year')} />
          {fieldError('birth_year')}
        </div>
        <div class="field">
          <label for="dk-mf-notes">{t('dk.mf.notes')}</label>
          <textarea id="dk-mf-notes" class={`in names${errors.notes === undefined ? '' : ' bad'}`} dir="auto" value={values.notes} onInput={(e) => { set('notes', e.currentTarget.value); }} {...aria('notes')} />
          {fieldError('notes')}
        </div>
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="submit" class="btn pri" disabled={busy}>
            {t('dk.mf.save')} <kbd>Enter</kbd>
          </button>
        </div>
      </form>
    </Dialog>
  );
}
