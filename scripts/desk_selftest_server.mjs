// The fake update feed of the desk self-update test (docs/designs/desk_releases.md 6.10), run on the
// Windows CI runner only. It stands in for the `desk_api` route `update` and for the GitHub download:
//   POST /functions/v1/desk_api/update   answers an offer for build B
//   GET  /azm-desk_<version>_x64-setup.exe   the installer of build B
// The mode file holds `good` (B, signed by the throwaway key for B) or `refuse` (the offer names
// another version than the one B's signature was made for, so the desk must drop the download).
// Listens on 127.0.0.1 only. It logs whether the desk key header came with each request (never its
// value), so the test can prove the download carries no key.
import { appendFileSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { pathToFileURL } from 'node:url';

const INSTALLER_PATH = /^\/azm-desk_[0-9A-Za-z.\-]{1,64}_x64-setup\.exe$/;

/**
 * @param {{ installer: Buffer, signature: string, version: string, refuseVersion: string,
 *   mode: () => string, log: (entry: object) => void }} options
 */
export function makeServer(options) {
  const { installer, signature, version, refuseVersion, mode, log } = options;
  return createServer((req, res) => {
    const hasKey = typeof req.headers['x-desk-key'] === 'string' && req.headers['x-desk-key'] !== '';
    const url = new URL(req.url ?? '/', 'http://127.0.0.1');
    if (req.method === 'POST' && url.pathname === '/functions/v1/desk_api/update') {
      req.resume();
      req.on('end', () => {
        log({ route: 'update', desk_key: hasKey });
        if (!hasKey) {
          res.writeHead(401, { 'content-type': 'application/json' }).end('{"ok":false,"error":"unauthorized"}');
          return;
        }
        const offered = mode().trim() === 'refuse' ? refuseVersion : version;
        const body = {
          ok: true,
          paused: false,
          update: {
            version: offered,
            url: `http://${req.headers.host ?? '127.0.0.1'}/azm-desk_${offered}_x64-setup.exe`,
            signature,
            pub_date: '2026-01-01T00:00:00Z',
            rollback: false,
          },
        };
        res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(body));
      });
      return;
    }
    if (req.method === 'GET' && INSTALLER_PATH.test(url.pathname)) {
      log({ route: 'installer', desk_key: hasKey });
      res.writeHead(200, { 'content-type': 'application/octet-stream', 'content-length': installer.length }).end(installer);
      return;
    }
    res.writeHead(404).end();
  });
}

function main(argv) {
  const get = (name) => {
    const at = argv.indexOf(name);
    const value = at < 0 ? undefined : argv[at + 1];
    if (value === undefined) throw new Error(`missing ${name}`);
    return value;
  };
  const port = Number(get('--port'));
  const modeFile = get('--mode-file');
  const logFile = get('--log');
  const server = makeServer({
    installer: readFileSync(get('--installer')),
    signature: readFileSync(get('--signature'), 'utf8').trim(),
    version: get('--version'),
    refuseVersion: get('--refuse-version'),
    mode: () => readFileSync(modeFile, 'utf8'),
    log: (entry) => appendFileSync(logFile, `${JSON.stringify(entry)}\n`),
  });
  server.listen(port, '127.0.0.1');
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) main(process.argv.slice(2));
