import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import { Dialog } from '../ui/Dialog';
import { useI18n, type MessageKey } from '../i18n';
import { isMethod, METHODS, type Method } from '../desksync/payments';
import { errorField, errorKey } from './errorText';
import { moneyText, parseMoney } from './format';

/** One money question to the person at the counter (collect a debt, refund, open a shift). */
export interface AmountAsk {
  title: string;
  body?: string;
  amountLabel: string;
  /** Piastres in the field when the dialog opens; null for an empty field. */
  amount: number | null;
  /** Show the payment method chips (cash, card, wallet, transfer). */
  methods?: boolean;
  /** A text field after the amount (the reason of a refund); leave out for none. */
  textLabel?: string;
  confirm: string;
  danger?: boolean;
  /** Runs on confirm; a thrown error is shown in the dialog (which stays open). */
  run: (answer: { amount: number; method: Method; text: string }) => Promise<void>;
}

interface Pending {
  ask: AmountAsk;
  resolve: (done: boolean) => void;
}

const METHOD_LABEL: Record<Method, MessageKey> = { cash: 'dk.pay.cash', card: 'dk.pay.card', wallet: 'dk.pay.wallet', transfer: 'dk.pay.transfer' };

export interface AmountError {
  key: MessageKey;
  /** `amount` or `text` when the message belongs to a field. */
  field: 'amount' | 'text' | null;
}

const AMOUNT_FIELDS = new Set(['amount', 'float']);
const TEXT_FIELDS = new Set(['reason', 'note']);

/** The dialog itself: an amount, optional method chips, an optional text, Cancel / Confirm. */
export function AmountDialogView({ ask, error, busy, onSubmit, onCancel }: { readonly ask: AmountAsk; readonly error: AmountError | null; readonly busy: boolean; readonly onSubmit: (amountText: string, method: Method, text: string) => void; readonly onCancel: () => void }) {
  const { t } = useI18n();
  const [amountText, setAmountText] = useState(ask.amount === null ? '' : moneyText(ask.amount));
  const [method, setMethod] = useState<Method>('cash');
  const [text, setText] = useState('');
  const amountRef = useRef<HTMLInputElement>(null);
  useEffect(() => {
    amountRef.current?.select();
  }, []);
  const fieldError = (field: 'amount' | 'text', id: string): ComponentChildren =>
    error?.field === field ? (
      <p id={id} class="errt" role="alert">
        {t(error.key)}
      </p>
    ) : null;
  return (
    <Dialog titleId="dk-amt-title" onClose={onCancel} initialFocus="input">
      <form
        class="stack"
        onSubmit={(event) => {
          event.preventDefault();
          if (!busy) onSubmit(amountText, method, text);
        }}
      >
        <h2 id="dk-amt-title" class="h2">
          {ask.title}
        </h2>
        {ask.body === undefined ? null : <p class="sub">{ask.body}</p>}
        <div class="field">
          <label for="dk-amt-amount">{ask.amountLabel}</label>
          <input
            id="dk-amt-amount"
            ref={amountRef}
            class={`in dk-money-in${error?.field === 'amount' ? ' bad' : ''}`}
            dir="ltr"
            inputMode="decimal"
            autoComplete="off"
            value={amountText}
            aria-invalid={error?.field === 'amount'}
            aria-describedby={error?.field === 'amount' ? 'dk-amt-amount-err' : undefined}
            onInput={(e) => {
              setAmountText(e.currentTarget.value);
            }}
          />
          {fieldError('amount', 'dk-amt-amount-err')}
        </div>
        {ask.methods === true ? (
          <fieldset class="dk-fieldset">
            <legend>{t('dk.sub.payment')}</legend>
            <div class="seg dk-methods">
              {METHODS.map((m) => (
                <button
                  key={m}
                  type="button"
                  class={method === m ? 'on' : ''}
                  aria-pressed={method === m}
                  onClick={() => {
                    setMethod(m);
                  }}
                >
                  {t(METHOD_LABEL[m])}
                </button>
              ))}
            </div>
          </fieldset>
        ) : null}
        {ask.textLabel === undefined ? null : (
          <div class="field">
            <label for="dk-amt-text">{ask.textLabel}</label>
            <input
              id="dk-amt-text"
              class={`in${error?.field === 'text' ? ' bad' : ''}`}
              autoComplete="off"
              value={text}
              aria-invalid={error?.field === 'text'}
              aria-describedby={error?.field === 'text' ? 'dk-amt-text-err' : undefined}
              onInput={(e) => {
                setText(e.currentTarget.value);
              }}
            />
            {fieldError('text', 'dk-amt-text-err')}
          </div>
        )}
        {error !== null && error.field === null ? (
          <p class="errt" role="alert">
            {t(error.key)}
          </p>
        ) : null}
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
export function useAmountDialog(): { ask: (ask: AmountAsk) => Promise<boolean>; dialog: ComponentChildren } {
  const [pending, setPending] = useState<Pending | null>(null);
  const [error, setError] = useState<AmountError | null>(null);
  const [busy, setBusy] = useState(false);
  const [turn, setTurn] = useState(0);

  const ask = (next: AmountAsk): Promise<boolean> =>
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
      <AmountDialogView
        key={turn}
        ask={pending.ask}
        error={error}
        busy={busy}
        onCancel={() => {
          finish(false);
        }}
        onSubmit={(amountText, method, text) => {
          const amount = parseMoney(amountText);
          if (amount === null) {
            setError({ key: 'dk.err.invalid', field: 'amount' });
            return;
          }
          setBusy(true);
          setError(null);
          pending.ask
            .run({ amount, method: isMethod(method) ? method : 'cash', text })
            .then(() => {
              setBusy(false);
              finish(true);
            })
            .catch((failure: unknown) => {
              setBusy(false);
              const field = errorField(failure) ?? '';
              setError({ key: errorKey(failure), field: AMOUNT_FIELDS.has(field) ? 'amount' : TEXT_FIELDS.has(field) ? 'text' : null });
            });
        }}
      />
    );
  return { ask, dialog };
}
