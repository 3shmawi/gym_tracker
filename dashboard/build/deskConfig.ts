// The per-build Tauri config of the desk app, written to
// src-tauri/desk.gen.conf.json (git-ignored) and merged over tauri.conf.json by
// `tauri build --config`. It carries the CSP and, for a release build, the
// version: the release workflow sets AZM_DESK_VERSION (docs/release.md →
// "Desk releases"); PR builds keep the version in tauri.conf.json.
import { deskCsp } from './deskCsp';

const VERSION = /^\d+\.\d+\.\d+$/;

/** The generated config. A set but malformed version fails the build. */
export type DeskGenConfig = {
  version?: string;
  app: { security: { csp: string } };
  plugins: { updater: { endpoints: string[] } };
};

/** The update feed: the `update` route of the desk_api function (docs/designs/desk_releases.md 6.6). */
export function deskFeedUrl(supabaseUrl: string): string {
  return `${supabaseUrl.replace(/\/+$/, '')}/functions/v1/desk_api/update`;
}

export function deskGenConfig(supabaseUrl: string, version: string | undefined, sentryDsn: string | null = null): DeskGenConfig {
  const app = { security: { csp: deskCsp(supabaseUrl, sentryDsn) } };
  // The feed address is per build (the real Supabase project), merged over the
  // committed public key and flags in tauri.conf.json.
  const plugins = { updater: { endpoints: [deskFeedUrl(supabaseUrl)] } };
  if (version === undefined || version === '') return { app, plugins };
  if (!VERSION.test(version)) {
    // Never echo the value: it comes from the environment.
    throw new Error('AZM_DESK_VERSION must be X.Y.Z (digits only)');
  }
  return { version, app, plugins };
}
