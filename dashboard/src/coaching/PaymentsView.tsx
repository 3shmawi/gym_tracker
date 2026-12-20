import { useRef, useState } from 'preact/hooks';
import { useI18n } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { ConfirmDialog } from '../ui/PlanDialogs';
import { Icon } from '../ui/icons';
import { ErrorView, LoadingView, StateBlock } from '../ui/states';
import type { Load } from './ClientsView';
import { METHODS, NOTE_MAX, paymentProblem, daysBetween, type Fee, type Method, type Payment, type PaymentInput } from './fees';
import { dateText, dueText, methodText, problemText } from './feesText';
import { amountField, formatMoney, parseAmount } from './money';

/** What the view shows: the fee, the payments (newest first) and the coach's "today". */
export interface PaymentsData {
  readonly fee: Fee | null;
  readonly today: string;
  readonly more: boolean;
  readonly payments: readonly Payment[];
}

export type RecordForm = Omit<PaymentInput, 'membershipId'>;

export interface PaymentsViewProps {
  readonly online: boolean;
  readonly clientName: string;
  readonly data: Load<PaymentsData>;
  readonly earlier: 'idle' | 'loading' | 'failed';
  readonly onRetry: () => void;
  readonly onEarlier: () => void;
  /** Each resolves with the message to show when it did not work, or null. */
  readonly onSetFee: (piastres: number) => Promise<string | null>;
  readonly onRecord: (form: RecordForm) => Promise<string | null>;
  readonly onVoid: (payment: Payment) => Promise<string | null>;
}

const MONTHS = Array.from({ length: 12 }, (_, i) => i + 1);

function FeeDialog({ fee, clientName, onSave, onClose }: { readonly fee: Fee | null; readonly clientName: string; readonly onSave: (piastres: number) => Promise<string | null>; readonly onClose: () => void }) {
  const { t } = useI18n();
  const [raw, setRaw] = useState(fee && fee.monthlyFee > 0 ? amountField(fee.monthlyFee) : '');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const submit = () => {
    if (busy) return;
    const piastres = parseAmount(raw, { zero: true });
    if (piastres === null) {
      setError(t('fees.err.amountFee'));
      return;
    }
    setBusy(true);
    setError('');
    void onSave(piastres).then((message) => {
      if (message === null) onClose();
      else {
        setBusy(false);
        setError(message);
      }
    });
  };
  return (
    <Dialog titleId="fees-edit-title" onClose={onClose} initialFocus="#fees-fee-input">
      <form class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }} data-testid="fees-fee-form">
        <h2 class="h2 plain" id="fees-edit-title">{t('fees.editTitle', { name: clientName })}</h2>
        <p class="sub">{t('fees.editHint')}</p>
        <div class="field">
          <label for="fees-fee-input">{t('fees.amountLabel')}</label>
          <input id="fees-fee-input" class={`in${error !== '' ? ' bad' : ''}`} inputMode="decimal" autocomplete="off" dir="ltr" maxLength={24} value={raw} aria-invalid={error !== ''} aria-describedby="fees-fee-hint" data-testid="fees-fee-input" onInput={(event) => { setRaw(event.currentTarget.value); setError(''); }} />
          <span id="fees-fee-hint" class="hint">{t('fees.amountHint')}</span>
        </div>
        <div class="live" role="alert">{error !== '' ? <span class="errt" data-testid="fees-fee-error"><Icon name="alert" />{error}</span> : null}</div>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('fees.cancel')}</button>
          <button type="submit" class="btn pri" data-testid="fees-fee-save" disabled={busy}>{busy ? t('fees.saving') : t('fees.save')}</button>
        </div>
      </form>
    </Dialog>
  );
}

