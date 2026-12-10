import { StateBlock } from '../ui/states';
import { useI18n } from '../i18n';

/** Opening the data (the first start of the day checks the file). */
export function BootView() {
  const { t } = useI18n();
  return (
    <main class="dk-center-page">
      <section class="dk-card dk-state" aria-labelledby="dk-boot-title">
        <div class="dk-spinner" role="progressbar" aria-label={t('dk.loading.title')} />
        <h1 id="dk-boot-title" class="h2">
          {t('dk.loading.title')}
        </h1>
        <p class="sub">{t('dk.loading.body')}</p>
      </section>
    </main>
  );
}

/** Reading the data failed: try again. */
export function FailView({ onRetry }: { readonly onRetry: () => void }) {
  const { t } = useI18n();
  return (
    <main class="dk-center-page">
      <section class="dk-card">
        <StateBlock icon="alert" tone="err" title={t('dk.fail.title')}>
          <p class="sub">{t('dk.fail.body')}</p>
          <button type="button" class="btn pri" onClick={onRetry}>
            {t('dk.retry')}
          </button>
        </StateBlock>
      </section>
    </main>
  );
}

/** The daily check found a fault: restore the last good copy. */
export function RepairView({ hasCopies, busy, failed, onRepair }: { readonly hasCopies: boolean; readonly busy: boolean; readonly failed: boolean; readonly onRepair: () => void }) {
  const { t } = useI18n();
  return (
    <main class="dk-center-page">
      <section class="dk-card">
        <StateBlock icon="alert" tone="err" title={t('dk.repair.title')}>
          <p class="sub">{hasCopies ? t('dk.repair.body') : t('dk.repair.none')}</p>
          {failed ? (
            <p class="errt" role="alert">
              {t('dk.repair.failed')}
            </p>
          ) : null}
          {hasCopies ? (
            <button type="button" class="btn pri" disabled={busy} onClick={onRepair}>
              {t('dk.repair.action')}
            </button>
          ) : null}
        </StateBlock>
      </section>
    </main>
  );
}

/** This PC was locked from the dashboard: the data is still readable. */
export function RevokedView() {
  const { t } = useI18n();
  return (
    <StateBlock icon="lock" title={t('dk.revoked.title')}>
      <p class="sub">{t('dk.revoked.body')}</p>
      <span class="cap">{t('dk.revoked.hint')}</span>
    </StateBlock>
  );
}

/** Settings until its screen arrives. */
export function PlaceholderView() {
  const { t } = useI18n();
  return (
    <StateBlock icon="settings" title={t('dk.settings.title')}>
      <p class="sub">{t('dk.settings.body')}</p>
    </StateBlock>
  );
}

/** A page could not read its data: try again (inside the shell). */
export function PageError({ onRetry }: { readonly onRetry: () => void }) {
  const { t } = useI18n();
  return (
    <StateBlock icon="alert" tone="err" title={t('dk.page.err.title')}>
      <p class="sub">{t('dk.fail.body')}</p>
      <button type="button" class="btn pri" onClick={onRetry}>
        {t('dk.retry')}
      </button>
    </StateBlock>
  );
}

/** A page is loading (inside the shell). */
export function LoadingBlock() {
  const { t } = useI18n();
  return (
    <div class="dk-state-inline" aria-busy="true">
      <div class="dk-spinner" role="progressbar" aria-label={t('dk.loading.title')} />
      <p class="sub">{t('dk.loading.title')}</p>
    </div>
  );
}
