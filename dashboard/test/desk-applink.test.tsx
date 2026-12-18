import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DeskApp } from '../src/desk/DeskApp';
import { DeskApiError } from '../src/desksync/api';
import { recordPendingRequests } from '../src/desksync/appCheckin';
import { addMember, button, click, ctxFor, domDump, gymToday, makeRig, mount, OWNER_PIN, q, root, show, signIn, text, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
});
afterEach(() => {
  unmount();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const CODE = 'K7QMR2';

async function boot(rig: Rig, lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn('Owner', OWNER_PIN);
}

/** The customers have reached the server: nothing waits in the outbox. */
const synced = (rig: Rig) => rig.db.tx([{ sql: "UPDATE outbox SET status = 'sent'", params: [] }]);

async function openLinked(rig: Rig, lang: 'en' | 'ar' = 'en'): Promise<void> {
  await boot(rig, lang);
  await click(button(lang === 'ar' ? 'الأعضاء' : 'Members'));
}

describe('the link code on the member page', () => {
  it('shows the code once, with how to use it, and forgets it on close', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Ahmed Fresh', { start: 0, pay: 50_000 });
    await synced(rig);
    const calls: string[] = [];
    rig.deps.linkCode = (customerId) => {
      calls.push(customerId);
      return Promise.resolve({ code: CODE, expires_at: new Date(Date.now() + 86_400_000).toISOString() });
    };
    await openLinked(rig);
    await click(button('Link to Azm app'));
    expect(q('[role=dialog]').textContent).toContain(CODE);
    expect(q('[role=dialog]').textContent).toContain('24 hours');
    expect(q('[role=dialog]').textContent).toContain('Link my gym card');
    // The same code as a QR the member can scan in the app.
    expect(q('[role=dialog] svg.dk-link-qr').getAttribute('aria-label')).toContain('scan in the app');
    expect(q('[role=dialog] svg.dk-link-qr path').getAttribute('d')).not.toBe('');
    expect(calls).toHaveLength(1);
    await click(button('Done'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(domDump()).not.toContain(CODE);
  });

  it.each([
    [new DeskApiError(0, 'network'), 'No internet'],
    [new DeskApiError(429, 'throttled'), 'Too many codes'],
    [new DeskApiError(403, 'not_active'), 'not the active desk'],
    [new DeskApiError(404, 'unknown_customer'), 'not reached the cloud'],
  ])('says what went wrong (%#)', async (error, words) => {
    const rig = await makeRig();
    await addMember(rig, 'Ahmed Fresh', { start: 0 });
    await synced(rig);
    rig.deps.linkCode = () => Promise.reject(error);
    await openLinked(rig);
    await click(button('Link to Azm app'));
    expect(q('[role=alert]').textContent).toContain(words);
    expect(button('Try again')).toBeTruthy();
  });

  it('a member that never synced says so without asking the server', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Ahmed Fresh', { start: 0 });
    const linkCode = vi.fn(() => Promise.resolve({ code: CODE, expires_at: new Date().toISOString() }));
    rig.deps.linkCode = linkCode;
    await openLinked(rig);
    await click(button('Link to Azm app'));
    expect(q('[role=alert]').textContent).toContain('not reached the cloud');
    expect(linkCode).not.toHaveBeenCalled();
  });

  it('a linked member shows the badge and no link button; Arabic works', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Ahmed Fresh', { start: 0 });
    await rig.store.applyPulled([{ table: 'desk_customer_links', row: { id: '00000000-0000-4000-8000-0000000000d1', customer_id: m.id, linked_at: Date.now() - 86_400_000, unlinked_at: null, server_seq: 1 } }]);
    await openLinked(rig, 'ar');
    expect(q('.dk-panel').textContent).toContain('مربوط بـ Azm');
    expect(Array.from(root().querySelectorAll('.dk-panel-acts button')).some((b) => b.textContent.includes('ربط بتطبيق'))).toBe(false);
  });
});

describe('check-ins from the app in the day lists', () => {
  it('shows the mark, and flags a hint the desk disagrees with', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Old Omar', { start: -20, days: 10 });
    await rig.store.applyPulled([{ table: 'checkin_requests', row: { id: '00000000-0000-4000-8000-0000000000c1', customer_id: m.id, at: Date.now() - 60_000, business_date: await gymToday(rig), hint: 'active', status: 'pending', recorded_at: null, server_seq: 1 } }]);
    await recordPendingRequests(ctxFor(rig));
    await boot(rig);
    await click(button('Check-in'));
    expect(q('.dk-list').textContent).toContain('From the app');
    expect(q('.dk-list').textContent).toContain('The app said "active"');
    await click(button('Today'));
    expect(text()).toContain('From the app');
  });
});
