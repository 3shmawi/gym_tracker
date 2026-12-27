// Checks the built dashboard (dist/) before it can ship. Run after `npm run build`.
// `--desk` checks the Windows app's front end (dist-desk/, after `npm run build:desk`)
// and its generated CSP (src-tauri/desk.gen.conf.json) instead.
// - index.html: no inline script, no inline style, no style attributes;
// - _headers: the CSP and the other security headers are there, and
//   connect-src names only 'self' and our Supabase project; img-src only
//   'self', the body-photos signed-URL path and the picture library's Cloudinary path;
// - the web build has the manifest and sw.js (no fetch handler, no import, no
//   remote URL), the desk build has neither;
// - no secret-looking strings anywhere in dist/.
// docs/security.md → "Captain dashboard".
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const desk = process.argv.includes('--desk');
const dist = fileURLToPath(new URL(desk ? '../dist-desk/' : '../dist/', import.meta.url));
const problems = [];
const fail = (message) => problems.push(message);

const html = readFileSync(join(dist, 'index.html'), 'utf8');
for (const match of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
  const [, attrs, body] = match;
  if (!/\bsrc=/.test(attrs) || body.trim() !== '') fail('index.html has an inline <script>');
}
if (/<style\b/i.test(html)) fail('index.html has an inline <style>');
if (/\sstyle=/i.test(html)) fail('index.html has a style= attribute');
if (/\son[a-z]+=/i.test(html)) fail('index.html has an inline event handler');

