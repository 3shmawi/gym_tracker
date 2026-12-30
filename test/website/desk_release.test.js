// Tests for website/assets/desk-release.js and desk.js (run: node --test test/website).
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const assets = path.join(__dirname, '..', '..', 'website', 'assets');
const { newest } = require(path.join(assets, 'desk-release.js'));

const release = (version, more = {}) => ({
  tag_name: `desk-v${version}`, draft: false, prerelease: true, published_at: '2026-12-26T04:43:30Z',
  assets: [
    { name: `azm-desk_${version}_x64-setup.exe.sig`, size: 440 },
    { name: `azm-desk_${version}_x64-setup.exe`, size: 5174921, browser_download_url: 'https://evil.example/x.exe' },
  ],
  ...more,
});
const app = { tag_name: 'v9.9.9', draft: false, published_at: '2026-12-29T00:00:00Z', assets: [] };

test('the highest desk version wins, whatever the order; app releases are ignored', () => {
  assert.deepEqual(newest([app, release('0.9.1'), release('0.20.0'), release('0.19.0')], []), {
    version: '0.20.0', size: 5174921, date: '2026-12-26',
    url: 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v0.20.0/azm-desk_0.20.0_x64-setup.exe',
  });
});

test('a skipped version, a draft and one without its installer are not offered', () => {
  const list = [release('0.22.0', { draft: true }), release('0.21.0', { assets: [] }), release('0.20.0'), release('0.19.0')];
  assert.equal(newest(list, []).version, '0.20.0');
  assert.equal(newest(list, ['0.20.0']).version, '0.19.0');
});

test('hostile or broken answers give nothing', () => {
  for (const list of [null, {}, 'x', [], [null, 1, {}], [app], [release('1.0')], [release('1.0.0-beta')],
    [release('1.0.0/../../x')], [release('9999999.0.0')], [release('1.0.0', { assets: [null, { name: 'x.exe' }] })]]) {
    assert.equal(newest(list, []), null, JSON.stringify(list));
  }
});

async function page(fetch) {
  const els = { 'desk-download': { href: 'list' }, 'desk-info': { hidden: false, textContent: '' }, 'desk-failed': { hidden: true } };
  let ready;
  const context = vm.createContext({
    window: { AzmDeskRelease: { newest: (l) => newest(l, []) } }, fetch,
    document: { addEventListener: (_, f) => { ready = f; }, getElementById: (id) => els[id] },
  });
  vm.runInContext(fs.readFileSync(path.join(assets, 'desk.js'), 'utf8'), context);
  ready();
  await new Promise((r) => setTimeout(r, 5));
  return els;
}

test('the page points the button at the installer', async () => {
  const els = await page(async () => ({ ok: true, json: async () => [release('0.20.0')] }));
  assert.match(els['desk-download'].href, /desk-v0\.20\.0\/azm-desk_0\.20\.0_x64-setup\.exe$/);
  assert.equal(els['desk-info'].textContent, 'v0.20.0 · 4.9 MB · 2026-12-26');
  assert.equal(els['desk-failed'].hidden, true);
});

test('offline, rate-limited or empty: the button stays on the release list and the page says so', async () => {
  for (const answer of [async () => { throw new Error('offline'); }, async () => ({ ok: false }), async () => ({ ok: true, json: async () => [] })]) {
    const els = await page(answer);
    assert.equal(els['desk-download'].href, 'list');
    assert.equal(els['desk-failed'].hidden, false);
  }
});
