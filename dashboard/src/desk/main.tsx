import { render } from 'preact';
import { ConfigError, parseConfig } from '../core/config';
import { DeskApi } from '../desksync/api';
import { restoreFromCloud, syncKeys, tauriBackup } from '../desksync/backup';
import { tauriDb } from '../desksync/db';
import { pair } from '../desksync/pairing';
import { tauriSecrets } from '../desksync/secrets';
import { DeskStore } from '../desksync/store';
import { Syncer } from '../desksync/sync';
import { I18nContext, makeI18n } from '../i18n';
import { ConfigErrorPage } from '../ui/states';
import { DeskApp, type DeskDeps } from './DeskApp';

/** Starts Azm Desk (the Tauri window). Arabic, right-to-left. */
export function start(): void {
  const root = document.getElementById('app');
  if (!root) return;
  const html = document.documentElement;
  html.dataset.build = 'AZM_DESK_BUILD';
  let supabaseUrl: string;
  try {
    supabaseUrl = parseConfig(import.meta.env, 'desk').supabaseUrl;
  } catch (error: unknown) {
    if (!(error instanceof ConfigError)) throw error;
    render(<ConfigErrorPage />, root);
    return;
  }
  const i18n = makeI18n('ar');
  html.lang = i18n.lang;
  html.dir = i18n.dir;
  document.title = i18n.t('desk.title');

  const secrets = tauriSecrets();
  const store = new DeskStore(tauriDb());
  const api = new DeskApi({ supabaseUrl, getKey: () => secrets.get('desk_key') });
  const backup = tauriBackup();
  const syncer = new Syncer({ store, api, backup, secrets });
  syncer.start();
  const restoreCloud: DeskDeps['restoreCloud'] = (onProgress) =>
    restoreFromCloud(
      {
        store,
        backup,
        api,
        pull: () => syncer.pullForRestore(),
        refreshKeys: async () => {
          const deskId = await store.getMeta('desk_id');
          if (deskId !== null) await syncKeys(api, secrets, deskId);
        },
      },
      onProgress,
    );
  render(
    <I18nContext.Provider value={i18n}>
      <DeskApp deps={{ store, syncer, backup, restoreCloud, pair: (code, deviceName) => pair({ api, secrets, store }, code, deviceName) }} />
    </I18nContext.Provider>,
    root,
  );
}