function RecordDialog({ fee, today, clientName, onSave, onClose }: { readonly fee: Fee | null; readonly today: string; readonly clientName: string; readonly onSave: (form: RecordForm) => Promise<string | null>; readonly onClose: () => void }) {
  const { t } = useI18n();
  // Made once when the form opens and kept for every retry of this payment.
  const clientKey = useRef(crypto.randomUUID());
  const monthly = fee && fee.monthlyFee > 0 ? fee.monthlyFee : null;
  const [covers, setCovers] = useState(1);
  const [raw, setRaw] = useState(monthly ? amountField(monthly) : '');
  const [touched, setTouched] = useState(false);
  const [method, setMethod] = useState<Method>('cash');
  const [paidOn, setPaidOn] = useState(today);
  const [note, setNote] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const noteLength = Array.from(note).length;
  const min = new Date(Date.parse(`${today}T00:00:00Z`) - 366 * 86_400_000).toISOString().slice(0, 10);
  const max = new Date(Date.parse(`${today}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);

  const pickCovers = (n: number) => {
    setCovers(n);
    // The amount follows the months until the coach types their own.
    if (monthly && !touched) setRaw(amountField(monthly * n));
  };

  const submit = () => {
    if (busy) return;
    const amount = parseAmount(raw);
    if (amount === null) {
      setError(t('fees.err.amount'));
      return;
    }
    const form: RecordForm = { clientKey: clientKey.current, amount, method, paidOn, coversMonths: covers, note: note.trim() };
    const problem = paymentProblem(form, today);
    if (problem !== null) {
      setError(problemText(t, problem));
      return;
    }
    setBusy(true);
    setError('');
    void onSave(form).then((message) => {
      if (message === null) onClose();
      else {
        setBusy(false);
        setError(message);
      }
    });
  };

  return (
    <Dialog titleId="fees-record-title" onClose={onClose} initialFocus="#fees-amount">
      <form class="stack-sm" noValidate onSubmit={(event) => { event.preventDefault(); submit(); }} data-testid="fees-record-form">
        <h2 class="h2 plain" id="fees-record-title">{t('fees.recordTitle', { name: clientName })}</h2>
        <p class="sub">{t('fees.recordHint', { name: clientName })}</p>
        <div class="field">
          <label for="fees-amount">{t('fees.amountLabel')}</label>
          <input id="fees-amount" class={`in${error !== '' ? ' bad' : ''}`} inputMode="decimal" autocomplete="off" dir="ltr" maxLength={24} value={raw} aria-invalid={error !== ''} aria-describedby="fees-amount-hint" data-testid="fees-amount" onInput={(event) => { setRaw(event.currentTarget.value); setTouched(true); setError(''); }} />
          <span id="fees-amount-hint" class="hint">{t('fees.amountHint')}</span>
        </div>
        <fieldset class="perms bare" data-testid="fees-method">
          <legend class="h3">{t('fees.method')}</legend>
          {METHODS.map((m) => (
            <label key={m} class="chk">
              <input type="radio" name="fees-method" value={m} checked={method === m} onChange={() => { setMethod(m); }} />
              <span class="plain-text">{methodText(t, m)}</span>
            </label>
          ))}
        </fieldset>
        <div class="field">
          <label for="fees-paid-on">{t('fees.paidOn')}</label>
          <input id="fees-paid-on" type="date" class="in" dir="ltr" min={min} max={max} value={paidOn} data-testid="fees-paid-on" onInput={(event) => { setPaidOn(event.currentTarget.value); setError(''); }} />
        </div>
        <div class="field">
          <label for="fees-covers">{t('fees.covers')}</label>
          <select id="fees-covers" class="in" value={covers} data-testid="fees-covers" onChange={(event) => { pickCovers(Number(event.currentTarget.value)); }}>
            {MONTHS.map((n) => (
              <option key={n} value={n}>{t('fees.coversOption', { n })}</option>
            ))}
          </select>
        </div>
        <div class="field">
          <label for="fees-note">{t('fees.note')}</label>
          <textarea id="fees-note" class="in" rows={2} dir="auto" value={note} aria-describedby="fees-note-count" data-testid="fees-note" onInput={(event) => { setNote(event.currentTarget.value); setError(''); }} />
          <span id="fees-note-count" class={`cap${noteLength > NOTE_MAX ? ' errt' : ''}`} data-testid="fees-note-count">{t('fees.noteCounter', { n: noteLength })}</span>
        </div>
        <div class="live" role="alert">{error !== '' ? <span class="errt" data-testid="fees-record-error"><Icon name="alert" />{error}</span> : null}</div>
        <div class="acts">
          <button type="button" class="btn" onClick={onClose}>{t('fees.cancel')}</button>
          <button type="submit" class="btn pri" data-testid="fees-record-save" disabled={busy || noteLength > NOTE_MAX}>{busy ? t('fees.saving') : t('fees.save')}</button>
        </div>
      </form>
    </Dialog>
  );
}

function Item({ payment, online, onAskVoid }: { readonly payment: Payment; readonly online: boolean; readonly onAskVoid: (p: Payment) => void }) {
  const { t, lang } = useI18n();
  const date = dateText(lang, payment.paidOn);
  const amount = formatMoney(lang, payment.amount);
  return (
    <li class={`panel pay${payment.voided ? ' voided' : ''}`} data-testid="fees-payment" data-id={payment.id} data-voided={payment.voided ? 'true' : 'false'}>
      <div class="pay-main">
        <b class="pay-amount nowrap" dir="auto" data-testid="fees-payment-amount">{amount}</b>
        <span class="cap">
          <time dateTime={payment.paidOn}>{date}</time> · {methodText(t, payment.method)} · {t('fees.coversShort', { n: payment.coversMonths })}
        </span>
        {payment.note !== null ? <p class="pay-note" dir="auto" data-testid="fees-payment-note">{payment.note}</p> : null}
      </div>
      <div class="pay-side">
        {payment.voided ? (
          <span class="badge err" data-testid="fees-payment-voided">{t('fees.voided')}</span>
        ) : (
          <button type="button" class="btn sm" data-testid="fees-void" aria-label={t('fees.voidAria', { amount, date })} disabled={!online} onClick={() => { onAskVoid(payment); }}>
            {t('fees.void')}
          </button>
        )}
      </div>
    </li>
  );
}

function Summary({ props, data, onEdit, onRecord }: { readonly props: PaymentsViewProps; readonly data: PaymentsData; readonly onEdit: () => void; readonly onRecord: () => void }) {
  const { t, lang } = useI18n();
  const { fee } = data;
  const until = fee?.paidUntil ?? null;
  const due = dueText(t, until, data.today);
  const late = until !== null && daysBetween(data.today, until) < 0;
  return (
    <section class="panel stack-sm" aria-labelledby="fees-top" data-testid="fees-summary">
      <h2 class="h2" id="fees-top">{t('fees.title')}</h2>
      <p class="cap">{t('fees.sub', { name: props.clientName })}</p>
      <div class="row-stats">
        <div class="stat" data-testid="fees-monthly">
          <span class="cap">{t('fees.monthly')}</span>
          <b class="nowrap" dir="auto">{fee && fee.monthlyFee > 0 ? formatMoney(lang, fee.monthlyFee) : t('fees.notSet')}</b>
          <button type="button" class="btn sm self-start" data-testid="fees-edit" aria-label={t('fees.editAria', { name: props.clientName })} disabled={!props.online} onClick={onEdit}>{t('fees.edit')}</button>
        </div>
        <div class="stat" data-testid="fees-until">
          {until === null ? (
            <b class="stat-text">{t('fees.noPayments')}</b>
          ) : (
            <>
              <b class="stat-text">{t('fees.paidUntil', { date: dateText(lang, until) })}</b>
              {due !== null ? <span class={`badge ${late ? 'err' : 'warn'}`} data-testid="fees-due">{due}</span> : null}
            </>
          )}
        </div>
      </div>
      <div class="acts-row">
        <button type="button" class="btn pri" data-testid="fees-record" disabled={!props.online} onClick={onRecord}>
          <Icon name="plus" />
          {t('fees.record')}
        </button>
      </div>
    </section>
  );
}

function Ready({ props, data }: { readonly props: PaymentsViewProps; readonly data: PaymentsData }) {
  const { t } = useI18n();
  const [dialog, setDialog] = useState<'fee' | 'record' | null>(null);
  const [askVoid, setAskVoid] = useState<Payment | null>(null);
  const [notice, setNotice] = useState('');
  const [problem, setProblem] = useState('');

  const done = (text: string) => (message: string | null): string | null => {
    if (message === null) {
      setNotice(text);
      setProblem('');
    }
    return message;
  };

  return (
    <>
      <div class="live" role="status" data-testid="fees-notice">{notice !== '' ? <span class="banner ok"><Icon name="check" />{notice}</span> : null}</div>
      <div class="live" role="alert">{problem !== '' ? <span class="errt" data-testid="fees-problem"><Icon name="alert" />{problem}</span> : null}</div>
      {!props.online ? <p class="cap" role="status" data-testid="fees-offline">{t('fees.offline')}</p> : null}
      <Summary props={props} data={data} onEdit={() => { setDialog('fee'); }} onRecord={() => { setDialog('record'); }} />
      {data.payments.length === 0 ? (
        <div class="panel" data-testid="fees-empty">
          <StateBlock icon="members" title={t('fees.empty', { name: props.clientName })}>{null}</StateBlock>
        </div>
      ) : (
        <>
          <ul class="mcards" aria-label={t('fees.listLabel', { name: props.clientName })} data-testid="fees-list">
            {data.payments.map((p) => (
              <Item key={p.id} payment={p} online={props.online} onAskVoid={setAskVoid} />
            ))}
          </ul>
          {data.more ? (
            <div class="msg-earlier">
              <button type="button" class="btn sm" data-testid="fees-earlier" disabled={props.earlier === 'loading' || !props.online} onClick={props.onEarlier}>
                {props.earlier === 'loading' ? t('fees.earlierLoading') : t('fees.earlier')}
              </button>
              {props.earlier === 'failed' ? <span class="errt" role="alert"><Icon name="alert" />{t('fees.earlierFailed')}</span> : null}
            </div>
          ) : null}
        </>
      )}
      {dialog === 'fee' ? <FeeDialog fee={data.fee} clientName={props.clientName} onSave={(piastres) => props.onSetFee(piastres).then(done(t('fees.feeSaved')))} onClose={() => { setDialog(null); }} /> : null}
      {dialog === 'record' ? <RecordDialog fee={data.fee} today={data.today} clientName={props.clientName} onSave={(form) => props.onRecord(form).then(done(t('fees.recorded')))} onClose={() => { setDialog(null); }} /> : null}
      {askVoid ? (
        <ConfirmDialog
          title={t('fees.voidTitle')}
          body={t('fees.voidBody')}
          action={t('fees.void')}
          onClose={() => { setAskVoid(null); }}
          onConfirm={() => {
            const target = askVoid;
            setAskVoid(null);
            setProblem('');
            void props.onVoid(target).then((message) => {
              if (message !== null) setProblem(message);
              else setNotice(t('fees.voidedDone'));
            });
          }}
        />
      ) : null}
    </>
  );
}

/** The client page's Payments tab: the fee, "paid until", the payments the coach recorded, record and void. Plain text only. */
export function PaymentsView(props: PaymentsViewProps) {
  const { data } = props;
  return (
    <div class="stack" data-testid="payments-tab">
      {data.state === 'loading' ? <LoadingView /> : data.state === 'failed' ? <ErrorView failure={data.failure} onRetry={props.onRetry} /> : <Ready props={props} data={data.value} />}
    </div>
  );
}
