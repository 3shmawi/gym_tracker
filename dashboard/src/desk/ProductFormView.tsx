import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n, type MessageKey } from '../i18n';

export type ProductField = 'name' | 'barcode' | 'price' | 'cost' | 'low';

/** What the person typed: numbers are text until `addProduct` / `editProduct` check them. */
export interface ProductValues {
  name: string;
  barcode: string;
  /** Pounds. */
  price: string;
  /** Pounds; empty: unknown. */
  cost: string;
  /** Empty: no low-stock warning. */
  low: string;
  active: boolean;
}

export const EMPTY_PRODUCT: ProductValues = { name: '', barcode: '', price: '', cost: '', low: '', active: true };

export interface ProductFormProps {
  mode: 'new' | 'edit';
  initial: ProductValues;
  errors: Partial<Record<ProductField, MessageKey>>;
  general: MessageKey | null;
  busy: boolean;
  onSubmit: (values: ProductValues) => void;
  onCancel: () => void;
}

/** The new / edit product form: a dialog like the package form. */
export function ProductFormView({ mode, initial, errors, general, busy, onSubmit, onCancel }: ProductFormProps) {
  const { t } = useI18n();
  const [values, setValues] = useState<ProductValues>(initial);
  const set = <K extends keyof ProductValues>(key: K, value: ProductValues[K]): void => {
    setValues((current) => ({ ...current, [key]: value }));
  };
  const aria = (field: ProductField) => ({ 'aria-invalid': errors[field] !== undefined, 'aria-describedby': errors[field] === undefined ? undefined : `dk-prf-${field}-err` });
  const fieldError = (field: ProductField) => {
    const key = errors[field];
    return key === undefined ? null : (
      <p id={`dk-prf-${field}-err`} class="errt" role="alert">
        {t(key)}
      </p>
    );
  };
  const text = (field: ProductField, key: Exclude<keyof ProductValues, 'active'>, label: MessageKey, opts: { dir?: 'ltr' | 'auto'; mode?: 'decimal' | 'numeric'; required?: boolean; narrow?: boolean }) => (
    <div class="field">
      <label for={`dk-prf-${field}`}>{t(label)}</label>
      <input
        id={`dk-prf-${field}`}
        class={`in${opts.narrow === true ? ' narrow-field' : ''}${errors[field] === undefined ? '' : ' bad'}`}
        dir={opts.dir ?? 'auto'}
        inputMode={opts.mode ?? 'text'}
        autoComplete="off"
        aria-required={opts.required === true}
        value={values[key]}
        onInput={(e) => { set(key, e.currentTarget.value); }}
        {...aria(field)}
      />
      {fieldError(field)}
    </div>
  );
  return (
    <Dialog titleId="dk-prf-title" onClose={onCancel} initialFocus="#dk-prf-name" className="dk-form">
      <form
        class="stack"
        noValidate
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy) onSubmit(values);
        }}
      >
        <h2 id="dk-prf-title" class="h2">
          {t(mode === 'new' ? 'dk.set.prod.new' : 'dk.set.prod.edit')}
        </h2>
        {general === null ? null : (
          <p class="errt" role="alert">
            {t(general)}
          </p>
        )}
        {text('name', 'name', 'dk.set.prod.name', { required: true })}
        {text('barcode', 'barcode', 'dk.set.prod.barcodeField', { dir: 'ltr' })}
        <div class="dk-pf-row">
          {text('price', 'price', 'dk.set.prod.priceField', { dir: 'ltr', mode: 'decimal', required: true, narrow: true })}
          {text('cost', 'cost', 'dk.set.prod.costField', { dir: 'ltr', mode: 'decimal', narrow: true })}
        </div>
        {text('low', 'low', 'dk.set.prod.lowField', { dir: 'ltr', mode: 'numeric', narrow: true })}
        {mode === 'edit' ? (
          <label class="chk plain-pad">
            <input type="checkbox" checked={values.active} onChange={(e) => { set('active', e.currentTarget.checked); }} />
            <span>{t('dk.set.prod.activeField')}</span>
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
