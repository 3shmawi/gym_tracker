import { useI18n } from '../i18n/index.ts';

export function LabelField({ value, invalid, onChange }: { value: string; invalid: boolean; onChange: (value: string) => void }) {
  const { t } = useI18n();
  return (
    <div class="stack stack-small">
      <label class="field">
        <span>{t.nameLabel}</span>
        <input
          type="text"
          dir="auto"
          autocomplete="off"
          maxLength={60}
          value={value}
          aria-invalid={invalid}
          aria-describedby="name-help"
          data-testid="label"
          onInput={(event) => { onChange(event.currentTarget.value); }}
        />
        <span class="cap" id="name-help">
          {t.nameHelp}
        </span>
      </label>
      <div class="chips">
        {['iPhone', t.usbKey].map((name) => (
          <button type="button" class="chip" aria-pressed={value === name} onClick={() => { onChange(name); }}>
            {name}
          </button>
        ))}
      </div>
    </div>
  );
}
