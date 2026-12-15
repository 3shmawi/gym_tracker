// Tests of scripts/desk_control.sh with a fake `curl`: what it checks before
// it talks to Supabase, what it sends, and that the service key never reaches
// a command line or the output. Run: node --test scripts/desk_control.test.mjs
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { test } from 'node:test';
import assert from 'node:assert/strict';

const SCRIPT = resolve(import.meta.dirname, 'desk_control.sh');
const KEY = `sb_secret${'_'}TESTKEY_0123456789`;
const URL = 'https://abcdefghijklmnopqrst.supabase.co';
const SIGNATURE = 's'.repeat(150);
const HASH = 'a'.repeat(64);

// A fake curl (a Node script): logs its arguments and stdin, answers from the
// FAKE_ANSWERS map ("METHOD path" prefix -> {code, body}).
const FAKE_CURL = `#!/usr/bin/env node
const fs = require('fs');
const args = process.argv.slice(2);
const stdin = fs.readFileSync(0, 'utf8');
const out = args[args.indexOf('-o') + 1];
const method = args[args.indexOf('-X') + 1];
const url = args[args.length - 1];
const path = url.split('/rest/v1/')[1];
fs.appendFileSync(process.env.FAKE_LOG, JSON.stringify({ args, stdin, method, path }) + '\\n');
const answers = JSON.parse(process.env.FAKE_ANSWERS || '{}');
const hit = Object.keys(answers).find((k) => (method + ' ' + path).startsWith(k));
const answer = hit ? answers[hit] : { code: 200, body: [] };
fs.writeFileSync(out, JSON.stringify(answer.body));
process.stdout.write(String(answer.code));
`;

function run(env, answers = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'desk-control-'));
  try {
    const bin = join(dir, 'bin');
    spawnSync('mkdir', ['-p', bin]);
    writeFileSync(join(bin, 'curl'), FAKE_CURL);
    chmodSync(join(bin, 'curl'), 0o755);
    const log = join(dir, 'log.jsonl');
    writeFileSync(log, '');
    const result = spawnSync('bash', [SCRIPT], {
      env: {
        PATH: `${bin}:${process.env.PATH}`,
        SUPABASE_URL: URL,
        SUPABASE_SECRET_KEY: KEY,
        FAKE_LOG: log,
        FAKE_ANSWERS: JSON.stringify(answers),
        ...env,
      },
      encoding: 'utf8',
    });
    const calls = readFileSync(log, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l));
    return { ...result, calls, output: `${result.stdout}${result.stderr}` };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const body = (call) => JSON.parse(call.args[call.args.indexOf('--data-binary') + 1]);

function neverLeaksTheKey(result) {
  assert.ok(!result.output.includes(KEY), 'the key is not printed');
  for (const call of result.calls) {
    assert.ok(!call.args.join(' ').includes(KEY), 'the key is not on the command line');
    assert.ok(call.stdin.includes(`apikey: ${KEY}`), 'the key goes in the curl config on stdin');
  }
}

test('pause and resume patch the one control row', () => {
  const answers = { 'PATCH desk_update_control': { code: 200, body: [{ paused: true }] } };
  const pause = run({ ACTION: 'pause', REASON: 'checking a build' }, answers);
  assert.equal(pause.status, 0, pause.output);
  assert.equal(pause.calls.length, 1);
  assert.equal(pause.calls[0].path, 'desk_update_control?id=eq.true');
  assert.equal(body(pause.calls[0]).paused, true);
  assert.equal(body(pause.calls[0]).reason, 'checking a build');
  neverLeaksTheKey(pause);
  const resume = run({ ACTION: 'resume' }, answers);
  assert.equal(resume.status, 0, resume.output);
  assert.equal(body(resume.calls[0]).paused, false);
  assert.equal(body(resume.calls[0]).reason, null);
});

