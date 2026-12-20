// The service worker (public/sw.js) is the one script that runs outside the page, so
// its rules are pinned here: no imports, no fetch handler, no remote URL, and a tap
// opens only a gym's own pages (start, alerts, requests, week, members) of this origin. Run: node --test scripts/sw.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../public/sw.js', import.meta.url), 'utf8');
const GYM = 'b0000000-0000-4000-8000-000000000001';

test('no importScripts, no fetch handler, no eval, no remote URL', () => {
  for (const banned of [/importScripts/, /addEventListener\(\s*['"]fetch/, /onfetch/, /\beval\s*\(/, /new Function/, /https?:\/\//, /\bcaches\b/, /\bimport\s*[({]/]) {
    assert.doesNotMatch(source, banned, String(banned));
  }
});

/** Runs sw.js in a sandbox with a fake service worker scope. */
function boot() {
  const handlers = {};
  const shown = [];
  const opened = [];
  const focused = [];
  const navigated = [];
  let windows = [];
  const self = {
    location: { origin: 'https://azmm.pages.dev' },
    addEventListener: (type, fn) => { handlers[type] = fn; },
    registration: { showNotification: (title, options) => { shown.push({ title, options }); return Promise.resolve(); } },
    clients: {
      matchAll: () => Promise.resolve(windows),
      openWindow: (url) => { opened.push(url); return Promise.resolve(); },
    },
  };
  vm.runInNewContext(source, { self, URL });
  return {
    handlers, shown, opened, focused, navigated,
    setWindows: (list) => { windows = list.map((url) => ({ url, focus: () => { focused.push(url); return Promise.resolve(); }, navigate: (to) => { navigated.push(to); return Promise.resolve(); } })); },
  };
}

const pushEvent = (data) => {
  const waits = [];
  return { event: { data: data === undefined ? null : { json: () => (typeof data === 'function' ? data() : data) }, waitUntil: (p) => waits.push(p) }, waits };
};

test('push: shows the title and body with the alert tag, the icon and the target path', async () => {
  const sw = boot();
  const { event, waits } = pushEvent({ t: 'Iron Gym', b: 'Refund — 50 EGP', u: `/g/${GYM}/alerts`, tag: '12' });
  sw.handlers.push(event);
  await Promise.all(waits);
  assert.equal(sw.shown.length, 1);
  assert.equal(sw.shown[0].title, 'Iron Gym');
  assert.equal(sw.shown[0].options.body, 'Refund — 50 EGP');
  assert.equal(sw.shown[0].options.tag, '12');
  assert.deepEqual({ ...sw.shown[0].options.data }, { u: `/g/${GYM}/alerts` });
  assert.ok(sw.shown[0].options.icon.startsWith('/'));
  assert.ok(sw.shown[0].options.badge.startsWith('/'));
});

test('push: a payload that is not JSON, or has the wrong shape, still shows a notification', async () => {
  for (const data of [undefined, () => { throw new SyntaxError('no'); }, 'text', 5, null, { t: 5, b: {}, u: [] }]) {
    const sw = boot();
    const { event, waits } = pushEvent(data);
    sw.handlers.push(event);
    await Promise.all(waits);
    assert.equal(sw.shown.length, 1);
    assert.equal(sw.shown[0].title, 'Azm');
    assert.equal(sw.shown[0].options.data.u, '/');
  }
});

test('push: a target that is not an allowed gym page becomes the start page', async () => {
  const bad = ['https://evil.example/g/' + GYM + '/alerts', '//evil.example', 'javascript:alert(1)', `/g/${GYM}/alerts/../..`, `/g/${GYM}/alerts?x=1`, `/g/${GYM}/alerts#x`, '/g/short/alerts', `/g/${GYM}/alerts\n`, `/g/${GYM}/members/x`, `/g/${GYM}/week/x`, `/g/${GYM}/weeks`, `/g/${GYM}/`];
  for (const u of bad) {
    const sw = boot();
    const { event, waits } = pushEvent({ t: 'x', b: 'y', u });
    sw.handlers.push(event);
    await Promise.all(waits);
    assert.equal(sw.shown[0].options.data.u, '/', u);
  }
});

test('push: the gym start page, requests, This week and Clients are allowed targets', async () => {
  for (const u of [`/g/${GYM}`, `/g/${GYM}/requests`, `/g/${GYM}/week`, `/g/${GYM}/members`]) {
    const sw = boot();
    const { event, waits } = pushEvent({ t: 'x', b: 'y', u });
    sw.handlers.push(event);
    await Promise.all(waits);
    assert.equal(sw.shown[0].options.data.u, u);
  }
});

const click = (u) => { const waits = []; let closed = false; return { event: { notification: { close: () => { closed = true; }, data: u === undefined ? undefined : { u } }, waitUntil: (p) => waits.push(p) }, waits, closed: () => closed }; };

test('click: closes the notification and opens the alerts page in a new window', async () => {
  const sw = boot();
  const c = click(`/g/${GYM}/alerts`);
  sw.handlers.notificationclick(c.event);
  await Promise.all(c.waits);
  assert.ok(c.closed());
  assert.deepEqual(sw.opened, [`/g/${GYM}/alerts`]);
});

test('click: focuses an open window of this origin and sends it to the alerts page', async () => {
  const sw = boot();
  sw.setWindows(['https://other.example/', 'https://azmm.pages.dev/g/x']);
  const c = click(`/g/${GYM}/alerts`);
  sw.handlers.notificationclick(c.event);
  await Promise.all(c.waits);
  assert.deepEqual(sw.focused, ['https://azmm.pages.dev/g/x']);
  assert.deepEqual(sw.navigated, [`/g/${GYM}/alerts`]);
  assert.deepEqual(sw.opened, []);
});

test('click: anything else opens the start page', async () => {
  for (const u of [undefined, 'https://evil.example/', '//evil.example', `/g/${GYM}/money`, 42]) {
    const sw = boot();
    const c = click(u);
    sw.handlers.notificationclick(c.event);
    await Promise.all(c.waits);
    assert.deepEqual(sw.opened, ['/'], String(u));
  }
});
