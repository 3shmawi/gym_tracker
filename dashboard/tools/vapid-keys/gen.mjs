// Makes the VAPID key pair of the owner's Web Push alerts (RFC 8292).
//
//   node dashboard/tools/vapid-keys/gen.mjs <private-key-file>
//
// - writes the PRIVATE key (a P-256 JWK, one line) to <private-key-file> with
//   mode 0600, and only there; it refuses to overwrite a file and refuses a
//   path inside this repository (a key in the work tree can be committed);
// - prints ONLY the public key (base64url, the 65-byte uncompressed point):
//   that one is public by design and goes into VAPID_PUBLIC_KEY.
// Plain Node, no packages. Next steps: docs/release.md → "Web Push (owner
// alerts)". Never paste the private key in a chat, an issue or a log.
import { existsSync, lstatSync, mkdirSync, realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, resolve, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const b64url = (bytes) => Buffer.from(bytes).toString('base64url');

/** A new P-256 key: the private JWK and the public key as the browser wants it. */
export async function generate() {
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const jwk = await crypto.subtle.exportKey('jwk', pair.privateKey);
  const raw = new Uint8Array(await crypto.subtle.exportKey('raw', pair.publicKey));
  return {
    privateJwk: { kty: jwk.kty, crv: jwk.crv, x: jwk.x, y: jwk.y, d: jwk.d },
    publicKey: b64url(raw),
  };
}

/** The folder with a `.git` entry that contains [dir], or null. */
export function repoRootOf(dir) {
  let current = resolve(dir);
  for (;;) {
    if (existsSync(join(current, '.git'))) return current;
    const parent = dirname(current);
    if (parent === current) return null;
    current = parent;
  }
}

const inside = (child, parent) => child === parent || child.startsWith(parent.endsWith(sep) ? parent : parent + sep);

/** The real path of a file that may not exist yet: the real folder plus the file name. */
function realTarget(path) {
  const full = resolve(path);
  const folder = dirname(full);
  return join(existsSync(folder) ? realpathSync(folder) : folder, basename(full));
}

/**
 * Runs the tool. Returns the exit code; [io] is injectable for tests:
 * { cwd, scriptDir, out(line), err(line) }.
 */
export async function main(argv, io = {}) {
  const cwd = io.cwd ?? process.cwd();
  const scriptDir = io.scriptDir ?? dirname(fileURLToPath(import.meta.url));
  const out = io.out ?? ((line) => process.stdout.write(`${line}\n`));
  const err = io.err ?? ((line) => process.stderr.write(`${line}\n`));
  if (argv.length !== 1 || argv[0].startsWith('-')) {
    err('Usage: node dashboard/tools/vapid-keys/gen.mjs <private-key-file>');
    return 2;
  }
  const target = realTarget(resolve(cwd, argv[0]));
  const roots = new Set([repoRootOf(scriptDir), repoRootOf(cwd), repoRootOf(dirname(target))].filter(Boolean).map((r) => realpathSync(r)));
  for (const root of roots) {
    if (inside(target, root)) {
      err('Refused: that path is inside a git repository. Choose a folder outside it (for example ~/azm-secrets/vapid.json).');
      return 1;
    }
  }
  if (existsSync(target) || (() => { try { lstatSync(target); return true; } catch { return false; } })()) {
    err('Refused: the file already exists. Delete it yourself first if you really want a new key.');
    return 1;
  }
  const keys = await generate();
  mkdirSync(dirname(target), { recursive: true, mode: 0o700 });
  // flag "wx": never overwrite, even if the file appeared a moment ago.
  writeFileSync(target, `${JSON.stringify(keys.privateJwk)}\n`, { mode: 0o600, flag: 'wx' });
  out(keys.publicKey);
  err('The private key was written to the file you named (mode 600). Set it as the VAPID_PRIVATE_KEY secret, then delete the file.');
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main(process.argv.slice(2));
}
