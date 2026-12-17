import { useCallback, useEffect, useRef, useState } from 'preact/hooks';
import type { ManagedGym } from '../gyms/gyms';
import { useI18n, type MessageKey } from '../i18n';
import { Icon } from '../ui/icons';
import { LoadingView } from '../ui/states';
import { codePoints } from './announceText';
import type { DeskOwnerRepository, PayOptions } from './api';
import { REQUEST_TEXT_MAX } from './api';
import { cleanRequestText } from './requestText';

// "Pay by transfer" (docs/designs/member_requests.md 6.3): what the members see when they ask to
// renew in the app, and the two switches that turn renewal and freeze requests on. The checks here
// are the server's (migration 0048); the server answer still names the field that is wrong.
// The numbers and the note are the gym's, never logged.

export const INSTAPAY_HANDLE = /^[A-Za-z0-9._@-]{3,80}$/;
export const INSTAPAY_LINK = /^https:\/\/ipn\.eg\/[A-Za-z0-9._~/?=&%@+:#-]*$/;
export const WALLET = /^01[0-9]{9}$/;

export type PayField = 'instapay' | 'wallet' | 'note';

/** The field that is wrong, or null. Blank means "not set" and is fine. */
export function badField(instapay: string, wallet: string, note: string): PayField | null {
  const i = instapay.trim();
  if (i !== '' && !(INSTAPAY_HANDLE.test(i) || (i.length <= 80 && INSTAPAY_LINK.test(i)))) return 'instapay';
  const w = wallet.trim();
  if (w !== '' && !WALLET.test(w)) return 'wallet';
  const n = note.trim();
  if (n !== '' && cleanRequestText(n) === null) return 'note';
  return null;
}

const ERR_KEY: Readonly<Record<PayField | 'switch', MessageKey>> = {
  instapay: 'owd.pay.err.bad_instapay',
  wallet: 'owd.pay.err.bad_wallet',
  note: 'owd.pay.err.bad_note',
  switch: 'owd.pay.err.bad_switch',
};

type Load = { readonly state: 'loading' } | { readonly state: 'failed' } | { readonly state: 'ready' };

export function PayOptionsCard({ gym, desk, online }: { readonly gym: ManagedGym; readonly desk: DeskOwnerRepository; readonly online: boolean }) {
  const { t } = useI18n();
  const [load, setLoad] = useState<Load>({ state: 'loading' });
  const [instapay, setInstapay] = useState('');
  const [wallet, setWallet] = useState('');
  const [note, setNote] = useState('');
  const [renew, setRenew] = useState(false);
  const [freeze, setFreeze] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ readonly tone: 'ok' | 'err'; readonly text: string } | null>(null);
  const live = useRef(true);

  const fetchOptions = useCallback(async () => {
    setLoad({ state: 'loading' });
    const result = await desk.payOptions(gym.id);
    if (!live.current) return;
    if (!result.ok) {
      setLoad({ state: 'failed' });
      return;
    }
    const o = result.value;
    setInstapay(o.instapay ?? '');
    setWallet(o.wallet ?? '');
    setNote(o.note ?? '');
    setRenew(o.renewEnabled);
    setFreeze(o.freezeEnabled);
    setLoad({ state: 'ready' });
  }, [desk, gym.id]);

  useEffect(() => {
    live.current = true;
    void fetchOptions();
    return () => {
      live.current = false;
    };
  }, [fetchOptions]);

  if (load.state === 'loading') {
    return (
      <section class="panel" aria-labelledby="owd-pay-title" data-testid="pay-card">
        <h2 class="h2" id="owd-pay-title">{t('owd.pay.title')}</h2>
        <LoadingView />
      </section>
    );
  }
  if (load.state === 'failed') {
    return (
      <section class="panel stack-sm" aria-labelledby="owd-pay-title" data-testid="pay-card">
        <h2 class="h2" id="owd-pay-title">{t('owd.pay.title')}</h2>
        <p class="errt" data-testid="pay-load-failed">
          <Icon name="alert" /> {t('owd.pay.loadFailed')}
        </p>
        <div class="acts-row">
          <button type="button" class="btn" data-testid="pay-retry" onClick={() => void fetchOptions()}>
            {t('owd.pay.retry')}
          </button>
        </div>
      </section>
    );
  }

  const wrong = badField(instapay, wallet, note);
  const noteLen = codePoints(note.trim());
  const clear = (): void => {
    setMessage(null);
  };

  const save = async () => {
    if (busy || wrong !== null) return;
    setBusy(true);
    setMessage(null);
    const options: PayOptions = {
      instapay: instapay.trim() === '' ? null : instapay.trim(),
      wallet: wallet.trim() === '' ? null : wallet.trim(),
      note: note.trim() === '' ? null : cleanRequestText(note),
      renewEnabled: renew,
      freezeEnabled: freeze,
    };
    const result = await desk.setPayOptions(gym.id, options);
    if (!live.current) return;
    setBusy(false);
    if (!result.ok) {
      setMessage({ tone: 'err', text: t(result.failure.kind === 'offline' ? 'owd.errOffline' : result.failure.kind === 'forbidden' ? 'owd.errForbidden' : 'owd.errServer') });
      return;
    }
    if (!result.value.ok) {
      setMessage({ tone: 'err', text: t(ERR_KEY[result.value.error === 'bad_switch' ? 'switch' : (result.value.error.slice(4) as PayField)]) });
      return;
    }
    setMessage({ tone: 'ok', text: t('owd.pay.saved') });
  };

  const shown = [instapay.trim(), wallet.trim(), note.trim()].filter((x) => x !== '');

  return (
    <section class="panel stack-sm" aria-labelledby="owd-pay-title" data-testid="pay-card">
      <h2 class="h2" id="owd-pay-title">{t('owd.pay.title')}</h2>
      <p class="cap">{t('owd.pay.intro')}</p>
      <div class="field">
        <label for="pay-instapay">{t('owd.pay.instapay')}</label>
        <input
          id="pay-instapay"
          class={`in plain-text${wrong === 'instapay' ? ' bad' : ''}`}
          type="text"
          dir="ltr"
          autocomplete="off"
          value={instapay}
          aria-invalid={wrong === 'instapay'}
          aria-describedby="pay-instapay-hint"
          data-testid="pay-instapay"
          onInput={(event) => {
            setInstapay(event.currentTarget.value);
            clear();
          }}
        />
        <span id="pay-instapay-hint" class={wrong === 'instapay' ? 'errt' : 'hint'} data-testid="pay-instapay-hint">
          {wrong === 'instapay' ? <Icon name="alert" /> : null}
          {wrong === 'instapay' ? t(ERR_KEY.instapay) : t('owd.pay.instapayHint')}
        </span>
      </div>
      <div class="field">
        <label for="pay-wallet">{t('owd.pay.wallet')}</label>
        <input
          id="pay-wallet"
          class={`in plain-text${wrong === 'wallet' ? ' bad' : ''}`}
          type="text"
          inputMode="numeric"
          dir="ltr"
          autocomplete="off"
          value={wallet}
          aria-invalid={wrong === 'wallet'}
          aria-describedby="pay-wallet-hint"
          data-testid="pay-wallet"
          onInput={(event) => {
            setWallet(event.currentTarget.value);
            clear();
          }}
        />
        <span id="pay-wallet-hint" class={wrong === 'wallet' ? 'errt' : 'hint'} data-testid="pay-wallet-hint">
          {wrong === 'wallet' ? <Icon name="alert" /> : null}
          {wrong === 'wallet' ? t(ERR_KEY.wallet) : t('owd.pay.walletHint')}
        </span>
      </div>
      <div class="field">
        <label for="pay-note">{t('owd.pay.note')}</label>
        <textarea
          id="pay-note"
          class={`in step-in plain-text${wrong === 'note' ? ' bad' : ''}`}
          rows={2}
          value={note}
          aria-invalid={wrong === 'note'}
          aria-describedby="pay-note-hint"
          data-testid="pay-note"
          onInput={(event) => {
            setNote(event.currentTarget.value);
            clear();
          }}
        />
        <span id="pay-note-hint" class={wrong === 'note' ? 'errt' : 'hint'} data-testid="pay-note-hint">
          {wrong === 'note' ? <Icon name="alert" /> : null}
          {wrong === 'note' ? t(ERR_KEY.note) : `${t('owd.pay.noteHint')} · ${t('owr.counter', { n: noteLen, max: REQUEST_TEXT_MAX })}`}
        </span>
      </div>
      <label class="chk">
        <input type="checkbox" data-testid="pay-renew" checked={renew} onChange={(event) => { setRenew(event.currentTarget.checked); clear(); }} />
        <span>{t('owd.pay.renew')}</span>
      </label>
      <label class="chk">
        <input type="checkbox" data-testid="pay-freeze" checked={freeze} onChange={(event) => { setFreeze(event.currentTarget.checked); clear(); }} />
        <span>{t('owd.pay.freeze')}</span>
      </label>
      <div class="stack-sm" data-testid="pay-preview">
        <h3 class="cap">{t('owd.pay.preview')}</h3>
        {shown.length === 0 ? (
          <p class="cap">{t('owd.pay.previewNone')}</p>
        ) : (
          <ul class="pay-prev">
            {shown.map((line) => (
              <li key={line} class="plain-text">
                <bdi>{line}</bdi>
              </li>
            ))}
          </ul>
        )}
      </div>
      <div class="live" role="status">
        {message ? (
          <div class={`banner ${message.tone}`} data-testid={message.tone === 'ok' ? 'pay-saved' : 'pay-error'}>
            <Icon name={message.tone === 'ok' ? 'check' : 'alert'} />
            {message.text}
          </div>
        ) : null}
      </div>
      <div class="acts-row">
        <button type="button" class="btn pri" data-testid="pay-save" disabled={!online || busy || wrong !== null} onClick={() => void save()}>
          {busy ? t('owd.pay.saving') : t('owd.pay.save')}
        </button>
      </div>
    </section>
  );
}
