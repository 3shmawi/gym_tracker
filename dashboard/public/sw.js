// Azm service worker: shows the owner's Web Push alerts and nothing else.
// No fetch handler and no cache: every request goes to the network as if this
// file did not exist. No imports. (docs/features/desk.md -> "Owner alerts on
// the phone (W7)")
'use strict';

const FALLBACK = { t: 'Azm', b: '' };
// The only places a tap may open: a gym's start page, alerts, member requests or
// (for a coach) This week, of this origin.
const TAP_PATH = /^\/g\/[0-9a-f-]{36}(\/(alerts|requests|week|members))?$/;

function parse(event) {
  try {
    const data = event.data ? event.data.json() : null;
    if (data === null || typeof data !== 'object') return FALLBACK;
    return {
      t: typeof data.t === 'string' && data.t !== '' ? data.t.slice(0, 120) : FALLBACK.t,
      b: typeof data.b === 'string' ? data.b.slice(0, 240) : FALLBACK.b,
      u: typeof data.u === 'string' ? data.u : '/',
      tag: typeof data.tag === 'string' ? data.tag.slice(0, 80) : undefined,
    };
  } catch {
    return FALLBACK;
  }
}

/** The path a tap opens: one of the gym pages above, else the start page. */
function target(u) {
  return typeof u === 'string' && TAP_PATH.test(u) ? u : '/';
}

self.addEventListener('push', (event) => {
  const m = parse(event);
  event.waitUntil(
    self.registration.showNotification(m.t, {
      body: m.b,
      tag: m.tag,
      data: { u: target(m.u) },
      icon: '/favicon-192.png',
      badge: '/favicon-32.png',
    }),
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const path = target(event.notification.data && event.notification.data.u);
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((windows) => {
      const open = windows.find((w) => new URL(w.url).origin === self.location.origin);
      if (open) {
        return open.focus().then(() => (typeof open.navigate === 'function' ? open.navigate(path) : undefined));
      }
      return self.clients.openWindow(path);
    }),
  );
});
