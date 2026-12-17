// The CSP of the Windows desk app (Tauri 2), written to src-tauri/desk.gen.conf.json
// at build time. Same rules as the web dashboard: only our own files, and only
// our Supabase project's Edge Functions and Storage objects over the network.
// ipc: and http://ipc.localhost are Tauri's own bridge to the Rust side
// (v2.tauri.app/security/csp/, read 2026-12-09).
// docs/security.md → "Azm Desk (Windows)".

import { SENTRY_DSN } from '../src/core/config';

const SUPABASE_URL = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/;

const IPC = 'ipc: http://ipc.localhost';

function policy(connect: string): string {
  return [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self'",
    "img-src 'self' data: blob:",
    "media-src 'self' blob:",
    "font-src 'self'",
    `connect-src ${connect}`,
    "object-src 'none'",
    "base-uri 'none'",
    "frame-src 'none'",
    "form-action 'none'",
  ].join('; ');
}

/** The base CSP (also in tauri.conf.json, used by `tauri dev`): no network. */
export const DESK_BASE_CSP = policy(IPC);

/** The Sentry envelope endpoint of a DSN: the only Sentry URL the desk may connect to. */
function sentryEnvelope(dsn: string): string {
  if (!SENTRY_DSN.test(dsn)) throw new Error('deskCsp: sentryDsn must be a Sentry DSN without a secret part');
  const url = new URL(dsn);
  return `https://${url.host}/api/${url.pathname.slice(1)}/envelope/`;
}

export function deskCsp(supabaseUrl: string, sentryDsn: string | null = null): string {
  if (!SUPABASE_URL.test(supabaseUrl)) {
    throw new Error('deskCsp: supabaseUrl must be https://<20-character project ref>.supabase.co');
  }
  const sentry = sentryDsn === null ? '' : ` ${sentryEnvelope(sentryDsn)}`;
  return policy(`${IPC} ${supabaseUrl}/functions/v1/ ${supabaseUrl}/storage/v1/object/${sentry}`);
}
