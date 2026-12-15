// The update screens of the desk (docs/designs/desk_releases.md 6.11): the "Restart to update" chip,
// its dialog and the card on the Cash page. The data is `desksync/updates.ts`; Rust does the work.
import { useEffect, useState } from 'preact/hooks';
import { useI18n, type MessageKey } from '../i18n';
import type { UpdateSnapshot, Updater, WaitReason } from '../desksync/updates';
import { Dialog } from '../ui/Dialog';

/** What the shell hands to the places that offer the restart. */
export interface UpdateUi {
  version: string;
  rollback: boolean;
  /** Why the restart must wait; empty when it may start. */
  waiting: WaitReason[];
  installing: boolean;
  /** An `update_install` error code from the last try. */
  error: string | null;
  onRestart: () => void;
}

/** The updater's state, re-read on every change. */
export function useUpdateSnapshot(updater: Updater): UpdateSnapshot {
  const [snapshot, setSnapshot] = useState<UpdateSnapshot>(updater.getSnapshot());
  useEffect(() => {
    setSnapshot(updater.getSnapshot());
    return updater.subscribe(setSnapshot);
  }, [updater]);
  return snapshot;
}

/** Holds the update back while [active] is true (a backup, a restore, an import, ...). */
export function useHold(updater: Updater, reason: WaitReason, active: boolean): void {
  useEffect(() => {
    if (!active) return undefined;
    return updater.hold(reason);
  }, [updater, reason, active]);
}

/** What is on the screen right now: dialogs (any form with input is one) and a print job. */
export function useScreenBusy(): { dialogs: number; printing: boolean } {
  const [state, setState] = useState({ dialogs: 0, printing: false });
  useEffect(() => {
    const read = (): void => {
      const dialogs = document.querySelectorAll('[role="dialog"]').length;
      const printing = document.querySelector('.dk-print-host') !== null;
      setState((old) => (old.dialogs === dialogs && old.printing === printing ? old : { dialogs, printing }));
    };
    read();
    const observer = new MutationObserver(read);
    observer.observe(document.body, { childList: true, subtree: true });
    window.addEventListener('beforeprint', read);
    window.addEventListener('afterprint', read);
    return () => {
      observer.disconnect();
      window.removeEventListener('beforeprint', read);
      window.removeEventListener('afterprint', read);
    };
  }, []);
  return state;
}

const WAIT_KEY: Record<WaitReason, MessageKey> = {
  shift: 'dk.update.wait.shift',
  dialog: 'dk.update.wait.dialog',
  printing: 'dk.update.wait.printing',
  backup: 'dk.update.wait.backup',
  restore: 'dk.update.wait.restore',
  import: 'dk.update.wait.import',
  pairing: 'dk.update.wait.pairing',
  upload: 'dk.update.wait.upload',
  sync: 'dk.update.wait.sync',
};

const ERROR_KEY: Record<string, MessageKey> = {
  not_available: 'dk.update.err.not_available',
  backup: 'dk.update.err.backup',
};

/** The reasons as one sentence for the tooltip. */
function useWaitText(waiting: readonly WaitReason[]): string {
  const { t } = useI18n();
  return waiting.map((reason) => t(WAIT_KEY[reason])).join(' ');
}

/**
 * The chip in the top bar. While the restart must wait it stays on screen,
 * `aria-disabled`, and its tooltip (and description) says why.
 */
export function UpdateChip({ update }: { readonly update: UpdateUi }) {
  const { t } = useI18n();
  const wait = useWaitText(update.waiting);
  const blocked = update.waiting.length > 0;
  return (
    <>
      <button
        type="button"
        class={`dk-update${blocked ? ' wait' : ''}`}
        data-testid="dk-update"
        aria-disabled={blocked}
        aria-describedby="dk-update-why"
        title={blocked ? wait : t('dk.update.chipReady', { version: update.version })}
        onClick={() => {
          if (!blocked) update.onRestart();
        }}
      >
        {t('dk.update.chip')}
      </button>
      <span id="dk-update-why" class="sr-only">
        {blocked ? wait : t('dk.update.chipReady', { version: update.version })}
      </span>
    </>
  );
}

/** "Restart now" / "Not now". The backup copy and the closing of the database happen in Rust. */
export function UpdateDialog({ update, onLater }: { readonly update: UpdateUi; readonly onLater: () => void }) {
  const { t } = useI18n();
  const wait = useWaitText(update.waiting);
  const blocked = update.waiting.length > 0 || update.installing;
  const error = update.error === null ? null : t(ERROR_KEY[update.error] ?? 'dk.update.err.generic');
  return (
    <Dialog titleId="dk-update-title" onClose={update.installing ? () => undefined : onLater}>
      <div class="stack" data-testid="dk-update-dialog">
        <h2 id="dk-update-title" class="h2">
          {t('dk.update.dialog.title', { version: update.version })}
        </h2>
        <p class="sub">{t(update.rollback ? 'dk.update.dialog.rollback' : 'dk.update.dialog.body', { version: update.version })}</p>
        {update.installing ? (
          <p class="sub" role="status">
            {t('dk.update.dialog.installing')}
          </p>
        ) : null}
        {update.waiting.length > 0 ? (
          <p class="cap" role="status">
            {wait}
          </p>
        ) : null}
        {error === null ? null : (
          <p class="errt" role="alert">
            {error}
          </p>
        )}
        <div class="acts">
          <button type="button" class="btn" disabled={update.installing} onClick={onLater}>
            {t('dk.update.dialog.later')} <kbd>Esc</kbd>
          </button>
          <button type="button" class="btn pri" disabled={blocked} data-testid="dk-update-restart" onClick={update.onRestart}>
            {t('dk.update.dialog.restart')}
          </button>
        </div>
      </div>
    </Dialog>
  );
}

/** The Cash page when no shift is open: the shift is closed, the best time to restart. */
export function UpdateCard({ update }: { readonly update: UpdateUi }) {
  const { t } = useI18n();
  const wait = useWaitText(update.waiting);
  const blocked = update.waiting.length > 0;
  return (
    <section class="dk-update-card" aria-labelledby="dk-update-card-h" data-testid="dk-update-card">
      <h2 id="dk-update-card-h" class="dk-h3">
        {t('dk.update.cash.title')}
      </h2>
      <p class="sub">{t('dk.update.cash.body', { version: update.version })}</p>
      {blocked ? <p class="cap">{wait}</p> : null}
      <button type="button" class="btn pri self-start" aria-disabled={blocked} onClick={() => { if (!blocked) update.onRestart(); }}>
        {t('dk.update.chip')}
      </button>
    </section>
  );
}
