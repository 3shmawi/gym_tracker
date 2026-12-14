import type { ComponentType } from 'preact';
import { useEffect, useState } from 'preact/hooks';
import { StateBlock } from '../ui/states';
import { useI18n } from '../i18n';
import type { PageEnv } from './pageEnv';
import { LoadingBlock } from './StateViews';

/**
 * Loads the import page (and with it the importer code) only when the owner
 * opens it: the rest of the desk never carries it.
 */
export function ImportLoader({ env }: { readonly env: PageEnv }) {
  const { t } = useI18n();
  const [Page, setPage] = useState<ComponentType<{ env: PageEnv }> | null>(null);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let live = true;
    import('./ImportPage').then(
      (module) => {
        if (live) setPage(() => module.ImportPage);
      },
      () => {
        if (live) setFailed(true);
      },
    );
    return () => {
      live = false;
    };
  }, [attempt]);

  if (failed) {
    return (
      <StateBlock icon="alert" tone="err" title={t('dk.fail.title')}>
        <p class="sub">{t('dk.fail.body')}</p>
        <button
          type="button"
          class="btn pri"
          onClick={() => {
            setFailed(false);
            setAttempt((n) => n + 1);
          }}
        >
          {t('dk.retry')}
        </button>
      </StateBlock>
    );
  }
  return Page === null ? <LoadingBlock /> : <Page env={env} />;
}