// The web app manifest and the Web Push service worker belong to the web build only.
const pwaFiles = ['sw.js', 'manifest.webmanifest'];
if (desk) {
  for (const name of [...pwaFiles, 'icon-512.png']) if (existsSync(join(dist, name))) fail(`dist-desk/ has ${name} (web build only)`);
  if (/rel=["']?manifest/i.test(html)) fail('dist-desk/index.html links a web app manifest');
} else {
  for (const name of pwaFiles) if (!existsSync(join(dist, name))) fail(`dist/ has no ${name}`);
  if (!/<link[^>]+rel="manifest"[^>]+href="\/manifest\.webmanifest"/i.test(html)) fail('dist/index.html does not link /manifest.webmanifest');
  const sw = existsSync(join(dist, 'sw.js')) ? readFileSync(join(dist, 'sw.js'), 'utf8') : '';
  if (/importScripts|addEventListener\(\s*['"]fetch|onfetch|eval\(|https?:\/\//.test(sw)) fail('sw.js uses importScripts, fetch, eval or a remote URL');
}

if (desk) {
  if (existsSync(join(dist, '_headers'))) fail('dist-desk/ has a _headers file (the desk app gets its CSP from Tauri)');
  const confPath = fileURLToPath(new URL('../src-tauri/desk.gen.conf.json', import.meta.url));
  if (!existsSync(confPath)) {
    fail('src-tauri/desk.gen.conf.json is missing');
  } else {
    const deskCsp = JSON.parse(readFileSync(confPath, 'utf8'))?.app?.security?.csp ?? '';
    const base = (process.env.VITE_SUPABASE_URL ?? '').replace(/\/+$/, '');
    // With a Sentry DSN the desk may also reach that project's envelope endpoint, and nothing else of Sentry.
    const dsn = (process.env.VITE_SENTRY_DSN ?? '').trim();
    const dsnMatch = /^https:\/\/[0-9a-f]{32}@(o\d+\.ingest(?:\.[a-z]{2})?\.sentry\.io)\/(\d+)$/.exec(dsn);
    if (dsn && !dsnMatch) fail('VITE_SENTRY_DSN is not a Sentry DSN');
    const sentry = dsnMatch ? ` https://${dsnMatch[1]}/api/${dsnMatch[2]}/envelope/` : '';
    const expected = [
      "default-src 'self'",
      "script-src 'self'",
      "style-src 'self'",
      "img-src 'self' data: blob:",
      "media-src 'self' blob:",
      "font-src 'self'",
      `connect-src ipc: http://ipc.localhost ${base}/functions/v1/ ${base}/storage/v1/object/${sentry}`,
      "object-src 'none'",
      "base-uri 'none'",
      "frame-src 'none'",
      "form-action 'none'",
    ].join('; ');
    if (deskCsp !== expected) fail('desk.gen.conf.json CSP is not the expected desk CSP');
    if (/unsafe-|\*/.test(deskCsp)) fail('desk CSP has unsafe-* or a wildcard');
    if (/http:(?!\/\/ipc\.localhost)/.test(deskCsp)) fail('desk CSP allows http: other than http://ipc.localhost');
  }
} else {
  const headers = readFileSync(join(dist, '_headers'), 'utf8');
  const csp = /Content-Security-Policy: (.+)/.exec(headers)?.[1] ?? '';
  if (!csp) fail('_headers has no Content-Security-Policy');
  const directives = Object.fromEntries(
    csp.split(';').map((d) => d.trim().split(/\s+/)).filter((d) => d[0]).map(([name, ...values]) => [name, values]),
  );
  const expect = (name, values) => {
    const got = (directives[name] ?? []).join(' ');
    if (got !== values.join(' ')) fail(`CSP ${name} is "${got}", expected "${values.join(' ')}"`);
  };
  expect('default-src', ["'self'"]);
  const turnstile = Boolean(process.env.VITE_TURNSTILE_SITE_KEY);
  const cf = 'https://challenges.cloudflare.com';
  expect('script-src', turnstile ? ["'self'", cf] : ["'self'"]);
  expect('frame-src', turnstile ? [cf] : ["'none'"]);
  expect('style-src', ["'self'"]);
  expect('object-src', ["'none'"]);
  expect('base-uri', ["'none'"]);
  expect('frame-ancestors', ["'none'"]);
  // The one service worker and the manifest are ours; nothing else may run as a worker.
  expect('worker-src', ["'self'"]);
  expect('manifest-src', ["'self'"]);
  const url = (process.env.VITE_SUPABASE_URL ?? '').replace(/\/+$/, '');
  expect('connect-src', ["'self'", url, url.replace(/^https:/, 'wss:')]);
  // Exercise pictures (D2): only this cloud's upload path, never the whole host.
  const cloud = (process.env.VITE_CLOUDINARY_CLOUD_NAME ?? '').trim();
  // Body photos (body progress): only the signed-URL path of the private body-photos bucket.
  const bodyPhotos = `${url}/storage/v1/object/sign/body-photos/`;
  expect('img-src', cloud ? ["'self'", bodyPhotos, `https://res.cloudinary.com/${cloud}/image/upload/`] : ["'self'", bodyPhotos]);
  if (/unsafe-|\*|data:|blob:|http:/.test(csp)) fail('CSP allows unsafe-*, a wildcard, data:, blob: or http:');
  for (const header of [
    'Strict-Transport-Security: max-age=31536000',
    'X-Content-Type-Options: nosniff',
    'X-Frame-Options: DENY',
    'Referrer-Policy: no-referrer',
    '! Access-Control-Allow-Origin',
  ]) {
    if (!headers.includes(header)) fail(`_headers is missing "${header}"`);
  }
  for (const line of headers.split('\n')) if (line.length > 2000) fail('_headers line over 2000 characters');
}

// Real key shapes, not the bare prefix (supabase-js and our own check name it).
const secret = /sb_secret_[A-Za-z0-9_-]{10,}|BEGIN [A-Z ]*PRIVATE KEY|SUPABASE_SECRET_KEY=/;
const walk = (dir) => {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) walk(path);
    else if (/\.(html|js|css|map|txt|json)$|_headers$/.test(name) && secret.test(readFileSync(path, 'utf8'))) {
      fail(`secret-looking text in ${desk ? 'dist-desk' : 'dist'}/${path.slice(dist.length)}`);
    }
  }
};
walk(dist);

// The two shells must never share code: each bundle carries its own marker only.
const jsText = [];
const collect = (dir) => {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) collect(path);
    else if (name.endsWith('.js')) jsText.push(readFileSync(path, 'utf8'));
  }
};
collect(dist);
const bundle = jsText.join('\n');
const [mine, theirs] = desk ? ['AZM_DESK_BUILD', 'AZM_WEB_MANAGE'] : ['AZM_WEB_MANAGE', 'AZM_DESK_BUILD'];
if (!bundle.includes(mine)) fail(`${desk ? 'dist-desk' : 'dist'}/ JS has no ${mine} marker`);
if (bundle.includes(theirs)) fail(`${desk ? 'dist-desk' : 'dist'}/ JS contains ${theirs} (the other shell)`);

// The owner console is a separate site (console/): neither build names it.
const nameTheConsole = (dir) => {
  for (const name of readdirSync(dir)) {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) nameTheConsole(path);
    else if (/AZM_OWNER_CONSOLE|azm-owner/.test(readFileSync(path, 'utf8'))) {
      fail(`${desk ? 'dist-desk' : 'dist'}/${path.slice(dist.length)} names the owner console`);
    }
  }
};
nameTheConsole(dist);

if (problems.length) {
  console.error(problems.map((p) => `✗ ${p}`).join('\n'));
  process.exit(1);
}
console.log(`${desk ? 'dist-desk' : 'dist'}/ passes: no inline script or style, CSP and security headers present, no secrets.`);
