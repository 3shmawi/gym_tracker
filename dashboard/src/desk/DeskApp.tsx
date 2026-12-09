import { useI18n } from '../i18n';

/** Azm Desk, phase W0: the shell only. The front desk screens arrive in later phases. */
export function DeskApp() {
  const { t } = useI18n();
  return (
    <div class="app">
      <main class="standalone">
        <div class="card roomy desk-ready">
          <h1 class="h2">{t('desk.title')}</h1>
          <p class="sub">{t('desk.body')}</p>
        </div>
      </main>
    </div>
  );
}
