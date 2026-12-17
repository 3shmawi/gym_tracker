import { getVersion } from '@tauri-apps/api/app';
import { render } from 'preact';
import { ConfigError, parseConfig } from '../core/config';
import { loadPrefs } from '../core/prefs';
import { DeskApi } from '../desksync/api';
import { recordPendingRequests } from '../desksync/appCheckin';
import { recordAcceptedRequests } from '../desksync/requests';
import { ctxOf } from './pageEnv';
import { restoreFromCloud, syncKeys, tauriBackup } from '../desksync/backup';
import { tauriDb } from '../desksync/db';
import { tauriOpenWhatsapp } from '../desksync/openWhatsapp';
import { tauriSaveCardImage } from '../desksync/saveCardImage';
import { completePairing, pair } from '../desksync/pairing';
import { tauriPhotos } from '../desksync/photos';
import { tauriPin } from '../desksync/pin';
import { tauriSecrets } from '../desksync/secrets';
import { StaffSession } from '../desksync/staff';
import { DeskStore } from '../desksync/store';
import { Syncer } from '../desksync/sync';
import { tauriUpdates, Updater } from '../desksync/updates';
import { I18nContext, makeI18n } from '../i18n';
import { ConfigErrorPage } from '../ui/states';
import '../styles/desk.css';
import { DeskApp } from './DeskApp';
import type { DeskDeps } from './deps';
import { browserCamera } from './photoCapture';
import { captureException, initMonitoring } from './monitoring';

/** Starts Azm Desk (the Tauri window). Arabic, right-to-left. */
export function start(): void {
  const root = document.getElementById('app');
  if (!root) return;
  const html = document.documentElement;
  html.dataset.build = 'AZM_DESK_BUILD';
  let supabaseUrl: string;
  try {
    const config = parseConfig(import.meta.env, 'desk');
    supabaseUrl = config.supabaseUrl;
    // The release is the app version, read from Tauri; errors before it answers are reported as "unknown".
    void getVersion()
      .then((version) => {
        initMonitoring({ dsn: config.sentryDsn, release: `azm-desk@${version}` });
      })
      .catch(() => {
        initMonitoring({ dsn: config.sentryDsn, release: 'azm-desk@unknown' });
      });
  } catch (error: unknown) {
    if (!(error instanceof ConfigError)) throw error;
    render(<ConfigErrorPage />, root);
    return;
  }
  // Arabic, right to left, unless the owner chose otherwise (Settings, W2).
  const prefs = loadPrefs('ar');
  const i18n = makeI18n(prefs.lang);
  html.lang = i18n.lang;
  html.dir = i18n.dir;
  html.dataset.theme = prefs.theme;
  document.title = i18n.t('dk.title');

  const secrets = tauriSecrets();
  const store = new DeskStore(tauriDb());
  const api = new DeskApi({ supabaseUrl, getKey: () => secrets.get('desk_key') });
  const backup = tauriBackup();
  const pin = tauriPin();
  const staff = new StaffSession({ store, pin });
  const appVersion = () => getVersion().catch(() => 'unknown');
  const photos = tauriPhotos();
  const ctx = ctxOf({ store });
  const syncer = new Syncer({ store, api, onUnexpected: captureException, backup, secrets, photos, afterPull: async () => (await recordPendingRequests(ctx)) + (await recordAcceptedRequests(ctx, { api })) });
  syncer.start();
  const refreshKeys = async (): Promise<void> => {
    const deskId = await store.getMeta('desk_id');
    if (deskId !== null) await syncKeys(api, secrets, deskId);
  };
  // Checks 2 minutes after the start, then hourly; Rust does the work (docs/features/desk.md, Updates).
  const updates = new Updater({ commands: tauriUpdates() });
  updates.start();
  const restoreDeps = { store, backup, api, pull: () => syncer.pullForRestore(), refreshKeys };
  const deps: DeskDeps = {
    store,
    syncer,
    backup,
    updates,
    photos,
    camera: browserCamera(),
    linkCode: (customerId) => api.linkCode(customerId),
    doorCodeCheck: (code) => api.doorCodeCheck(code),
    doorCodeRotate: () => api.doorCodeRotate(),
    requestDecide: (input) => api.requestDecide(input),
    openWhatsapp: tauriOpenWhatsapp(),
    saveCardImage: tauriSaveCardImage(),
    pin,
    staff,
    appVersion,
    copyText: (text) => navigator.clipboard.writeText(text),
    print: () => {
      window.print();
    },
    pair: (code, deviceName) => pair({ api, secrets, store }, code, deviceName),
    restoreCloud: (onProgress) => restoreFromCloud(restoreDeps, onProgress),
    completePairing: async (input) => {
      await completePairing({ ...restoreDeps, secrets, pin }, input);
      void syncer.refresh().then(() => syncer.syncNow());
    },
  };
  render(
    <I18nContext.Provider value={i18n}>
      <DeskApp deps={deps} />
    </I18nContext.Provider>,
    root,
  );
}
