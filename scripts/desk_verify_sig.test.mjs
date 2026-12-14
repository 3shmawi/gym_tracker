// scripts/desk_verify_sig.mjs against a throw-away key pair made here, with
// the same file layout as `tauri signer sign` (minisign). Run: node --test scripts/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, randomBytes, sign } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkPublicKey, parsePublicKey, verifySignature, SigError } from './desk_verify_sig.mjs';

const cli = join(dirname(fileURLToPath(import.meta.url)), 'desk_verify_sig.mjs');
const b64 = (text) => Buffer.from(text, 'utf8').toString('base64');

function makeKey() {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519');
  const raw = publicKey.export({ format: 'der', type: 'spki' }).subarray(12);
  const keyId = randomBytes(8);
  const pubkey = b64(`untrusted comment: minisign public key: TEST\n${Buffer.concat([Buffer.from('Ed'), keyId, raw]).toString('base64')}\n`);
  return { privateKey, keyId, pubkey };
}

function makeSig({ privateKey, keyId }, data, { alg = 'ED', trusted = 'timestamp:1\tfile:x.exe\tversion:1.2.3' } = {}) {
  const message = alg === 'ED' ? createHash('blake2b512').update(data).digest() : data;
  const sig = sign(null, message, privateKey);
  const global = sign(null, Buffer.concat([sig, Buffer.from(trusted)]), privateKey);
  const body = Buffer.concat([Buffer.from(alg), keyId, sig]).toString('base64');
  return b64(`untrusted comment: signature from tauri secret key\n${body}\ntrusted comment: ${trusted}\n${global.toString('base64')}\n`);
}

const data = Buffer.from('pretend installer bytes');
const verify = (args) => verifySignature({ data, version: '1.2.3', ...args });

test('a good signature (prehashed ED) verifies and returns the trusted comment', () => {
  const key = makeKey();
  assert.match(verify({ sigBase64: makeSig(key, data), pubkeyBase64: key.pubkey }), /version:1\.2\.3/);
});

test('a good legacy signature (raw Ed) verifies', () => {
  const key = makeKey();
  verify({ sigBase64: makeSig(key, data, { alg: 'Ed' }), pubkeyBase64: key.pubkey });
});

test('another key pair is refused', () => {
  const key = makeKey();
  const other = makeKey();
  assert.throws(() => verify({ sigBase64: makeSig(key, data), pubkeyBase64: other.pubkey }), /different key/);
  // Same key id but a different key: the signature itself fails.
  const forged = { ...makeKey(), keyId: key.keyId };
  const forgedPub = b64(`untrusted comment: x\n${Buffer.concat([Buffer.from('Ed'), key.keyId, parsePublicKey(makeKey().pubkey).key]).toString('base64')}\n`);
  assert.throws(() => verify({ sigBase64: makeSig(forged, data), pubkeyBase64: forgedPub }), /does not match/);
});

test('a signature for another version is refused', () => {
  const key = makeKey();
  const sigBase64 = makeSig(key, data, { trusted: 'timestamp:1\tfile:x.exe\tversion:1.2.4' });
  assert.throws(() => verify({ sigBase64, pubkeyBase64: key.pubkey }), /not for version 1\.2\.3/);
  // A longer version must not match by prefix.
  const long = makeSig(key, data, { trusted: 'timestamp:1\tversion:1.2.30' });
  assert.throws(() => verify({ sigBase64: long, pubkeyBase64: key.pubkey }), /not for version/);
});

test('a tampered file is refused', () => {
  const key = makeKey();
  const sigBase64 = makeSig(key, data);
  assert.throws(() => verifySignature({ data: Buffer.from('pretend installer bytez'), version: '1.2.3', sigBase64, pubkeyBase64: key.pubkey }), /does not match its signature/);
});

test('a tampered trusted comment is refused', () => {
  const key = makeKey();
  const text = Buffer.from(makeSig(key, data), 'base64').toString('utf8').replace('version:1.2.3', 'version:9.9.9');
  assert.throws(() => verify({ sigBase64: b64(text), pubkeyBase64: key.pubkey, version: '9.9.9' }), /trusted comment does not match/);
});

test('malformed inputs are refused with short reasons', () => {
  const key = makeKey();
  const sigBase64 = makeSig(key, data);
  assert.throws(() => verify({ sigBase64: '!!!', pubkeyBase64: key.pubkey }), SigError);
  assert.throws(() => verify({ sigBase64, pubkeyBase64: '' }), SigError);
  assert.throws(() => verify({ sigBase64, pubkeyBase64: b64('untrusted comment: x\nAAAA\n') }), /wrong length/);
  assert.throws(() => verify({ sigBase64, pubkeyBase64: key.pubkey, version: '1.2' }), /X\.Y\.Z/);
  const noTrusted = b64(Buffer.from(sigBase64, 'base64').toString('utf8').split('\n').slice(0, 2).join('\n'));
  assert.throws(() => verify({ sigBase64: noTrusted, pubkeyBase64: key.pubkey }), /trusted comment/);
});

test('checkPublicKey tells a real key, the placeholder and a broken value apart', () => {
  const key = makeKey();
  const conf = (pubkey) => JSON.stringify({ plugins: { updater: { pubkey } } });
  assert.equal(checkPublicKey(conf(key.pubkey)), 'ok');
  assert.equal(checkPublicKey(conf(b64('untrusted comment: AZM-PLACEHOLDER\nreplace\n'))), 'placeholder');
  assert.throws(() => checkPublicKey(conf('')), /no plugins\.updater\.pubkey/);
  assert.throws(() => checkPublicKey('{}'), /no plugins\.updater\.pubkey/);
  assert.throws(() => checkPublicKey(conf(b64('untrusted comment: x\nnope\n'))), SigError);
});

test('the command line: exit codes and no key material in the output', () => {
  const key = makeKey();
  const dir = mkdtempSync(join(tmpdir(), 'desk-verify-'));
  try {
    const conf = join(dir, 'tauri.conf.json');
    writeFileSync(conf, JSON.stringify({ plugins: { updater: { pubkey: key.pubkey } } }));
    writeFileSync(join(dir, 'a.exe'), data);
    writeFileSync(join(dir, 'a.exe.sig'), makeSig(key, data));
    const run = (...args) => {
      try {
        return { code: 0, out: execFileSync('node', [cli, ...args], { encoding: 'utf8', stdio: 'pipe' }) };
      } catch (error) {
        return { code: error.status, out: `${error.stdout}${error.stderr}` };
      }
    };
    assert.equal(run(join(dir, 'a.exe'), join(dir, 'a.exe.sig'), '1.2.3', conf).code, 0);
    const bad = run(join(dir, 'a.exe'), join(dir, 'a.exe.sig'), '1.2.4', conf);
    assert.equal(bad.code, 1);
    assert.ok(!bad.out.includes(key.pubkey));
    assert.equal(run(join(dir, 'a.exe')).code, 2);
    assert.equal(run('--check-pubkey', conf).code, 0);
    writeFileSync(conf, JSON.stringify({ plugins: { updater: { pubkey: b64('untrusted comment: AZM-PLACEHOLDER\nx\n') } } }));
    assert.equal(run('--check-pubkey', conf).code, 3);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
