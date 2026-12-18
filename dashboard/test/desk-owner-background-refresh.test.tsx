 
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { failed, ok, type Result } from '../src/core/result';
import { toMemberRequest, type DeskEntry, type DeskOwnerRepository, type FollowupReply, type GymAlert, type ReportToday } from '../src/desk-owner/api';
import { AlertsPage } from '../src/desk-owner/AlertsPage';
import { DeskOwnerPage } from '../src/desk-owner/DeskOwnerPage';
import { FollowupPage } from '../src/desk-owner/FollowupPage';
import { MoneyPage } from '../src/desk-owner/MoneyPage';
import { RequestsPage } from '../src/desk-owner/RequestsPage';
import { TodayPage } from '../src/desk-owner/TodayPage';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n } from '../src/i18n';
import { range } from './moneyFixtures';

// Background refresh (useAutoRefresh): every 30 s each owner page reloads silently. The data stays on
// screen, there is no spinner, and a failed background call changes nothing visible.

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-13T10:00:00Z');
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const server = { kind: 'server', reason: 'x' } as const;

let host: HTMLElement;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
  vi.setSystemTime(NOW);
  Object.defineProperty(document, 'visibilityState', { get: () => 'visible', configurable: true });
  Object.defineProperty(navigator, 'onLine', { get: () => true, configurable: true });
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => {
    render(null, host);
  });
  host.remove();
  vi.useRealTimers();
});

const settle = async () => {
  for (let i = 0; i < 6; i++) await act(async () => { await Promise.resolve(); });
};
async function mount(node: ComponentChildren) {
  await act(() => {
    render(<I18nContext.Provider value={makeI18n('en')}>{node}</I18nContext.Provider>, host);
  });
  await settle();
}
const tick = async () => {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(30_000);
  });
  await settle();
};
const q = (s: string) => host.querySelector<HTMLElement>(s);

/** First call answers [first]; later calls answer from [next] (a hanging call, then a failure). */
function script<T>(first: Result<T>) {
  const queue: (() => Promise<Result<T>>)[] = [];
  const fn = vi.fn(() => (queue.length > 0 ? (queue.shift() as () => Promise<Result<T>>)() : Promise.resolve(first)));
  return { fn, hang: () => queue.push(() => new Promise<Result<T>>(() => undefined)), fail: () => queue.push(() => Promise.resolve(failed<T>(server))) };
}

