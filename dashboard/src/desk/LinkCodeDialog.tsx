import { useEffect, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import { Dialog } from '../ui/Dialog';
import { LinkCodeError, type IssuedCode, type LinkCodeFailure } from '../desksync/links';
import { errorKey } from './errorText';

const FAILURE: Record<LinkCodeFailure, MessageKey> = {
  offline: 'dk.link.err.offline',
  not_synced: 'dk.link.err.not_synced',
  throttled: 'dk.link.err.throttled',
  not_active: 'dk.link.err.not_active',
  failed: 'dk.link.err.failed',
};

type State = { kind: 'loading' } | { kind: 'ready'; code: string } | { kind: 'error'; message: MessageKey };

/** The one-time code of a customer to type in the Azm app. Held in this component's state only: never stored, never logged. */
export function LinkCodeDialog({ name, request, onClose }: { readonly name: string; readonly request: () => Promise<IssuedCode>; readonly onClose: () => void }) {
  const { t } = useI18n();
  const [state, setState] = useState<State>({ kind: 'loading' });
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    let live = true;
    setState({ kind: 'loading' });
    request()
      .then((issued) => {
        if (live) setState({ kind: 'ready', code: issued.code });
      })
      .catch((error: unknown) => {
        if (live) setState({ kind: 'error', message: error instanceof LinkCodeError ? FAILURE[error.reason] : errorKey(error) });
      });
    return () => {
      live = false;
    };
    // `request` is a fresh closure each render; a new request only on a retry.
  }, [attempt]);
  return (
    <Dialog titleId="dk-link-title" onClose={onClose} initialFocus="[data-close]">
      <div class="stack">
        <h2 id="dk-link-title" class="h2">
          {t('dk.link.title', { name })}
        </h2>
        {state.kind === 'loading' ? (
          <p class="sub" role="status">
            {t('dk.link.loading')}
          </p>
        ) : null}
        {state.kind === 'ready' ? (
          <>
            <div class="dk-linkcode" role="status" aria-label={t('dk.link.code.label')}>
              {state.code}
            </div>
            <p class="sub">{t('dk.link.body')}</p>
            <p class="dk-note-s">{t('dk.link.valid')}</p>
          </>
        ) : null}
        {state.kind === 'error' ? (
          <p class="errt" role="alert">
            {t(state.message)}
          </p>
        ) : null}
        <div class="acts">
          {state.kind === 'error' ? (
            <button
              type="button"
              class="btn"
              onClick={() => {
                setAttempt((n) => n + 1);
              }}
            >
              {t('dk.link.retry')}
            </button>
          ) : null}
          <button type="button" class="btn pri" data-close onClick={onClose}>
            {t('dk.link.done')}
          </button>
        </div>
      </div>
    </Dialog>
  );
}
