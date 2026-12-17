import { describe, expect, it } from 'vitest';
import { ConfigError, parseConfig } from '../src/core/config';

const URL = 'https://abcdefghijklmnopqrst.supabase.co';
const KEY = 'sb_publishable_test_key_123';
// Hostile values are built by concatenation so no secret-looking literal sits in the repo.
const SECRET_KEY = 'sb_' + 'secret_' + 'x'.repeat(24);
const SERVICE_JWT = 'eyJhbGciOiJIUzI1NiJ9.' + btoa('{"role":"service' + '_role"}') + '.sig';

describe('parseConfig', () => {
  it('accepts a valid config and trims a trailing slash', () => {
    expect(parseConfig({ VITE_SUPABASE_URL: `${URL}/`, VITE_SUPABASE_PUBLISHABLE_KEY: KEY })).toEqual({ supabaseUrl: URL, supabaseKey: KEY, turnstileSiteKey: null, cloudinaryCloudName: null, vapidPublicKey: null, sentryDsn: null });
  });
  it('rejects a secret key without echoing it', () => {
    expect(() => parseConfig({ VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: SECRET_KEY })).toThrow(ConfigError);
    try {
      parseConfig({ VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: SECRET_KEY });
    } catch (e) {
      expect(String(e)).not.toContain('xxxx');
    }
  });
  it('rejects a service-role style JWT', () => {
    expect(() => parseConfig({ VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: SERVICE_JWT })).toThrow(ConfigError);
  });
  it('rejects http, other hosts and lookalike hosts', () => {
    const bad = ['http://abcdefghijklmnopqrst.supabase.co', 'https://example.com', 'https://abcdefghijklmnopqrst.supabase.co.evil.com', 'https://short.supabase.co'];
    for (const url of bad) {
      expect(() => parseConfig({ VITE_SUPABASE_URL: url, VITE_SUPABASE_PUBLISHABLE_KEY: KEY }), url).toThrow(ConfigError);
    }
  });
  it('rejects wrong types and missing values', () => {
    expect(() => parseConfig({ VITE_SUPABASE_URL: 5, VITE_SUPABASE_PUBLISHABLE_KEY: KEY })).toThrow(ConfigError);
    expect(() => parseConfig({ VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: {} })).toThrow(ConfigError);
    expect(() => parseConfig({})).toThrow(ConfigError);
  });

  describe('Turnstile site key', () => {
    const base = { VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: KEY };
    it('is null when empty or missing', () => {
      expect(parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: '' }).turnstileSiteKey).toBeNull();
      expect(parseConfig(base).turnstileSiteKey).toBeNull();
    });
    it('accepts the Cloudflare test key and a real-looking key', () => {
      expect(parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: '1x00000000000000000000AA' }).turnstileSiteKey).toBe('1x00000000000000000000AA');
      const real = '0x4AAAAAAA' + 'B'.repeat(20);
      expect(parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: real }).turnstileSiteKey).toBe(real);
    });
    it('rejects spaces and markup', () => {
      expect(() => parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: '0x4AAAA AAAAAAAAAAAAAAA' })).toThrow(ConfigError);
      expect(() => parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: '<script>alert(1)</script>' })).toThrow(ConfigError);
    });
  });

  describe('Cloudinary cloud name (D2 pictures)', () => {
    const base = { VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: KEY };
    it('is null when empty or missing', () => {
      expect(parseConfig(base).cloudinaryCloudName).toBeNull();
      expect(parseConfig({ ...base, VITE_CLOUDINARY_CLOUD_NAME: '  ' }).cloudinaryCloudName).toBeNull();
      expect(parseConfig({ ...base, VITE_CLOUDINARY_CLOUD_NAME: 5 }).cloudinaryCloudName).toBeNull();
    });
    it('accepts a cloud name', () => {
      expect(parseConfig({ ...base, VITE_CLOUDINARY_CLOUD_NAME: ' azm-media_1 ' }).cloudinaryCloudName).toBe('azm-media_1');
    });
    it('refuses anything that could change the picture URL', () => {
      for (const bad of ['Azm', 'azm/../x', 'azm.evil.example', 'https://res.cloudinary.com/azm', 'azm%2f', '-azm', 'a'.repeat(64), 'аzm']) {
        expect(() => parseConfig({ ...base, VITE_CLOUDINARY_CLOUD_NAME: bad }), bad).toThrow(ConfigError);
      }
    });
  });

  describe('desk shell', () => {
    const base = { VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: KEY };
    it('has no Turnstile and no Cloudinary', () => {
      expect(parseConfig({ ...base, VITE_CLOUDINARY_CLOUD_NAME: 'demo' }, 'desk')).toEqual({ supabaseUrl: URL, supabaseKey: KEY, turnstileSiteKey: null, cloudinaryCloudName: null, vapidPublicKey: null, sentryDsn: null });
    });
    const DSN = 'https://0123456789abcdef0123456789abcdef@o1.ingest.de.sentry.io/42';
    it('accepts a Sentry DSN (trimmed) and treats empty as none', () => {
      expect(parseConfig({ ...base, VITE_SENTRY_DSN: ` ${DSN} ` }, 'desk').sentryDsn).toBe(DSN);
      expect(parseConfig({ ...base, VITE_SENTRY_DSN: 'https://0123456789abcdef0123456789abcdef@o1.ingest.sentry.io/42' }, 'desk').sentryDsn).not.toBeNull();
      expect(parseConfig({ ...base, VITE_SENTRY_DSN: '  ' }, 'desk').sentryDsn).toBeNull();
      expect(parseConfig(base, 'desk').sentryDsn).toBeNull();
    });
    it.each([
      'http://0123456789abcdef0123456789abcdef@o1.ingest.sentry.io/42',
      'https://short@o1.ingest.sentry.io/42',
      'https://0123456789abcdef0123456789abcdef:abcdef@o1.ingest.sentry.io/42',
      'https://0123456789abcdef0123456789abcdef@evil.example.com/42',
      'https://0123456789abcdef0123456789abcdef@o1.ingest.sentry.io.evil.com/42',
      'nonsense',
    ])('refuses %s without echoing it', (value) => {
      expect(() => parseConfig({ ...base, VITE_SENTRY_DSN: value }, 'desk')).toThrow(ConfigError);
      try {
        parseConfig({ ...base, VITE_SENTRY_DSN: value }, 'desk');
      } catch (error) {
        expect((error as Error).message).not.toContain(value);
      }
    });
    it('is ignored by the web shell', () => {
      expect(parseConfig({ ...base, VITE_SENTRY_DSN: DSN }).sentryDsn).toBeNull();
      expect(parseConfig({ ...base, VITE_SENTRY_DSN: 'nonsense' }).sentryDsn).toBeNull();
    });
    it('refuses a Turnstile key', () => {
      expect(() => parseConfig({ ...base, VITE_TURNSTILE_SITE_KEY: '1x00000000000000000000AA' }, 'desk')).toThrow(ConfigError);
    });
    it('still validates the Supabase settings', () => {
      expect(() => parseConfig({}, 'desk')).toThrow(ConfigError);
    });
  });
});