test('a reason over 200 characters or on two lines is refused before any request', () => {
  for (const reason of ['x'.repeat(201), 'one\ntwo']) {
    const result = run({ ACTION: 'pause', REASON: reason });
    assert.notEqual(result.status, 0);
    assert.equal(result.calls.length, 0);
  }
  assert.equal(run({ ACTION: 'pause', REASON: 'x'.repeat(200) }, { PATCH: { code: 200, body: [{}] } }).status, 0);
});

test('a reason with quotes, braces and $() is data, never code', () => {
  const reason = `"}; drop table x; $(touch /tmp/azm-pwned) \`id\` {"a":1}`;
  const result = run({ ACTION: 'pause', REASON: reason }, { PATCH: { code: 200, body: [{}] } });
  assert.equal(result.status, 0, result.output);
  assert.equal(body(result.calls[0]).reason, reason);
});

test('block names a lower, unblocked rollback target', () => {
  const answers = {
    'GET desk_releases?select=blocked&version=eq.1.2.0': { code: 200, body: [{ blocked: false }] },
    'GET desk_releases?select=blocked&version=eq.1.1.0': { code: 200, body: [{ blocked: false }] },
    'PATCH desk_releases?version=eq.1.2.0': { code: 200, body: [{ version: '1.2.0' }] },
  };
  const result = run({ ACTION: 'block', VERSION: '1.2.0', ROLLBACK_TO: '1.1.0', REASON: 'crash on start' }, answers);
  assert.equal(result.status, 0, result.output);
  const patch = result.calls.at(-1);
  assert.equal(patch.method, 'PATCH');
  assert.deepEqual(body(patch), { blocked: true, blocked_reason: 'crash on start', rollback_to: '1.1.0' });
  neverLeaksTheKey(result);
});

test('block without rollback_to sends null', () => {
  const answers = {
    'GET desk_releases': { code: 200, body: [{ blocked: false }] },
    'PATCH desk_releases': { code: 200, body: [{}] },
  };
  const result = run({ ACTION: 'block', VERSION: '1.2.0' }, answers);
  assert.equal(result.status, 0, result.output);
  assert.deepEqual(body(result.calls.at(-1)), { blocked: true, blocked_reason: null, rollback_to: null });
});

test('block refuses bad versions, a higher or equal rollback, a blocked or unknown target', () => {
  const found = { code: 200, body: [{ blocked: false }] };
  const cases = [
    [{ VERSION: '1.2' }, {}],
    [{ VERSION: 'v1.2.0' }, {}],
    [{ VERSION: '1.2.0; x' }, {}],
    [{ VERSION: '' }, {}],
    [{ VERSION: '1.2.0', ROLLBACK_TO: '1.3.0' }, { 'GET desk_releases': found }],
    [{ VERSION: '1.2.0', ROLLBACK_TO: '1.2.0' }, { 'GET desk_releases': found }],
    [{ VERSION: '1.2.0', ROLLBACK_TO: '1.10' }, { 'GET desk_releases': found }],
    [{ VERSION: '1.2.0', ROLLBACK_TO: '1.1.0' }, { 'GET desk_releases?select=blocked&version=eq.1.2.0': found }],
    [
      { VERSION: '1.2.0', ROLLBACK_TO: '1.1.0' },
      {
        'GET desk_releases?select=blocked&version=eq.1.2.0': found,
        'GET desk_releases?select=blocked&version=eq.1.1.0': { code: 200, body: [{ blocked: true }] },
      },
    ],
    [{ VERSION: '1.2.0' }, {}],
  ];
  for (const [env, answers] of cases) {
    const result = run({ ACTION: 'block', ...env }, answers);
    assert.notEqual(result.status, 0, JSON.stringify(env));
    assert.ok(!result.calls.some((c) => c.method === 'PATCH'), `no PATCH for ${JSON.stringify(env)}`);
  }
});

