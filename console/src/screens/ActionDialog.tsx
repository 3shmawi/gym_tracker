// A sensitive action: says what will happen, asks for the passkey again, does it.
import type { PublicKeyCredentialCreationOptionsJSON } from '@simplewebauthn/browser';
import { useState } from 'preact/hooks';
import { call } from '../core/api.ts';
import { parseLabel } from '../core/input.ts';
import { createPasskey, usePasskey } from '../core/passkeys.ts';
import type { Passkey } from '../core/shapes.ts';
import { errorText, fill, useI18n, type ErrorKind } from '../i18n/index.ts';
import { Button, Dialog, ErrorText, useAlive } from '../ui/parts.tsx';
import { LabelField } from './LabelField.tsx';

export type Action = { kind: 'add' } | { kind: 'revoke'; passkey: Passkey } | { kind: 'sign_out_everywhere' };

export function ActionDialog({ action, onDone, onClose, onGone, onStale }: {
  action: Action;
  onDone: () => void;
  onClose: () => void;
  onGone: (error: 'no_session' | 'not_found') => void;
  /** The list on the page no longer matches the server. */
  onStale: () => void;
}) {
  const { t } = useI18n();
  const [label, setLabel] = useState(t.usbKey);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<ErrorKind | 'name' | null>(null);
  // Set once an added passkey was confirmed. A second tap makes it: browsers
  // want a fresh one for each passkey prompt.
  const [creation, setCreation] = useState<PublicKeyCredentialCreationOptionsJSON | null>(null);
  const alive = useAlive();

  function fail(kind: ErrorKind | 'stale') {
    if (kind === 'stale') return;
    if (kind === 'no_session' || kind === 'not_found') { onGone(kind); return; }
    if (kind === 'blocked' || kind === 'last_two' || kind === 'passkey_not_found') onStale();
    setError(kind);
    setBusy(false);
  }

  async function confirm() {
    setBusy(true);
    setError(null);
    const name = action.kind === 'add' ? 'add_passkey' : action.kind === 'revoke' ? 'revoke_passkey' : action.kind;
    const params = action.kind === 'revoke' ? { passkey_id: action.passkey.id } : {};
    const options = await call('confirm_options', { action: name, params });
    if (!alive()) return;
    if (!options.ok) { fail(options.error); return; }
    const passkey = await usePasskey(options.data.options);
    if (!alive()) return;
    if (!passkey.ok) { fail(passkey.error); return; }
    const proof = passkey.response;
    if (action.kind === 'add') {
      const answer = await call('add_passkey_options', { confirm: proof });
      if (!alive()) return;
      if (!answer.ok) { fail(answer.error); return; }
      setCreation(answer.data.options);
      setBusy(false); return;
    }
    const answer =
      action.kind === 'revoke'
        ? await call('revoke_passkey', { passkey_id: action.passkey.id, confirm: proof })
        : await call('sign_out_everywhere', { confirm: proof });
    if (!alive()) return;
    if (!answer.ok) { fail(answer.error); return; }
    onDone();
  }

  async function save(options: PublicKeyCredentialCreationOptionsJSON) {
    const name = parseLabel(label);
    if (name === null) { setError('name'); return; }
    setBusy(true);
    setError(null);
    const passkey = await createPasskey(options);
    if (!alive()) return;
    // The server's challenge is still good: the same button tries again.
    if (!passkey.ok) { fail(passkey.error); return; }
    const answer = await call('register', { label: name, response: passkey.response });
    if (!alive()) return;
    if (!answer.ok) {
      setCreation(null);
      fail(answer.error); return;
    }
    onDone();
  }

  const title = action.kind === 'add' ? t.addTitle : action.kind === 'revoke' ? fill(t.revokeTitle, { label: `\u2068${action.passkey.label}\u2069` }) : t.signOutAllTitle;
  const message = error === null ? null : error === 'name' ? t.nameInvalid : errorText(t, error, 'action');
  return (
    <Dialog title={title} onClose={onClose}>
      <p>{action.kind === 'add' ? (creation ? t.addConfirmed : t.addBody) : action.kind === 'revoke' ? t.revokeBody : t.signOutAllBody}</p>
      {action.kind === 'revoke' && action.passkey.current && <p class="error">{t.revokeSelf}</p>}
      {action.kind === 'add' && <LabelField value={label} invalid={error === 'name'} onChange={setLabel} />}
      <ErrorText text={message} />
      <div class="actions">
        {creation ? (
          <Button kind="primary" icon="plus" busy={busy} onClick={() => void save(creation)} testid="dialog-save">
            {t.addSave}
          </Button>
        ) : (
          <Button kind={action.kind === 'add' ? 'primary' : 'danger'} icon="face" busy={busy} onClick={() => void confirm()} testid="dialog-confirm">
            {action.kind === 'add' ? t.addContinue : action.kind === 'revoke' ? t.revokeContinue : t.signOutAllContinue}
          </Button>
        )}
        <Button onClick={onClose} testid="dialog-cancel">
          {t.cancel}
        </Button>
      </div>
    </Dialog>
  );
}