/** Mounts, then checks: data shown; a hanging background reload shows no spinner and keeps the data. */
async function check(page: ComponentChildren, s: ReturnType<typeof script>, marker: () => string | null | undefined, expected: string, busy = '[aria-busy=true]') {
  await mount(page);
  expect(marker()).toContain(expected);
  const calls = s.fn.mock.calls.length;
  s.hang();
  await tick();
  expect(s.fn.mock.calls.length).toBe(calls + 1);
  expect(q(busy)).toBeNull();
  expect(marker()).toContain(expected);
}
describe('background refresh keeps the page steady', () => {
  it('Today', async () => {
    const s = script<ReportToday>(ok({ asOf: null, desk: { state: 'none', deviceName: null, lastSeenAt: null }, date: '2026-12-13', moneyIn: { total: 745_000, subscriptions: 0, sales: 0, collections: 0, byMethod: { cash: 0, card: 0, wallet: 0, transfer: 0 } }, refunds: 0, moneyOut: 0, cash: { open: false, expected: null, openedAt: null, staffName: null }, checkIns: { today: 0, yesterday: 0, byHour: Array.from({ length: 24 }, () => 0) }, newSubscriptions: { total: 0, renewals: 0, new: 0 }, expiringWeek: 0, debts: { total: 0, customers: 0 }, attention: [] }));
    const repo = { reportToday: s.fn, weeklySummary: vi.fn(() => Promise.resolve(ok(null))) } as unknown as DeskOwnerRepository;
    await check(<TodayPage gym={owner} desk={repo} online />, s, () => q('[data-testid=today-total]')?.textContent, '7,450');
    expect(q('[data-testid=today-refresh]')?.textContent).not.toMatch(/ing/);
  });

  it('Today keeps the numbers when the background call fails', async () => {
    const s = script<ReportToday>(ok({ asOf: null, desk: { state: 'none', deviceName: null, lastSeenAt: null }, date: '2026-12-13', moneyIn: { total: 745_000, subscriptions: 0, sales: 0, collections: 0, byMethod: { cash: 0, card: 0, wallet: 0, transfer: 0 } }, refunds: 0, moneyOut: 0, cash: { open: false, expected: null, openedAt: null, staffName: null }, checkIns: { today: 0, yesterday: 0, byHour: Array.from({ length: 24 }, () => 0) }, newSubscriptions: { total: 0, renewals: 0, new: 0 }, expiringWeek: 0, debts: { total: 0, customers: 0 }, attention: [] }));
    const repo = { reportToday: s.fn, weeklySummary: vi.fn(() => Promise.resolve(ok(null))) } as unknown as DeskOwnerRepository;
    await mount(<TodayPage gym={owner} desk={repo} online />);
    s.fail();
    await tick();
    expect(s.fn).toHaveBeenCalledTimes(2);
    expect(q('[data-testid=today-total]')?.textContent).toContain('7,450');
    expect(q('[role=alert]')).toBeNull();
    expect(q('.banner')).toBeNull();
  });

  it('Money', async () => {
    const s = script(ok(range()));
    const repo = { reportRange: s.fn } as unknown as DeskOwnerRepository;
    await check(<MoneyPage gym={owner} desk={repo} online />, s, () => q('[data-testid=money-sub]')?.textContent, 'Power Gym');
    expect(q('[data-testid=money-refresh]')?.textContent).not.toMatch(/ing/);
  });

  it('Money keeps the numbers when the background call fails', async () => {
    const s = script(ok(range()));
    const repo = { reportRange: s.fn } as unknown as DeskOwnerRepository;
    await mount(<MoneyPage gym={owner} desk={repo} online />);
    s.fail();
    await tick();
    expect(s.fn).toHaveBeenCalledTimes(2);
    expect(q('[data-testid=money-sub]')?.textContent).toContain('Power Gym');
    expect(q('[role=alert]')).toBeNull();
  });

  it('Follow-up', async () => {
    const reply: FollowupReply = {
      date: '2026-12-13', asOf: null, list: 'expiring', counts: { expiring: 1, expired: 0, debt: 0, inactive: 0 }, contacted: { expiring: 0, expired: 0, debt: 0, inactive: 0 },
      detail: { rows: [{ customerId: 'a', name: 'Member A', phone: '01012345678', packageName: 'Monthly', endDate: '2026-12-16', days: 3, debt: 0, lastVisit: null, archived: false, deleted: false, contacted: null }], total: 1, truncated: false, templates: { expiring: 'Hi' } },
    };
    const s = script(ok(reply));
    const repo = { followupList: s.fn } as unknown as DeskOwnerRepository;
    await check(<FollowupPage gym={owner} desk={repo} online />, s, () => q('[data-testid=followup]')?.textContent, 'Member A');
  });

  it('Follow-up keeps the rows when the background call fails', async () => {
    const reply: FollowupReply = {
      date: '2026-12-13', asOf: null, list: 'expiring', counts: { expiring: 1, expired: 0, debt: 0, inactive: 0 }, contacted: { expiring: 0, expired: 0, debt: 0, inactive: 0 },
      detail: { rows: [{ customerId: 'a', name: 'Member A', phone: '01012345678', packageName: 'Monthly', endDate: '2026-12-16', days: 3, debt: 0, lastVisit: null, archived: false, deleted: false, contacted: null }], total: 1, truncated: false, templates: { expiring: 'Hi' } },
    };
    const s = script(ok(reply));
    const repo = { followupList: s.fn } as unknown as DeskOwnerRepository;
    await mount(<FollowupPage gym={owner} desk={repo} online />);
    s.fail();
    await tick();
    expect(s.fn).toHaveBeenCalledTimes(2);
    expect(q('[data-testid=followup]')?.textContent).toContain('Member A');
    expect(q('[role=alert]')).toBeNull();
  });

  it('Alerts', async () => {
    const a: GymAlert = { id: 1, kind: 'refund', at: NOW, staffName: 'Sara', amount: 5_000, reason: null, refs: {}, seen: false };
    const s = script(ok({ alerts: [a], next: null, unseen: 1, held: 0 }));
    const repo = { alerts: s.fn, heldTxs: vi.fn(() => Promise.resolve(ok([]))) } as unknown as DeskOwnerRepository;
    await check(<AlertsPage gym={owner} desk={repo} online />, s, () => q('[data-testid=alerts-needs]')?.textContent, '1');
  });

  it('Alerts keeps the list when the background call fails', async () => {
    const a: GymAlert = { id: 1, kind: 'refund', at: NOW, staffName: 'Sara', amount: 5_000, reason: null, refs: {}, seen: false };
    const s = script(ok({ alerts: [a], next: null, unseen: 1, held: 0 }));
    const repo = { alerts: s.fn, heldTxs: vi.fn(() => Promise.resolve(ok([]))) } as unknown as DeskOwnerRepository;
    await mount(<AlertsPage gym={owner} desk={repo} online />);
    s.fail();
    await tick();
    expect(s.fn).toHaveBeenCalledTimes(2);
    expect(q('[data-testid=alerts-needs]')?.textContent).toContain('1');
    expect(q('[role=alert]')).toBeNull();
  });

  it('Desk page (devices)', async () => {
    const entry: DeskEntry = { id: 'd1', deviceName: 'Reception PC', status: 'active', pairedAt: NOW, lastSeenAt: NOW, held: 2, rejected: 0, blocked: 0 };
    const s = script(ok([entry]));
    const never = () => new Promise(() => undefined); // the QR and pay-options cards below the devices load on their own
    const repo = { status: s.fn, checkinInfo: never, payOptions: never } as unknown as DeskOwnerRepository;
    await check(<DeskOwnerPage gym={owner} desk={repo} online />, s, () => q('[data-testid=desk-device-name]')?.textContent, 'Reception PC', '[data-testid=desk-owner] > [aria-busy=true]');
  });

  it('Requests', async () => {
    const item = toMemberRequest({ id: '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11', kind: 'renew', status: 'pending', created_at: '2026-12-13T10:15:00.123456+00:00', name: 'Sara Ali', phone: '01012345678', package_name: 'Monthly', price: 50000, method: 'transfer', payer: 'Sara', reference: 'ABC-1' });
    const s = script(ok({ items: [item], more: false }));
    const repo = { requests: s.fn, requestsOpenCount: vi.fn(() => Promise.resolve(ok(1))) } as unknown as DeskOwnerRepository;
    await check(<RequestsPage gym={owner} desk={repo} online />, s, () => q('[data-testid=requests]')?.textContent, 'Sara Ali');
  });
});

