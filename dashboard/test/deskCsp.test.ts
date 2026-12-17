import { describe, expect, it } from 'vitest';
import { DESK_BASE_CSP, deskCsp } from '../build/deskCsp';

const url = 'https://abcdefghijklmnopqrst.supabase.co';

describe('deskCsp', () => {
  it('has exactly the expected directives', () => {
    expect(deskCsp(url)).toBe(
      [
        "default-src 'self'",
        "script-src 'self'",
        "style-src 'self'",
        "img-src 'self' data: blob:",
        "media-src 'self' blob:",
        "font-src 'self'",
        `connect-src ipc: http://ipc.localhost ${url}/functions/v1/ ${url}/storage/v1/object/`,
        "object-src 'none'",
        "base-uri 'none'",
        "frame-src 'none'",
        "form-action 'none'",
      ].join('; '),
    );
  });
  it('adds exactly the Sentry envelope endpoint of the DSN', () => {
    const dsn = 'https://0123456789abcdef0123456789abcdef@o1.ingest.de.sentry.io/42';
    const csp = deskCsp(url, dsn);
    expect(csp).toContain(`connect-src ipc: http://ipc.localhost ${url}/functions/v1/ ${url}/storage/v1/object/ https://o1.ingest.de.sentry.io/api/42/envelope/;`);
    expect(csp).not.toContain('0123456789abcdef');
    expect(deskCsp(url, null)).toBe(deskCsp(url));
  });
  it('rejects a bad DSN', () => {
    for (const dsn of ['', 'https://example.com/1', 'https://0123456789abcdef0123456789abcdef:secret@o1.ingest.sentry.io/42', 'https://0123456789abcdef0123456789abcdef@evil.com/42']) {
      expect(() => deskCsp(url, dsn), dsn).toThrow();
    }
  });
  it('the base CSP only allows the Tauri bridge to connect', () => {
    expect(DESK_BASE_CSP).toContain('connect-src ipc: http://ipc.localhost;');
    expect(DESK_BASE_CSP).not.toContain('supabase');
  });
  it('never allows unsafe sources or wildcards', () => {
    for (const csp of [deskCsp(url), DESK_BASE_CSP]) {
      expect(csp).not.toContain('unsafe-');
      expect(csp.split(/[\s;]+/)).not.toContain('*');
      expect(csp).not.toContain('*');
    }
  });
  it('rejects anything but a plain https Supabase project url', () => {
    const bad = [
      'http://abcdefghijklmnopqrst.supabase.co',
      'https://example.com',
      'https://*.supabase.co',
      'https://abcdefghijklmnopqrst.supabase.co/',
      'https://abcdefghijklmnopqrst.supabase.co/functions/v1/',
      'https://abcdefghijklmnopqrst.supabase.co.evil.com',
      '',
    ];
    for (const value of bad) expect(() => deskCsp(value), value).toThrow();
  });
});
