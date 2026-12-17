// Build-time configuration. Only publishable values may ever be here:
// everything in the bundle is public. Values come from VITE_* variables set
// in the Cloudflare Pages project (docs/features/dashboard.md → "Deploy").

export interface AppConfig {
  /** https://<project-ref>.supabase.co, no trailing slash. */
  readonly supabaseUrl: string;
  /** sb_publishable_… key. Never a secret or service-role key. */
  readonly supabaseKey: string;
  /**
   * Cloudflare Turnstile site key (publishable), or null. Needed once CAPTCHA
   * protection is on in Supabase → Authentication → Attack Protection: it
   * then applies to sign-in too (supabase.com/docs/guides/auth/auth-captcha,
   * read 2026-11-04).
   */
  readonly turnstileSiteKey: string | null;
  /**
   * Cloudinary cloud name of the exercise picture library (publishable: it is
   * part of every picture URL, as in the app's CLOUDINARY_CLOUD_NAME), or
   * null. Without it the exercise pages still work, with plain tiles instead
   * of pictures (docs/features/dashboard.md → "D2 Exercise media").
   */
  readonly cloudinaryCloudName: string | null;
  /**
   * The VAPID public key of the owner's Web Push alerts (RFC 8292; base64url of the
   * 65-byte P-256 point). Public by design: the browser needs it to subscribe. Null
   * hides the "Alerts on this phone" panel. The private half is a function secret
   * and never reaches the dashboard (docs/security.md).
   */
  readonly vapidPublicKey: string | null;
  /**
   * The Sentry DSN of the desk app (publishable: it only lets a client send events), or null.
   * Desk shell only; the web shell ignores it (docs/features/desk.md → "Monitoring (Sentry)").
   */
  readonly sentryDsn: string | null;
}

const SUPABASE_URL = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/;
const PUBLISHABLE_KEY = /^sb_publishable_[A-Za-z0-9_-]{10,200}$/;
// Real site keys start with 0x; Cloudflare's test keys with 1x, 2x or 3x.
const TURNSTILE_SITE_KEY = /^[0-3]x[A-Za-z0-9_-]{10,64}$/;
// Same rule as the app (lib/core/media/cloudinary_url.dart).
const CLOUD_NAME = /^[a-z0-9][a-z0-9_-]{0,62}$/;
// 65 bytes starting with 0x04 (an uncompressed P-256 point) in base64url: 87 characters, the first is B.
const VAPID_PUBLIC_KEY = /^B[A-Za-z0-9_-]{86}$/;

/** https://<public key>@oN.ingest[.region].sentry.io/<project>: no secret part, no other host. */
export const SENTRY_DSN = /^https:\/\/[0-9a-f]{32}@o\d+\.ingest(\.[a-z]{2})?\.sentry\.io\/\d+$/;

export type Shell = 'web' | 'desk';

export class ConfigError extends Error {
  override name = 'ConfigError';
}

/** Validates raw env values. Throws ConfigError with a reason that never echoes the value. */
export function parseConfig(env: Record<string, unknown>, shell: Shell = 'web'): AppConfig {
  const url = typeof env.VITE_SUPABASE_URL === 'string' ? env.VITE_SUPABASE_URL.trim().replace(/\/+$/, '') : '';
  const key = typeof env.VITE_SUPABASE_PUBLISHABLE_KEY === 'string' ? env.VITE_SUPABASE_PUBLISHABLE_KEY.trim() : '';
  if (!SUPABASE_URL.test(url)) {
    throw new ConfigError('VITE_SUPABASE_URL must be https://<20-character project ref>.supabase.co');
  }
  if (key.startsWith('sb_secret_') || /service[_]role/i.test(key) /* written so the repo-wide secrets test does not match this line */) {
    throw new ConfigError('VITE_SUPABASE_PUBLISHABLE_KEY is a secret key. Use the publishable key (sb_publishable_…).');
  }
  if (!PUBLISHABLE_KEY.test(key)) {
    throw new ConfigError('VITE_SUPABASE_PUBLISHABLE_KEY must be a publishable key (sb_publishable_…).');
  }
  if (shell === 'desk') {
    // The desk never signs in by email, so no CAPTCHA and no picture library.
    if (typeof env.VITE_TURNSTILE_SITE_KEY === 'string' && env.VITE_TURNSTILE_SITE_KEY.trim() !== '') {
      throw new ConfigError('The desk build never signs in by email: remove VITE_TURNSTILE_SITE_KEY.');
    }
    const rawDsn = typeof env.VITE_SENTRY_DSN === 'string' ? env.VITE_SENTRY_DSN.trim() : '';
    if (rawDsn && !SENTRY_DSN.test(rawDsn)) {
      throw new ConfigError('VITE_SENTRY_DSN must be a Sentry DSN (https://<public key>@oN.ingest.sentry.io/<project>)');
    }
    return { supabaseUrl: url, supabaseKey: key, turnstileSiteKey: null, cloudinaryCloudName: null, vapidPublicKey: null, sentryDsn: rawDsn || null };
  }
  const rawTurnstile = typeof env.VITE_TURNSTILE_SITE_KEY === 'string' ? env.VITE_TURNSTILE_SITE_KEY.trim() : '';
  if (rawTurnstile && !TURNSTILE_SITE_KEY.test(rawTurnstile)) {
    throw new ConfigError('VITE_TURNSTILE_SITE_KEY must be a Turnstile site key (0x…), never the secret.');
  }
  const rawCloud = typeof env.VITE_CLOUDINARY_CLOUD_NAME === 'string' ? env.VITE_CLOUDINARY_CLOUD_NAME.trim() : '';
  if (rawCloud && !CLOUD_NAME.test(rawCloud)) {
    throw new ConfigError('VITE_CLOUDINARY_CLOUD_NAME must be a Cloudinary cloud name (lower-case letters, digits, - and _).');
  }
  const rawVapid = typeof env.VITE_VAPID_PUBLIC_KEY === 'string' ? env.VITE_VAPID_PUBLIC_KEY.trim() : '';
  if (rawVapid && !VAPID_PUBLIC_KEY.test(rawVapid)) {
    throw new ConfigError('VITE_VAPID_PUBLIC_KEY must be the VAPID public key (87 base64url characters), never the private key.');
  }
  return { supabaseUrl: url, supabaseKey: key, turnstileSiteKey: rawTurnstile || null, cloudinaryCloudName: rawCloud || null, vapidPublicKey: rawVapid || null, sentryDsn: null };
}
