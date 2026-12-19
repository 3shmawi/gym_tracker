import { describe, expect, it } from 'vitest';
import { contentSecurityPolicy, headersFile } from '../build/headers';

const supabaseUrl = 'https://abcdefghijklmnopqrst.supabase.co';

describe('security headers', () => {
  const csp = contentSecurityPolicy({ supabaseUrl });
  it('locks the CSP down', () => {
    expect(csp).toContain("default-src 'self'");
    expect(csp).toContain("frame-ancestors 'none'");
    expect(csp).toContain(supabaseUrl);
    expect(csp).toContain('wss://abcdefghijklmnopqrst.supabase.co');
    expect(csp).not.toContain('unsafe-inline');
    expect(csp).not.toContain('unsafe-eval');
    expect(csp.split(/[\s;]+/)).not.toContain('*');
  });
  it('lets only our own service worker and manifest load, and nothing else changes', () => {
    const directives: Record<string, string> = Object.fromEntries(csp.split('; ').map((d): [string, string] => [d.split(' ')[0] ?? '', d.split(' ').slice(1).join(' ')]));
    expect(directives['worker-src']).toBe("'self'");
    expect(directives['manifest-src']).toBe("'self'");
    expect(directives['connect-src']).toBe(`'self' ${supabaseUrl} wss://abcdefghijklmnopqrst.supabase.co`);
    expect(directives['script-src']).toBe("'self'");
    expect(directives['default-src']).toBe("'self'");
    expect(headersFile({ supabaseUrl })).toMatch(/\/sw\.js\n {2}Cache-Control: no-cache/);
  });
  it('writes a valid _headers file', () => {
    const file = headersFile({ supabaseUrl });
    expect(file).toContain('Strict-Transport-Security');
    for (const line of file.split('\n')) expect(line.length).toBeLessThanOrEqual(2000);
  });

  it('allows Turnstile only when enabled', () => {
    const on = contentSecurityPolicy({ supabaseUrl, turnstile: true });
    expect(on).toMatch(/script-src 'self' https:\/\/challenges\.cloudflare\.com/);
    expect(on).toContain('frame-src https://challenges.cloudflare.com');
    expect(on).not.toContain('unsafe-inline');
    const off = contentSecurityPolicy({ supabaseUrl, turnstile: false });
    expect(off).toContain("frame-src 'none'");
    expect(off).not.toContain('cloudflare');
  });

  it('allows body photos only from the signed-URL path of the private bucket', () => {
    const img = /img-src ([^;]+)/.exec(csp)?.[1] ?? '';
    expect(img).toBe(`'self' ${supabaseUrl}/storage/v1/object/sign/body-photos/`);
    expect(img.split(' ')).not.toContain(supabaseUrl);
    expect(/connect-src ([^;]+)/.exec(csp)?.[1]).not.toContain('body-photos');
  });

  it('allows pictures only from the library cloud path, when set', () => {
    const off = contentSecurityPolicy({ supabaseUrl });
    expect(off).toContain(`img-src 'self' ${supabaseUrl}/storage/v1/object/sign/body-photos/;`);
    expect(off).not.toContain('cloudinary');
    const on = contentSecurityPolicy({ supabaseUrl, cloudinaryCloudName: 'azm-media' });
    expect(on).toContain(`img-src 'self' ${supabaseUrl}/storage/v1/object/sign/body-photos/ https://res.cloudinary.com/azm-media/image/upload/;`);
    // Never the whole host, never in connect-src.
    expect(on).not.toMatch(/res\.cloudinary\.com[;\s]/);
    expect(/connect-src ([^;]+)/.exec(on)?.[1]).not.toContain('cloudinary');
  });
});