test('1.9.0 is lower than 1.10.0 (numbers, not text)', () => {
  const answers = {
    'GET desk_releases': { code: 200, body: [{ blocked: false }] },
    'PATCH desk_releases': { code: 200, body: [{}] },
  };
  assert.equal(run({ ACTION: 'block', VERSION: '1.10.0', ROLLBACK_TO: '1.9.0' }, answers).status, 0);
  assert.notEqual(run({ ACTION: 'block', VERSION: '1.9.0', ROLLBACK_TO: '1.10.0' }, answers).status, 0);
});

test('unblock clears the block and the rollback', () => {
  const answers = { 'PATCH desk_releases?version=eq.1.2.0': { code: 200, body: [{}] } };
  const result = run({ ACTION: 'unblock', VERSION: '1.2.0' }, answers);
  assert.equal(result.status, 0, result.output);
  assert.deepEqual(body(result.calls[0]), { blocked: false, blocked_reason: null, rollback_to: null });
  assert.notEqual(run({ ACTION: 'unblock', VERSION: '1.2.0', ROLLBACK_TO: '1.1.0' }, answers).status, 0);
  assert.notEqual(run({ ACTION: 'unblock', VERSION: '1.2.0' }, {}).status, 0, 'no row updated');
});

test('register posts the row, the url is built from the version and the repo', () => {
  const dir = mkdtempSync(join(tmpdir(), 'desk-sig-'));
  try {
    const file = join(dir, 'x.sig');
    writeFileSync(file, `${SIGNATURE}\n`);
    const env = {
      ACTION: 'register',
      VERSION: '1.2.0',
      GH_REPO: '3shmawi/gym_tracker',
      SIGNATURE_FILE: file,
      SHA256: HASH,
      MIN_BINARY: '0.1.0',
    };
    const result = run(env, { 'POST desk_releases': { code: 201, body: [{ version: '1.2.0' }] } });
    assert.equal(result.status, 0, result.output);
    assert.deepEqual(body(result.calls[0]), {
      version: '1.2.0',
      url: 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v1.2.0/azm-desk_1.2.0_x64-setup.exe',
      signature: SIGNATURE,
      sha256: HASH,
      min_binary: '0.1.0',
    });
    assert.ok(result.calls[0].args.join(' ').includes('resolution=ignore-duplicates'));
    neverLeaksTheKey(result);
    // A re-run: the duplicate is ignored (an empty answer), not a failure.
    const again = run(env, { 'POST desk_releases': { code: 201, body: [] } });
    assert.equal(again.status, 0);
    assert.match(again.output, /already registered/);
    // Bad input never reaches the network.
    for (const bad of [{ VERSION: '1.2' }, { SHA256: 'xyz' }, { MIN_BINARY: 'latest' }, { GH_REPO: 'a b' }, { SIGNATURE_FILE: join(dir, 'none') }]) {
      const refused = run({ ...env, ...bad });
      assert.notEqual(refused.status, 0, JSON.stringify(bad));
      assert.equal(refused.calls.length, 0);
    }
    writeFileSync(file, 'short');
    assert.notEqual(run(env).status, 0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('a server error stops with its status, never the key', () => {
  const result = run(
    { ACTION: 'pause' },
    { 'PATCH desk_update_control': { code: 401, body: { message: 'Invalid API key' } } },
  );
  assert.notEqual(result.status, 0);
  assert.match(result.output, /answered 401/);
  neverLeaksTheKey(result);
});

test('missing or odd config is refused', () => {
  for (const env of [{ SUPABASE_SECRET_KEY: '' }, { SUPABASE_URL: '' }, { SUPABASE_URL: 'http://abcdefghijklmnopqrst.supabase.co' }, { SUPABASE_URL: 'https://evil.example.com' }, { ACTION: 'drop' }]) {
    const result = run({ ACTION: 'pause', ...env });
    assert.notEqual(result.status, 0, JSON.stringify(env));
    assert.equal(result.calls.length, 0);
  }
});
