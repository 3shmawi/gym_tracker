import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { generate, main } from './gen.mjs';

const scriptDir = fileURLToPath(new URL('.', import.meta.url));
const b64url = (text) => Buffer.from(text, 'base64url');

function harness(cwd) {
  const lines = { out: [], err: [] };
  return { lines, io: { cwd, scriptDir, out: (l) => lines.out.push(l), err: (l) => lines.err.push(l) } };
}
// A scratch folder outside the repository (the OS temp dir is not inside it).
const scratch = () => mkdtempSync(join(tmpdir(), 'vapid-test-'));

test('generate: a P-256 JWK and a 65-byte uncompressed public key that match', async () => {
  const { privateJwk, publicKey } = await generate();
  assert.equal(privateJwk.kty, 'EC');
  assert.equal(privateJwk.crv, 'P-256');
  const raw = b64url(publicKey);
  assert.equal(raw.length, 65);
  assert.equal(raw[0], 4);
  assert.deepEqual(raw.subarray(1, 33), b64url(privateJwk.x));
  assert.deepEqual(raw.subarray(33), b64url(privateJwk.y));
  assert.equal(b64url(privateJwk.d).length, 32);
  // it really signs
  const key = await crypto.subtle.importKey('jwk', privateJwk, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  assert.equal((await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new Uint8Array(1))).byteLength, 64);
});

test('main: writes the private key mode 600 and prints only the public key', async () => {
  const dir = scratch();
  const file = join(dir, 'keys', 'vapid.json');
  const { io, lines } = harness(dir);
  assert.equal(await main([file], io), 0);
  assert.equal(lines.out.length, 1);
  const jwk = JSON.parse(readFileSync(file, 'utf8'));
  assert.equal(lines.out[0], Buffer.concat([Buffer.of(4), b64url(jwk.x), b64url(jwk.y)]).toString('base64url'));
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.equal(readFileSync(file, 'utf8').trim().split('\n').length, 1);
  const shown = [...lines.out, ...lines.err].join('\n');
  assert.ok(!shown.includes(jwk.d), 'the private part is never printed');
});

test('main: refuses to overwrite a file or a link', async () => {
  const dir = scratch();
  const file = join(dir, 'vapid.json');
  writeFileSync(file, 'keep me');
  const { io, lines } = harness(dir);
  assert.equal(await main([file], io), 1);
  assert.equal(readFileSync(file, 'utf8'), 'keep me');
  assert.equal(lines.out.length, 0);
  symlinkSync(join(dir, 'nowhere'), join(dir, 'link.json'));
  assert.equal(await main([join(dir, 'link.json')], harness(dir).io), 1);
});

test('main: refuses a path inside the repository, also through a symlink', async () => {
  const inRepo = join(scriptDir, 'should-not-exist.json');
  const { io, lines } = harness(scriptDir);
  assert.equal(await main([inRepo], io), 1);
  assert.equal(lines.out.length, 0);
  assert.equal(await main(['relative-inside.json'], harness(scriptDir).io), 1);
  const dir = scratch();
  mkdirSync(join(dir, 'x'));
  symlinkSync(scriptDir, join(dir, 'x', 'link'));
  assert.equal(await main([join(dir, 'x', 'link', 'via-link.json')], harness(dir).io), 1);
});

test('main: needs exactly one file argument', async () => {
  for (const argv of [[], ['a', 'b'], ['--help']]) {
    const { io, lines } = harness(scratch());
    assert.equal(await main(argv, io), 2);
    assert.equal(lines.out.length, 0);
  }
});