describe('VAPID public key', () => {
  const base = { VITE_SUPABASE_URL: URL, VITE_SUPABASE_PUBLISHABLE_KEY: KEY };
  const PUBLIC = 'B' + 'A'.repeat(86);
  it('is null when empty or missing, and read when valid', () => {
    expect(parseConfig(base).vapidPublicKey).toBeNull();
    expect(parseConfig({ ...base, VITE_VAPID_PUBLIC_KEY: '  ' }).vapidPublicKey).toBeNull();
    expect(parseConfig({ ...base, VITE_VAPID_PUBLIC_KEY: ` ${PUBLIC} ` }).vapidPublicKey).toBe(PUBLIC);
  });
  it('rejects anything that is not a public key, without echoing it', () => {
    // A private scalar (43 characters) or a JWK must never be accepted here.
    for (const bad of ['A'.repeat(43), 'B' + 'A'.repeat(85), PUBLIC + 'A', '{"d":"x"}', 'B' + '+'.repeat(86), 'C' + 'A'.repeat(86)]) {
      expect(() => parseConfig({ ...base, VITE_VAPID_PUBLIC_KEY: bad }), bad).toThrow(ConfigError);
    }
    try {
      parseConfig({ ...base, VITE_VAPID_PUBLIC_KEY: 'A'.repeat(43) });
    } catch (e) {
      expect(String(e)).not.toContain('AAAA');
    }
  });
  it('is ignored by the desk build', () => {
    expect(parseConfig({ ...base, VITE_VAPID_PUBLIC_KEY: PUBLIC }, 'desk').vapidPublicKey).toBeNull();
  });
});
