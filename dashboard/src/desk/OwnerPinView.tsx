import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n } from '../i18n';

/** The owner PIN, once, for one action (board 1). The PIN lives in this component only and is cleared on every answer. */
export function OwnerPinView({ action, extra, wrong, busy, onSubmit, onCancel }: { readonly action: string; readonly extra?: string | undefined; readonly wrong: boolean; readonly busy: boolean; readonly onSubmit: (pin: string) => void; readonly onCancel: () => void }) {
  const { t } = useI18n();
  const [pin, setPin] = useState('');
  return (
    <Dialog titleId="dk-owner-title" onClose={onCancel} initialFocus="input">
      <form
        class="stack"
        onSubmit={(event) => {
          event.preventDefault();
          if (busy || pin === '') return;
          const typed = pin;
          setPin('');
          onSubmit(typed);
        }}
      >
        <h2 id="dk-owner-title" class="h2">
          {t('dk.owner.title')}
        </h2>
        <p class="sub">{t('dk.owner.body', { action })}</p>
        {extra === undefined ? null : <p class="cap dk-pin-extra">{extra}</p>}
        <div class="field">
          <label for="dk-owner-pin">{t('dk.owner.label')}</label>
          <input id="dk-owner-pin" class="in dk-pin-in" type="password" inputMode="numeric" autoComplete="off" maxLength={6} dir="ltr" value={pin} aria-invalid={wrong} onInput={(e) => { setPin(e.currentTarget.value); }} />
        </div>
        {wrong ? (
          <p class="errt" role="alert">
            {t('dk.owner.wrong')}
          </p>
        ) : null}
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="submit" class="btn pri" disabled={busy || pin === ''}>
            {t('dk.owner.open')} <kbd>Enter</kbd>
          </button>
        </div>
      </form>
    </Dialog>
  );
}
