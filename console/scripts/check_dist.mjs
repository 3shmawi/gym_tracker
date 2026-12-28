// Checks the built console (dist/) before it can ship. Run after `npm run build`
// with the same VITE_SUPABASE_URL.
// - index.html: no inline script or style, no style attribute, no event handler;
// - _headers: exactly the console's CSP and the other security headers;
// - no secret-looking text, no publishable key, no source map, no address
//   other than the API and the console's own;
// - the console's marker is in the JS and the dashboard's markers are not.
// docs/security.md → "Owner console".
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = fileURLToPath(new URL('../dist/', import.meta.url));
const problems = [];
const fail = (message) => problems.push(message);

const url = process.env.VITE_SUPABASE_URL ?? '';
if (!/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(url)) fail('set VITE_SUPABASE_URL to the value the build used');
const api = `${url}/functions/v1/owner_api/`;

const walk = (dir) =>
  readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    return statSync(path).isDirectory() ? walk(path) : [path];
  });
const files = walk(dist);
const read = (path) => readFileSync(path, 'utf8');

const html = read(join(dist, 'index.html'));
for (const [, attrs, body] of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
  if (!/\bsrc=/.test(attrs) || body.trim() !== '') fail('index.html has an inline <script>');
}
if (/<style\b/i.test(html)) fail('index.html has an inline <style>');
if (/\sstyle=/i.test(html)) fail('index.html has a style= attribute');
if (/\son[a-z]+=/i.test(html)) fail('index.html has an inline event handler');
if (!/<html lang="ar" dir="rtl">/.test(html)) fail('index.html does not start in Arabic');
if (!/name="robots" content="noindex, nofollow"/.test(html)) fail('index.html is not noindex');
if (!/name="referrer" content="no-referrer"/.test(html)) fail('index.html has no no-referrer');
if (/rel=["']?manifest/i.test(html)) fail('index.html links a web app manifest');

const headers = read(join(dist, '_headers'));
const csp = [
  "default-src 'none'",
  "script-src 'self'",
  "style-src 'self'",
  "img-src 'self'",
  "font-src 'self'",
  `connect-src ${api}`,
  "object-src 'none'",
  "base-uri 'none'",
  "form-action 'none'",
  "frame-ancestors 'none'",
  "frame-src 'none'",
  "worker-src 'none'",
  "manifest-src 'none'",
  "require-trusted-types-for 'script'",
  "trusted-types 'none'",
  'upgrade-insecure-requests',
].join('; ');
if (!headers.includes(`Content-Security-Policy: ${csp}\n`)) fail('_headers CSP is not the console CSP');
if (headers.split('Content-Security-Policy:').length !== 2) fail('_headers has more than one CSP');
for (const header of [
  'Strict-Transport-Security: max-age=31536000; includeSubDomains',
  'X-Content-Type-Options: nosniff',
  'X-Frame-Options: DENY',
  'Referrer-Policy: no-referrer',
  'Cross-Origin-Opener-Policy: same-origin',
  'Cross-Origin-Resource-Policy: same-origin',
  'publickey-credentials-get=(self), publickey-credentials-create=(self)',
  'X-Robots-Tag: noindex, nofollow',
  '! Access-Control-Allow-Origin',
  '/index.html\n  Cache-Control: no-store',
  '/\n  Cache-Control: no-store',
  '/assets/*\n  Cache-Control: public, max-age=31536000, immutable',
]) {
  if (!headers.includes(header)) fail(`_headers is missing "${header}"`);
}
for (const line of headers.split('\n')) if (line.length > 2000) fail('_headers line over 2000 characters');

const secret = /sb_secret_|sb_publishable_|BEGIN [A-Z ]*PRIVATE KEY|SUPABASE_SECRET_KEY|eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}/;
// XML namespaces are names, not places.
// The library names its own documentation in error messages; nothing is fetched from it.
// The dashboard's address is text inside the invite message the owner copies.
const allowed = [url, 'https://simplewebauthn.dev/docs/', 'https://azm-owner.pages.dev', 'https://azmm-dash.pages.dev', 'http://www.w3.org/'];
for (const path of files) {
  const name = relative(dist, path);
  if (name.endsWith('.map')) fail(`source map in dist/${name}`);
  if (/(^|\/)(sw\.js|manifest\.webmanifest)$/.test(name)) fail(`dist/${name}: no service worker and no manifest`);
  if (!/\.(html|js|css|txt|json)$|_headers$/.test(name)) continue;
  const text = read(path);
  if (secret.test(text)) fail(`secret-looking text in dist/${name}`);
  if (text.includes('sourceMappingURL')) fail(`source map link in dist/${name}`);
  for (const [address] of text.matchAll(/(?:https?|wss?):\/\/[^\s"'`\\);]*/g)) {
    if (!allowed.some((ok) => address.startsWith(ok))) fail(`dist/${name} names another address: ${address}`);
  }
}

const bundle = files.filter((path) => path.endsWith('.js')).map(read).join('\n');
if (!bundle.includes('AZM_OWNER_CONSOLE')) fail('dist/ JS has no AZM_OWNER_CONSOLE marker');
for (const marker of ['AZM_WEB_MANAGE', 'AZM_DESK_BUILD']) if (bundle.includes(marker)) fail(`dist/ JS contains ${marker}`);

if (problems.length) {
  console.error(problems.map((p) => `✗ ${p}`).join('\n'));
  process.exit(1);
}
console.log('dist/ passes: CSP and security headers, no inline script or style, no secrets, one API.');
