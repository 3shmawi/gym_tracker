import { expect, it } from 'vitest';
import { contentSecurityPolicy, headersFile } from '../build/headers';

const URL = 'https://abcdefghijklmnopqrst.supabase.co';

it('the CSP reaches the one function and nothing else', () => {
  const csp = contentSecurityPolicy(URL);
  expect(csp).toContain("default-src 'none'");
  expect(csp).toContain(`connect-src ${URL}/functions/v1/owner_api/;`);
  expect(csp).toContain("require-trusted-types-for 'script'; trusted-types 'none'");
  expect(csp).not.toMatch(/unsafe|\*|data:|blob:|http:/);
});

it('writes the headers file', () => {
  const file = headersFile(URL);
  expect(file).toContain('publickey-credentials-get=(self), publickey-credentials-create=(self)');
  expect(file).toContain('  ! Access-Control-Allow-Origin');
  expect(file).toContain('/\n  Cache-Control: no-store');
  expect(file).toContain('/assets/*\n  Cache-Control: public, max-age=31536000, immutable');
});
