#!/usr/bin/env node
// Verifies a minisign signature made by `tauri signer sign` against the public
// key committed in dashboard/src-tauri/tauri.conf.json (plugins.updater.pubkey),
// with Node's own `crypto` and no packages. The sign job of
// .github/workflows/desk-release.yml runs it in a step WITHOUT secrets, so a
// key-pair mismatch fails before any desk could get a signature it cannot check
// (docs/designs/desk_releases.md 6.4).
//
//   node scripts/desk_verify_sig.mjs <file> <file.sig> <version> [tauri.conf.json]
//   node scripts/desk_verify_sig.mjs --check-pubkey [tauri.conf.json]
//
// Exit codes: 0 ok · 1 verification failed · 2 bad usage · 3 --check-pubkey:
// the committed key is still the placeholder (the owner has not set it yet).
//
// Formats (minisign, as written by tauri-cli 2.x). Both the config value and
// the .sig file are base64 of the minisign file text:
//   public key file:  "untrusted comment: ..." / base64(Ed | keyid[8] | pk[32])
//   signature file:   "untrusted comment: ..." / base64(alg | keyid[8] | sig[64])
//                     "trusted comment: ..."   / base64(global_sig[64])
//   alg "ED": Ed25519 over BLAKE2b-512(file); "Ed": over the file itself.
//   global_sig: Ed25519 over sig[64] + the trusted comment's bytes.
// The trusted comment carries tab-separated fields; "version:X.Y.Z" must be
// the release's version, so an old signature cannot be passed off as a new one.
import { createHash, createPublicKey, verify } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const SPKI_ED25519_PREFIX = Buffer.from('302a300506032b6570032100', 'hex');
const SEMVER = /^\d+\.\d+\.\d+$/;
const DEFAULT_CONFIG = fileURLToPath(new URL('../dashboard/src-tauri/tauri.conf.json', import.meta.url));

export class SigError extends Error {
  constructor(message, code = 1) {
    super(message);
    this.name = 'SigError';
    this.code = code;
  }
}

/** The base64-decoded text of a minisign file, split into lines. */
function fileLines(base64, what) {
  if (typeof base64 !== 'string' || base64.trim() === '' || !/^[A-Za-z0-9+/=\s]+$/.test(base64)) {
    throw new SigError(`${what} is not base64`);
  }
  return Buffer.from(base64.replace(/\s+/g, ''), 'base64').toString('utf8').split(/\r?\n/);
}

function line64(line, length, what) {
  const bytes = Buffer.from(line ?? '', 'base64');
  if (bytes.length !== length || bytes.toString('base64') !== (line ?? '')) throw new SigError(`${what} has the wrong length`);
  return bytes;
}

/** Parses the config value `plugins.updater.pubkey` → { keyId, key }. */
export function parsePublicKey(base64) {
  const lines = fileLines(base64, 'public key');
  if (!lines[0]?.startsWith('untrusted comment:')) throw new SigError('public key has no comment line');
  const body = line64(lines[1], 42, 'public key');
  if (body.subarray(0, 2).toString('latin1') !== 'Ed') throw new SigError('public key is not an Ed25519 key');
  return { keyId: body.subarray(2, 10), key: body.subarray(10) };
}

function publicKeyObject(raw) {
  return createPublicKey({ key: Buffer.concat([SPKI_ED25519_PREFIX, raw]), format: 'der', type: 'spki' });
}

/**
 * Verifies `data` (the installer's bytes) against the signature file text
 * `sigBase64` and the public key `pubkeyBase64`; the trusted comment must hold
 * `version:<version>`. Throws SigError, returns the trusted comment.
 */
export function verifySignature({ data, sigBase64, pubkeyBase64, version }) {
  if (!SEMVER.test(version ?? '')) throw new SigError('version must be X.Y.Z', 2);
  const pub = parsePublicKey(pubkeyBase64);
  const lines = fileLines(sigBase64, 'signature');
  if (!lines[0]?.startsWith('untrusted comment:')) throw new SigError('signature has no comment line');
  const sigBody = line64(lines[1], 74, 'signature');
  const alg = sigBody.subarray(0, 2).toString('latin1');
  if (alg !== 'ED' && alg !== 'Ed') throw new SigError('unknown signature algorithm');
  if (!sigBody.subarray(2, 10).equals(pub.keyId)) throw new SigError('signature was made by a different key');
  const sig = sigBody.subarray(10);
  const trustedPrefix = 'trusted comment: ';
  if (!lines[2]?.startsWith(trustedPrefix)) throw new SigError('signature has no trusted comment');
  const trusted = lines[2].slice(trustedPrefix.length);
  const globalSig = line64(lines[3], 64, 'global signature');

  const key = publicKeyObject(pub.key);
  const message = alg === 'ED' ? createHash('blake2b512').update(data).digest() : data;
  if (!verify(null, message, key, sig)) throw new SigError('the installer does not match its signature');
  if (!verify(null, Buffer.concat([sig, Buffer.from(trusted, 'utf8')]), key, globalSig)) {
    throw new SigError('the trusted comment does not match its signature');
  }
  if (!trusted.split('\t').includes(`version:${version}`)) {
    throw new SigError(`the signature is not for version ${version}`);
  }
  return trusted;
}

/** `plugins.updater.pubkey` of a tauri.conf.json text, or null. */
export function pubkeyOf(configText) {
  const value = JSON.parse(configText)?.plugins?.updater?.pubkey;
  return typeof value === 'string' && value !== '' ? value : null;
}

/** 'ok' · 'placeholder' (the owner has not set the real key yet) · throws SigError. */
export function checkPublicKey(configText) {
  const value = pubkeyOf(configText);
  if (value === null) throw new SigError('tauri.conf.json has no plugins.updater.pubkey');
  const text = fileLines(value, 'public key').join('\n');
  if (text.includes('AZM-PLACEHOLDER')) return 'placeholder';
  parsePublicKey(value);
  return 'ok';
}

function main(argv) {
  if (argv[0] === '--check-pubkey') {
    const state = checkPublicKey(readFileSync(argv[1] ?? DEFAULT_CONFIG, 'utf8'));
    console.log(state);
    return state === 'ok' ? 0 : 3;
  }
  const [file, sigFile, version, config] = argv;
  if (!file || !sigFile || !version) {
    console.error('usage: desk_verify_sig.mjs <file> <file.sig> <version> [tauri.conf.json]');
    return 2;
  }
  const pubkeyBase64 = pubkeyOf(readFileSync(config ?? DEFAULT_CONFIG, 'utf8'));
  if (pubkeyBase64 === null) throw new SigError('tauri.conf.json has no plugins.updater.pubkey');
  verifySignature({ data: readFileSync(file), sigBase64: readFileSync(sigFile, 'utf8'), pubkeyBase64, version });
  console.log(`signature ok for version ${version}`);
  return 0;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (error) {
    // Never print file contents or key material, only our own short reasons.
    console.error(`desk_verify_sig: ${error instanceof SigError ? error.message : 'unexpected error'}`);
    process.exitCode = error instanceof SigError ? error.code : 1;
  }
}
