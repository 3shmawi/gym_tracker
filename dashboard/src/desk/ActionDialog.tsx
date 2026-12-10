import type { ComponentChildren } from 'preact';
import { useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n } from '../i18n';
import { errorKey } from './errorText';

/** One question to the person at the counter: confirm, with or without a required reason. */
export interface ActionAsk {
  title: string;
  body?: string;
  /** The label of a whole-number field shown before the reason (days, …); leave out for none. */
  numberLabel?: string;
  /** The label of the reason field; leave out for a plain confirmation. */
  reasonLabel?: string;
  confirm: string;
  danger?: boolean;
  /** Runs on confirm; a thrown error is shown in the dialog (which stays open). */
  run: (reason: string, number: string) => Promise<void>;
}

interface Pending {
  ask: ActionAsk;
  resolve: (done: boolean) => void;
}

/** The dialog itself: a title, a note, an optional reason field, Cancel / Confirm. */
export function ActionDialogView({ ask, error, busy, onSubmit, onCancel }: { readonly ask: Pick<ActionAsk, 'title' | 'body' | 'numberLabel' | 'reasonLabel' | 'confirm' | 'danger'>; readonly error: string | null; readonly busy: boolean; readonly onSubmit: (reason: string, number: string) => void; readonly onCancel: () => void }) {
  const { t } = useI18n();
  const [reason, setReason] = useState('');
  const [number, setNumber] = useState('');
  const asking = ask.reasonLabel !== undefined || ask.numberLabel !== undefined;
  return (
    <Dialog titleId="dk-action-title" onClose={onCancel} {...(asking ? { initialFocus: 'input' } : {})}>
      <form
        class="stack"
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy) onSubmit(reason, number);
        }}
      >
        <h2 id="dk-action-title" class="h2">
          {ask.title}
        </h2>
        {ask.body === undefined ? null : <p class="sub">{ask.body}</p>}
        {ask.numberLabel === undefined ? null : (
          <div class="field">
            <label for="dk-action-number">{ask.numberLabel}</label>
            <input id="dk-action-number" class="in narrow-field" inputMode="numeric" dir="ltr" autoComplete="off" maxLength={6} value={number} onInput={(e) => { setNumber(e.currentTarget.value); }} />
          </div>
        )}
        {ask.reasonLabel === undefined ? (
          error === null ? null : (
            <p class="errt" role="alert">
              {error}
            </p>
          )
        ) : (
          <div class="field">
            <label for="dk-action-reason">{ask.reasonLabel}</label>
            <input id="dk-action-reason" class={`in${error === null ? '' : ' bad'}`} autoComplete="off" value={reason} aria-invalid={error !== null} aria-describedby={error === null ? undefined : 'dk-action-err'} onInput={(e) => { setReason(e.currentTarget.value); }} />
            {error === null ? null : (
              <p id="dk-action-err" class="errt" role="alert">
                {error}
              </p>
            )}
          </div>
        )}
        <div class="acts">
          <button type="button" class="btn" onClick={onCancel}>
            {t('dk.cancel')} <kbd>Esc</kbd>
          </button>
          <button type="submit" class={`btn ${ask.danger === true ? 'danger' : 'pri'}`} disabled={busy}>
            {ask.confirm} <kbd>Enter</kbd>
          </button>
        </div>
      </form>
    </Dialog>
  );
}

/**
 * `ask(...)` opens the dialog and answers true once `run` succeeded, false when
 * it is cancelled. Render `dialog` somewhere in the tree.
 */
export function useActionDialog(): { ask: (ask: ActionAsk) => Promise<boolean>; dialog: ComponentChildren } {
  const { t } = useI18n();
  const [pending, setPending] = useState<Pending | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [turn, setTurn] = useState(0);

  const ask = (next: ActionAsk): Promise<boolean> =>
    new Promise<boolean>((resolve) => {
      setError(null);
      setBusy(false);
      setTurn((n) => n + 1);
      setPending({ ask: next, resolve });
    });

  const finish = (done: boolean): void => {
    pending?.resolve(done);
    setPending(null);
  };

  const dialog =
    pending === null ? null : (
      <ActionDialogView
        key={turn}
        ask={pending.ask}
        error={error}
        busy={busy}
        onCancel={() => {
          finish(false);
        }}
        onSubmit={(reason, number) => {
          setBusy(true);
          setError(null);
          pending.ask
            .run(reason, number)
            .then(() => {
              setBusy(false);
              finish(true);
            })
            .catch((failure: unknown) => {
              setBusy(false);
              setError(t(errorKey(failure)));
            });
        }}
      />
    );
  return { ask, dialog };
}
