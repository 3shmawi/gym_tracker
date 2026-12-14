// The per-build Tauri config of the desk app, written to
// src-tauri/desk.gen.conf.json (git-ignored) and merged over tauri.conf.json by
// `tauri build --config`. It carries the CSP and, for a release build, the
// version: the release workflow sets AZM_DESK_VERSION (docs/release.md →
// "Desk releases"); PR builds keep the version in tauri.conf.json.
import { deskCsp } from './deskCsp';

const VERSION = /^\d+\.\d+\.\d+$/;

/** The generated config. A set but malformed version fails the build. */
export function deskGenConfig(supabaseUrl: string, version: string | undefined): { version?: string; app: { security: { csp: string } } } {
  const app = { security: { csp: deskCsp(supabaseUrl) } };
  if (version === undefined || version === '') return { app };
  if (!VERSION.test(version)) {
    // Never echo the value: it comes from the environment.
    throw new Error('AZM_DESK_VERSION must be X.Y.Z (digits only)');
  }
  return { version, app };
}
