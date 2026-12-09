import { render } from 'preact';
import { ConfigError, parseConfig } from '../core/config';
import { I18nContext, makeI18n } from '../i18n';
import { ConfigErrorPage } from '../ui/states';
import { DeskApp } from './DeskApp';

/** Starts Azm Desk (the Tauri window). Arabic, right-to-left. */
export function start(): void {
  const root = document.getElementById('app');
  if (!root) return;
  const html = document.documentElement;
  html.dataset.build = 'AZM_DESK_BUILD';
  try {
    parseConfig(import.meta.env, 'desk');
  } catch (error: unknown) {
    if (!(error instanceof ConfigError)) throw error;
    render(<ConfigErrorPage />, root);
    return;
  }
  const i18n = makeI18n('ar');
  html.lang = i18n.lang;
  html.dir = i18n.dir;
  document.title = i18n.t('desk.title');
  render(
    <I18nContext.Provider value={i18n}>
      <DeskApp />
    </I18nContext.Provider>,
    root,
  );
}
