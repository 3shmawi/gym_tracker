import { useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { parseLabel } from '../core/input.ts';
import { createPasskey } from '../core/passkeys.ts';
import { endSession } from '../core/session.ts';
import { errorText, fill, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Banner, Button, ErrorText, Item, Tile, Title, useAlive } from '../ui/parts.tsx';
import { LabelField } from './LabelField.tsx';

export function Setup({ recovery, onDone, onCancel, onGone }: { recovery: boolean; onDone: () => void; onCancel: () => void; onGone: (error: 'no_session' | 'not_found') => void }) {
  const { t } = useI18n();
  const [first, setFirst] = useState<string | null>(null);
  const [label, setLabel] = useState('iPhone');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ErrorKind | 'name' | null>(null);
  const alive = useAlive();

  function fail(kind: ErrorKind | 'stale') {
    if (kind === 'stale') return;
    if (kind === 'no_session' || kind === 'not_found') onGone(kind);
    else {
      setError(kind);
      setBusy(false);
    }
  }

  async function save() {
    const name = parseLabel(label);
    if (name === null) { setError('name'); return; }
    setBusy(true);
    setError(null);
    const options = await call('register_options', {});
    if (!alive()) return;
    if (!options.ok) { fail(options.error); return; }
    const passkey = await createPasskey(options.data.options);
    if (!alive()) return;
    if (!passkey.ok) { fail(passkey.error); return; }
    const answer = await call('register', { label: name, response: passkey.response });
    if (!alive()) return;
    if (!answer.ok) { fail(answer.error); return; }
    if (answer.data.done) {
      // The server closed every session, this one too.
      endSession();
      onDone(); return;
    }
    setFirst(name);
    setLabel(t.usbKey);
    setBusy(false);
  }

  function cancel() {
    // Best effort: the request leaves before the token is forgotten.
    void call('sign_out', {});
    endSession();
    onCancel();
  }

  const second = first !== null;
  const message = error === null ? null : error === 'name' ? t.nameInvalid : errorText(t, error, 'action');
  return (
    <>
      <Tile tone="ok" icon="key" big />
      <div>
        <Title key={second ? 'second' : 'first'}>{second ? t.setupTitle2 : t.setupTitle1}</Title>
        <p class="sub">{t.setupBody}</p>
      </div>
      {recovery && (
        <Banner tone="info" icon="shield" title={t.oldWorkTitle} testid="old-passkeys">
          {t.oldWorkBody}
        </Banner>
      )}
      <ul class="list">
        <Item tone={second ? 'ok' : 'warn'} icon={second ? 'check' : 'key'} title={t.slot1}>
          {second ? <bdi>{fill(t.saved, { label: first })}</bdi> : t.notSaved}
        </Item>
        <Item tone="warn" icon="key" title={t.slot2}>
          {t.notSaved}
        </Item>
      </ul>
      {second && (
        <Banner tone="warn" icon="alert" title={t.appleTitle} testid="apple">
          {t.appleBody}
        </Banner>
      )}
      <LabelField value={label} invalid={error === 'name'} onChange={setLabel} />
      <ErrorText text={message} />
      <Button kind="primary" full icon="plus" busy={busy} onClick={() => void save()} testid="save-passkey">
        {second ? t.save2 : t.save1}
      </Button>
      <Button kind="quiet" full disabled={busy} onClick={cancel} testid="cancel-setup">
        {t.cancelSetup}
      </Button>
    </>
  );
}
