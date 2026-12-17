import { describe, expect, it } from 'vitest';
import { deskCsp } from '../build/deskCsp';
import { deskGenConfig } from '../build/deskConfig';

const url = 'https://abcdefghijklmnopqrst.supabase.co';
const plugins = { updater: { endpoints: [`${url}/functions/v1/desk_api/update`] } };

describe('deskGenConfig', () => {
  it('has the CSP and the feed (no version) when no version is injected (PR builds)', () => {
    expect(deskGenConfig(url, undefined)).toEqual({ app: { security: { csp: deskCsp(url) } }, plugins });
    expect(deskGenConfig(url, '')).toEqual({ app: { security: { csp: deskCsp(url) } }, plugins });
  });

  it('puts the Sentry envelope into the CSP when a DSN is given, and refuses a bad one', () => {
    const dsn = 'https://0123456789abcdef0123456789abcdef@o1.ingest.sentry.io/42';
    expect(deskGenConfig(url, undefined, dsn).app.security.csp).toBe(deskCsp(url, dsn));
    expect(deskGenConfig(url, '1.2.3', null).app.security.csp).toBe(deskCsp(url));
    expect(() => deskGenConfig(url, undefined, 'https://evil.com/1')).toThrow();
  });

  it('injects a plain X.Y.Z version', () => {
    expect(deskGenConfig(url, '1.20.3')).toEqual({ version: '1.20.3', app: { security: { csp: deskCsp(url) } }, plugins });
  });

  it.each(['1.2', '1.2.3.4', 'v1.2.3', '1.2.3-selftest.1', '1.2.3\n', ' 1.2.3', '01.2.x', '1.2.3; rm -rf /', '../1.2.3'])('refuses %j without echoing it', (version) => {
    expect(() => deskGenConfig(url, version)).toThrow(/X\.Y\.Z/);
    try {
      deskGenConfig(url, version);
    } catch (error) {
      expect((error as Error).message).not.toContain(version.trim() || '\u0000');
    }
  });
});
