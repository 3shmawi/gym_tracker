// scripts/next_desk_version.sh: Conventional Commits -> next Azm Desk version
// (docs/designs/desk_releases.md 6.1). Only desk paths count, only desk-v*
// tags count, chore(deps) is a patch, a hand-set higher version wins.
// Run: node --test test/scripts/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const script = join(dirname(fileURLToPath(import.meta.url)), '..', '..', 'scripts', 'next_desk_version.sh');

/** A throw-away repo. `tag` is the desk tag to start from (or null for none). */
function repo({ tag = 'desk-v0.3.1', confVersion = '0.1.0' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'next-desk-version-'));
  const git = (...args) =>
    execFileSync('git', args, {
      cwd: dir,
      env: { ...process.env, GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.com', GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.com' },
      encoding: 'utf8',
    });
  git('init', '-q', '-b', 'main');
  mkdirSync(join(dir, 'scripts'));
  copyFileSync(script, join(dir, 'scripts', 'next_desk_version.sh'));
  mkdirSync(join(dir, 'dashboard', 'src-tauri'), { recursive: true });
  const setConf = (version) =>
    writeFileSync(join(dir, 'dashboard', 'src-tauri', 'tauri.conf.json'), `{\n  "productName": "Azm Desk",\n  "version": "${version}",\n  "app": { "version": "9.9.9" }\n}\n`);
  setConf(confVersion);
  git('add', '.');
  git('commit', '-q', '-m', 'chore: start');
  if (tag) git('tag', tag);
  const commit = (paths, message) => {
    for (const path of [paths].flat()) {
      mkdirSync(join(dir, dirname(path)), { recursive: true });
      writeFileSync(join(dir, path), `${message}\n${Math.random()}\n`);
    }
    git('add', '.');
    git('commit', '-q', '-m', message);
  };
  const next = (mode) =>
    execFileSync('bash', ['scripts/next_desk_version.sh', ...(mode ? [mode] : [])], { cwd: dir, encoding: 'utf8' }).trim();
  return { dir, git, commit, next, setConf, done: () => rmSync(dir, { recursive: true, force: true }) };
}

function withRepo(options, body) {
  const r = repo(options);
  try { body(r); } finally { r.done(); }
}

test('no desk commit since the tag is a skip', () => withRepo({}, (r) => {
  assert.equal(r.next(), 'skip');
  r.commit('lib/main.dart', 'feat: app feature');
  r.commit('docs/release.md', 'fix: docs only');
  assert.equal(r.next(), 'skip');
}));

test('commits that touch only excluded desk paths are ignored', () => withRepo({}, (r) => {
  r.commit('dashboard/e2e/desk.spec.ts', 'feat: new e2e');
  r.commit('dashboard/test/a.test.ts', 'fix: unit test');
  r.commit('dashboard/README.md', 'feat: readme');
  r.commit('supabase/functions/_shared/desk/rules.test.ts', 'fix: rules test');
  r.commit('supabase/functions/desk_api/handler.ts', 'feat: server only');
  assert.equal(r.next(), 'skip');
}));

test('fix in dashboard/ is a patch, feat a minor, feat! a major', () => withRepo({}, (r) => {
  r.commit('dashboard/src/a.ts', 'fix: desk bug');
  assert.equal(r.next(), '0.3.2');
  r.commit('supabase/functions/_shared/desk/rules.ts', 'feat: new rule');
  assert.equal(r.next(), '0.4.0');
  r.commit('dashboard/src/b.ts', 'feat(desk)!: breaking');
  assert.equal(r.next(), '1.0.0');
}));

test('BREAKING CHANGE in the body is a major', () => withRepo({}, (r) => {
  r.commit('dashboard/src/a.ts', 'fix: x\n\nBREAKING CHANGE: the sync format changed');
  assert.equal(r.next(), '1.0.0');
}));

test('chore(deps) in a desk path is a patch; other chores are a skip', () => withRepo({}, (r) => {
  r.commit('dashboard/src/a.ts', 'chore(desk): tidy');
  r.commit('dashboard/src/b.ts', 'docs: words');
  r.commit('dashboard/src/c.ts', 'ci: step');
  r.commit('dashboard/src/d.ts', 'test: more');
  r.commit('dashboard/src/e.ts', 'style: format');
  assert.equal(r.next(), 'skip');
  r.commit('dashboard/package-lock.json', 'chore(deps): bump preact');
  assert.equal(r.next(), '0.3.2');
}));

test('chore(deps) outside the desk paths does not release', () => withRepo({}, (r) => {
  r.commit('pubspec.lock', 'chore(deps): bump flutter package');
  assert.equal(r.next(), 'skip');
}));

test('only desk-v* tags count; the app v* tags are invisible', () => withRepo({ tag: 'desk-v0.3.1' }, (r) => {
  r.commit('dashboard/src/a.ts', 'fix: bug');
  r.git('tag', 'v9.9.9');
  assert.equal(r.next(), '0.3.2');
}));

test('the newest desk tag is the base', () => withRepo({ tag: 'desk-v0.3.1' }, (r) => {
  r.commit('dashboard/src/a.ts', 'feat: one');
  r.git('tag', 'desk-v0.4.0');
  assert.equal(r.next(), 'skip');
  r.commit('dashboard/src/b.ts', 'fix: two');
  assert.equal(r.next(), '0.4.1');
}));

test('the first release is the version in tauri.conf.json', () => withRepo({ tag: null, confVersion: '0.1.0' }, (r) => {
  r.commit('dashboard/src/a.ts', 'feat: first');
  assert.equal(r.next(), '0.1.0');
}));

test('the first release with no desk commit at all still skips only in auto mode', () => withRepo({ tag: null }, (r) => {
  assert.equal(r.next(), 'skip');
}));

test('a higher version set by hand in tauri.conf.json wins', () => withRepo({}, (r) => {
  r.setConf('0.9.0');
  r.commit('dashboard/src/a.ts', 'fix: bug');
  assert.equal(r.next(), '0.9.0');
  r.setConf('0.1.0');
  r.git('commit', '-qam', 'fix: lower again');
  assert.equal(r.next(), '0.3.2');
}));

test('only the top-level version is read from tauri.conf.json', () => withRepo({ confVersion: '0.1.0' }, (r) => {
  r.commit('dashboard/src/a.ts', 'fix: bug');
  assert.equal(r.next(), '0.3.2'); // the nested "version": "9.9.9" is ignored
}));

test('an explicit bump releases even with no new desk commit', () => withRepo({ tag: 'desk-v0.3.1' }, (r) => {
  assert.equal(r.next('major'), '1.0.0');
  assert.equal(r.next('minor'), '0.4.0');
  assert.equal(r.next('patch'), '0.3.2');
}));

test('an explicit bump overrides what the commits say', () => withRepo({}, (r) => {
  r.commit('dashboard/src/a.ts', 'feat: feature');
  assert.equal(r.next('patch'), '0.3.2');
}));

test('an unknown bump is refused', () => withRepo({}, (r) => {
  assert.throws(() => r.next('huge'), /Command failed/);
}));
