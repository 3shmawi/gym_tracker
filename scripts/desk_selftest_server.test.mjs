import assert from 'node:assert/strict';
import { test } from 'node:test';
import { makeServer } from './desk_selftest_server.mjs';

async function run(mode) {
  const logs = [];
  const state = { mode };
  const server = makeServer({ installer: Buffer.from('EXE'), signature: 'SIG', version: '1.0.0-selftest.2', refuseVersion: '1.0.0-selftest.3', mode: () => state.mode, log: (e) => logs.push(e) });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  return { base, logs, state, close: () => server.close() };
}
const post = (base, headers = {}) => fetch(`${base}/functions/v1/desk_api/update`, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: '{}' });

test('offers build B with its signature when it is asked with a desk key', async () => {
  const s = await run('good\n');
  const res = await post(s.base, { 'x-desk-key': 'k' });
  const body = await res.json();
  assert.equal(body.update.version, '1.0.0-selftest.2');
  assert.equal(body.update.signature, 'SIG');
  assert.match(body.update.url, /^http:\/\/127\.0\.0\.1:\d+\/azm-desk_1\.0\.0-selftest\.2_x64-setup\.exe$/);
  assert.deepEqual(s.logs, [{ route: 'update', desk_key: true }]);
  s.close();
});

test('refuse mode names another version than the signature was made for', async () => {
  const s = await run('refuse');
  const body = await (await post(s.base, { 'x-desk-key': 'k' })).json();
  assert.equal(body.update.version, '1.0.0-selftest.3');
  assert.equal(body.update.signature, 'SIG');
  s.close();
});

test('the mode is read on every request', async () => {
  const s = await run('refuse');
  s.state.mode = 'good';
  assert.equal((await (await post(s.base, { 'x-desk-key': 'k' })).json()).update.version, '1.0.0-selftest.2');
  s.close();
});

test('no desk key: 401', async () => {
  const s = await run('good');
  assert.equal((await post(s.base)).status, 401);
  s.close();
});

test('serves the installer and logs that no key came with the download', async () => {
  const s = await run('good');
  const res = await fetch(`${s.base}/azm-desk_1.0.0-selftest.2_x64-setup.exe`);
  assert.equal(Buffer.from(await res.arrayBuffer()).toString(), 'EXE');
  assert.deepEqual(s.logs, [{ route: 'installer', desk_key: false }]);
  assert.equal((await fetch(`${s.base}/etc/passwd`)).status, 404);
  assert.equal((await fetch(`${s.base}/azm-desk_../x_x64-setup.exe`)).status, 404);
  s.close();
});
