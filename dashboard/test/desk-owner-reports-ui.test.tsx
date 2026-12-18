import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Failure } from '../src/core/failure';
import type { Lang } from '../src/core/prefs';
import { failed, ok, type Result } from '../src/core/result';
import { MAX_SEEN_IDS, type AlertsPage as AlertsData, type DeskOwnerRepository, type GymAlert, type HeldDecision, type HeldTx, type ReportToday, type WeeklySummary } from '../src/desk-owner/api';
import { AlertsPage } from '../src/desk-owner/AlertsPage';
import { TodayPage } from '../src/desk-owner/TodayPage';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-13T10:00:00Z');
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const captain: ManagedGym = { ...owner, role: 'captain', permissions: new Set(['desk_reports' as const]) };

const minutesAgo = (n: number) => new Date(NOW.getTime() - n * 60_000);

const report = (over: Partial<ReportToday> = {}): ReportToday => ({
  asOf: minutesAgo(2),
  desk: { state: 'active', deviceName: 'Reception PC', lastSeenAt: minutesAgo(2) },
  date: '2026-12-13',
  moneyIn: { total: 745_000, subscriptions: 580_000, sales: 165_000, collections: 20_000, byMethod: { cash: 500_000, card: 245_000, wallet: 0, transfer: 0 } },
  refunds: 10_000,
  moneyOut: 32_000,
  cash: { open: true, expected: 123_400, openedAt: new Date('2026-12-13T07:00:00Z'), staffName: 'Sara' },
  checkIns: { today: 86, yesterday: 74, byHour: [0, 0, 0, 0, 0, 0, 4, 9, 12, 7, 3, 2, 1, 0, 0, 2, 5, 11, 20, 8, 2, 0, 0, 0] },
  newSubscriptions: { total: 7, renewals: 3, new: 4 },
  expiringWeek: 14,
  debts: { total: 230_000, customers: 9 },
  attention: [
    { id: 11, kind: 'cash_difference', at: minutesAgo(5), staffName: 'Sara', amount: -7_500, reason: null },
    { id: 12, kind: 'discount_over_limit', at: minutesAgo(9), staffName: 'Ahmed', amount: null, reason: 'owner pin' },
  ],
  ...over,
});
const zeroReport = report({
  asOf: null,
  desk: { state: 'none', deviceName: null, lastSeenAt: null },
  moneyIn: { total: 0, subscriptions: 0, sales: 0, collections: 0, byMethod: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
  refunds: 0,
  moneyOut: 0,
  cash: { open: false, expected: null, openedAt: null, staffName: null },
  checkIns: { today: 0, yesterday: 0, byHour: Array.from({ length: 24 }, () => 0) },
  newSubscriptions: { total: 0, renewals: 0, new: 0 },
  expiringWeek: 0,
  debts: { total: 0, customers: 0 },
  attention: [],
});

const alert = (id: number, over: Partial<GymAlert> = {}): GymAlert => ({ id, kind: 'refund', at: minutesAgo(id), staffName: 'Sara', amount: 5_000, reason: null, refs: {}, seen: false, ...over });
const page = (alerts: GymAlert[], over: Partial<AlertsData> = {}): AlertsData => ({ alerts, next: null, unseen: alerts.filter((a) => !a.seen).length, held: 0, ...over });
const held = (id: string, over: Partial<HeldTx> = {}): HeldTx => ({ txId: id, deviceName: 'Office laptop', receivedAt: new Date(`2026-12-13T09:0${id.slice(-1)}:00Z`), ops: 4, tables: { subscriptions: 3, sales: 1 }, paymentTotal: 50_000, ...over });

interface Fake {
  reportToday: ReturnType<typeof vi.fn>;
  alerts: ReturnType<typeof vi.fn>;
  markSeen: ReturnType<typeof vi.fn>;
  heldTxs: ReturnType<typeof vi.fn>;
  decideHeld: ReturnType<typeof vi.fn>;
  weeklySummary: ReturnType<typeof vi.fn>;
}
function fake(over: Partial<Record<keyof Fake, (...args: never[]) => unknown>> = {}): Fake & DeskOwnerRepository {
  const base = {
    reportToday: vi.fn(() => Promise.resolve(ok(report()))),
    alerts: vi.fn(() => Promise.resolve(ok(page([])))),
    markSeen: vi.fn((_gym: string, ids: number[]) => Promise.resolve(ok(ids.length))),
    heldTxs: vi.fn(() => Promise.resolve(ok([] as HeldTx[]))),
    decideHeld: vi.fn(() => Promise.resolve(ok<HeldDecision>('applied'))),
    weeklySummary: vi.fn(() => Promise.resolve(ok<WeeklySummary | null>(null))),
  };
  const spied = Object.fromEntries(Object.entries(over).map(([k, fn]) => [k, vi.isMockFunction(fn) ? fn : vi.fn(fn)]));
  return { ...base, ...spied } as unknown as Fake & DeskOwnerRepository;
}

const spies = (repo: DeskOwnerRepository): Fake => repo as unknown as Fake;

let host: HTMLElement;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
  vi.setSystemTime(NOW);
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.useRealTimers();
});

const flush = () => act(async () => { await Promise.resolve(); });
async function settle() {
  for (let i = 0; i < 6; i++) await flush();
}
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await settle();
}
const q = (selector: string) => host.querySelector<HTMLElement>(selector);
function m(selector: string): HTMLElement {
  const el = host.querySelector<HTMLElement>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
const all = (selector: string) => [...host.querySelectorAll<HTMLElement>(selector)];
const text = () => host.textContent;
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];
const today = (repo: DeskOwnerRepository, g: ManagedGym = owner, online = true) => <TodayPage gym={g} desk={repo} online={online} />;
const alertsPage = (repo: DeskOwnerRepository, g: ManagedGym = owner, online = true) => <AlertsPage gym={g} desk={repo} online={online} />;

describe('Today page', () => {
  it('shows the loading state first', async () => {
    const repo = fake({ reportToday: () => new Promise(() => undefined) });
    await mount(today(repo));
    expect(q('[aria-busy=true]')).not.toBeNull();
    expect((m('[data-testid=today-refresh]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('shows every section when there is data', async () => {
    const repo = fake();
    await mount(today(repo));
    expect(spies(repo).reportToday).toHaveBeenCalledWith(GYM_ID);
    expect(m('h1').textContent).toBe('Today');
    expect(m('[data-testid=today-sub]').textContent).toBe('Power Gym · December 13');
    expect(m('[data-testid=today-desk]').textContent).toBe('Front desk connected · 2 minutes ago');
    expect(m('[data-testid=today-asof]').textContent).toBe('As of the last sync · 2 minutes ago');
    expect(q('[data-testid=today-desk-link]')).toBeNull();
    expect(m('[data-testid=today-total]').textContent).toBe('7,450 EGP');
    const money = m('[data-testid=today-money]').textContent;
    expect(money).toContain('5,800 EGP');
    expect(money).toContain('1,650 EGP');
    expect(money).toContain('200 EGP');
    expect(m('[data-testid=today-out]').textContent).toMatch(/^[-−]320 EGP$/);
    expect(m('[data-testid=today-refunds]').textContent).toMatch(/^[-−]100 EGP$/);
    const methods = m('[data-testid=today-methods]').textContent;
    expect(methods).toContain('Cash 5,000 EGP');
    expect(methods).toContain('Card 2,450 EGP');
    expect(methods).not.toContain('Wallet');
    expect(m('[data-testid=kpi-checkins]').textContent).toContain('86');
    expect(m('[data-testid=kpi-checkins]').textContent).toContain('+12 vs yesterday');
    expect(m('[data-testid=kpi-subs]').textContent).toContain('3 renewals · 4 new');
    expect(m('[data-testid=kpi-expiring]').textContent).toContain('14');
    expect(m('[data-testid=kpi-debts]').textContent).toContain('2,300 EGP');
    expect(m('[data-testid=kpi-debts]').textContent).toContain('9 members');
    expect(m('[data-testid=today-cash-expected]').textContent).toBe('1,234 EGP');
    expect(m('[data-testid=today-cash-opened]').textContent).toContain('Sara');
    expect(all('.rep-bar')).toHaveLength(24);
    expect(m('.rep-bars').getAttribute('role')).toBe('img');
    expect(m('.rep-bars').getAttribute('aria-label')).toBe('Check-ins by hour. Busiest: 18:00 with 20.');
    const attention = m('[data-testid=today-attention]');
    expect(attention.textContent).toContain('Drawer is short');
    expect(attention.textContent).toContain('Sara');
    expect(attention.textContent).toContain('75 EGP');
    expect(attention.textContent).toContain('Discount over the limit');
    expect(attention.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/alerts`);
  });

  it('shows a lower check-in count with a minus', async () => {
    await mount(today(fake({ reportToday: () => Promise.resolve(ok(report({ checkIns: { ...report().checkIns, today: 58 } }))) })));
    expect(m('[data-testid=kpi-checkins]').textContent).toContain('−16 vs yesterday');
  });

  it('shows zeros, no desk, no shift, no bars and no attention', async () => {
    await mount(today(fake({ reportToday: () => Promise.resolve(ok(zeroReport)) })));
    expect(m('[data-testid=today-total]').textContent).toBe('0 EGP');
    expect(m('[data-testid=today-desk]').textContent).toContain('No front desk PC yet');
    expect(m('[data-testid=today-asof]').textContent).toBe('Nothing synced from the desk yet');
    expect(m('[data-testid=today-desk-link]').getAttribute('href')).toBe(`/g/${GYM_ID}/desk`);
    expect(m('[data-testid=today-methods]').textContent).toBe('—');
    expect(q('[data-testid=today-refunds]')).toBeNull();
    expect(m('[data-testid=today-money]').textContent).not.toContain('Debt payments');
    expect(m('[data-testid=kpi-checkins]').textContent).toContain('Same as yesterday');
    expect(m('[data-testid=today-cash-none]').textContent).toBe('No shift open');
    expect(all('.rep-bar')).toHaveLength(0);
    expect(m('[data-testid=today-hours-empty]').textContent).toBe('No check-ins yet today.');
    expect(q('[data-testid=today-attention]')).toBeNull();
  });

  it('a captain with reports gets no link to the Desk page', async () => {
    await mount(today(fake({ reportToday: () => Promise.resolve(ok(zeroReport)) }), captain));
    expect(m('[data-testid=today-desk]').textContent).toContain('No front desk PC yet');
    expect(q('[data-testid=today-desk-link]')).toBeNull();
  });

  it('a desk that never synced says so', async () => {
    await mount(today(fake({ reportToday: () => Promise.resolve(ok(report({ desk: { state: 'active', deviceName: 'PC', lastSeenAt: null } }))) })));
    expect(m('[data-testid=today-desk]').textContent).toBe('Front desk connected · never synced');
  });

  it('an error shows a retry that loads again', async () => {
    const reportToday = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(report()));
    const repo = fake({ reportToday });
    await mount(today(repo));
    expect(text()).toContain(en('state.errorTitle'));
    await click(m('button.btn.pri'));
    expect(q('[data-testid=today]')).not.toBeNull();
    expect(reportToday).toHaveBeenCalledTimes(2);
  });

  it('offline with no data shows the offline error', async () => {
    await mount(today(fake({ reportToday: () => Promise.resolve(failed({ kind: 'offline' })) }), owner, false));
    expect(text()).toContain(en('state.offline'));
  });

  it('says reports are not set up when the server has no report functions yet', async () => {
    const f: Failure = { kind: 'server', reason: 'not_deployed' };
    await mount(today(fake({ reportToday: () => Promise.resolve(failed(f)) })));
    expect(m('[data-testid=today-not-deployed]').textContent).toContain("Reports aren't set up yet");
  });

  it('refresh loads again, keeps the old numbers while loading and when it fails', async () => {
    let release: (r: Result<ReportToday>) => void = () => undefined;
    const reportToday = vi.fn().mockResolvedValueOnce(ok(report())).mockImplementationOnce(() => new Promise((resolve) => { release = resolve; })).mockResolvedValue(failed({ kind: 'server' }));
    await mount(today(fake({ reportToday })));
    await click(m('[data-testid=today-refresh]'));
    expect(m('[data-testid=today-total]').textContent).toBe('7,450 EGP');
    expect((m('[data-testid=today-refresh]') as HTMLButtonElement).disabled).toBe(true);
    await act(() => { release(ok(report({ moneyIn: { ...report().moneyIn, total: 800_000 } }))); });
    await settle();
    expect(m('[data-testid=today-total]').textContent).toBe('8,000 EGP');
    await click(m('[data-testid=today-refresh]'));
    expect(m('[data-testid=today-total]').textContent).toBe('8,000 EGP');
    expect(m('[role=status]').textContent).toContain(en('owt.errServer'));
  });

  it('offline disables refresh', async () => {
    await mount(today(fake(), owner, false));
    expect((m('[data-testid=today-refresh]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('reloads when the tab comes back, at most every 30 seconds', async () => {
    const repo = fake();
    await mount(today(repo));
    const visible = async () => {
      Object.defineProperty(document, 'visibilityState', { value: 'visible', configurable: true });
      await act(() => { document.dispatchEvent(new Event('visibilitychange')); });
      await settle();
    };
    await visible();
    expect(spies(repo).reportToday).toHaveBeenCalledTimes(1);
    await act(() => { vi.advanceTimersByTime(31_000); });
    await visible();
    expect(spies(repo).reportToday).toHaveBeenCalledTimes(2);
    await visible();
    expect(spies(repo).reportToday).toHaveBeenCalledTimes(2);
  });

  it('writes it in Arabic', async () => {
    await mount(today(fake()), 'ar');
    expect(m('h1').textContent).toBe('النهارده');
    expect(m('[data-testid=today-total]').textContent).toBe('7,450 ج.م');
    expect(m('[data-testid=today-attention]').textContent).toContain('الدرج ناقص');
  });
});

const summary = (over: Partial<WeeklySummary> = {}): WeeklySummary => ({
  weekStart: '2026-12-05', weekEnd: '2026-12-11', asOf: minutesAgo(3000), moneyIn: 4_000_000, prevMoneyIn: 3_200_000, changePct: 25, net: 3_300_000, newSubs: 6, renewals: 9, inactive: 11, flagged: 2, ...over,
});

describe('Today page: Last week', () => {
  it('shows the weekly summary with links to the week in Money and to the stopped-coming list', async () => {
    const repo = fake({ weeklySummary: () => Promise.resolve(ok(summary())) });
    await mount(today(repo));
    expect(spies(repo).weeklySummary).toHaveBeenCalledWith(GYM_ID);
    expect(m('[data-testid=today-lastweek] h2').textContent).toBe('Last week');
    expect(m('[data-testid=lastweek-range]').textContent).toBe('December 5 – December 11');
    expect(m('[data-testid=lastweek-money]').textContent).toBe('40,000 EGP');
    expect(m('[data-testid=lastweek-change]').textContent).toBe('+25% against the week before');
    expect(m('[data-testid=lastweek-net]').textContent).toContain('33,000 EGP');
    expect(m('[data-testid=lastweek-new]').textContent).toContain('6');
    expect(m('[data-testid=lastweek-renewals]').textContent).toContain('9');
    expect(m('[data-testid=lastweek-inactive]').textContent).toContain('11');
    expect(m('[data-testid=lastweek-flagged]').textContent).toContain('2');
    expect(m('[data-testid=lastweek-money-link]').getAttribute('href')).toBe(`/g/${GYM_ID}/money?from=2026-12-05&to=2026-12-11`);
    expect(m('[data-testid=lastweek-inactive-link]').getAttribute('href')).toBe(`/g/${GYM_ID}/followup?list=inactive`);
  });

  it('is hidden when there is no recent summary, or when loading it fails; the rest of the page stays', async () => {
    for (const weeklySummary of [() => Promise.resolve(ok(null)), () => Promise.resolve(failed({ kind: 'server' } satisfies Failure)), () => Promise.resolve(failed({ kind: 'offline' } satisfies Failure))]) {
      await mount(today(fake({ weeklySummary })));
      expect(q('[data-testid=today-lastweek]')).toBeNull();
      expect(q('[data-testid=today-total]')).not.toBeNull();
    }
  });

  it('says no change when the week before had no money in, shows a drop with its sign, and a negative net', async () => {
    await mount(today(fake({ weeklySummary: () => Promise.resolve(ok(summary({ changePct: null, prevMoneyIn: 0 }))) })));
    expect(m('[data-testid=lastweek-change]').textContent).toBe(en('owt.lw.noPrev'));
    await mount(today(fake({ weeklySummary: () => Promise.resolve(ok(summary({ changePct: -8, net: -150_000 }))) })));
    expect(m('[data-testid=lastweek-change]').textContent).toBe('-8% against the week before');
    expect(m('[data-testid=lastweek-net]').textContent).toMatch(/[-−]1,500 EGP/);
  });

  it('writes it in Arabic', async () => {
    await mount(today(fake({ weeklySummary: () => Promise.resolve(ok(summary())) })), 'ar');
    expect(m('[data-testid=today-lastweek] h2').textContent).toBe('الأسبوع اللي فات');
    expect(m('[data-testid=lastweek-money]').textContent).toBe('40,000 ج.م');
    expect(m('[data-testid=lastweek-inactive]').textContent).toContain('بطّلوا ييجوا');
  });

  it('shows no name, phone or id', async () => {
    await mount(today(fake({ weeklySummary: () => Promise.resolve(ok(summary())) })));
    expect(m('[data-testid=today-lastweek]').textContent).not.toMatch(/\d{9,}|@/);
  });
});

describe('Alerts page', () => {
  it('shows the weekly summary as an info row with its numbers', async () => {
    const weekly = alert(7, { kind: 'weekly_summary', staffName: null, amount: 4_000_000, refs: { week_start: '2026-12-05', change_pct: 25, new: 6, inactive: 11 }, seen: true });
    await mount(alertsPage(fake({ alerts: () => Promise.resolve(ok(page([weekly]))) })));
    await click(m('[data-testid=filter-all]'));
    const card = m('[data-testid=alert-card]');
    expect(card.dataset.kind).toBe('weekly_summary');
    expect(card.textContent).toContain('Weekly summary');
    expect(card.textContent).toContain('40,000 EGP · +25% · 6 new · 11 stopped coming');
    expect(card.querySelector('button')).toBeNull();
  });

  it('lists the unseen alerts newest first with the counts, and "All" shows the seen ones too', async () => {
    const items = [alert(5), alert(4, { kind: 'cash_difference', amount: -7_500, reason: 'closing' }), alert(3, { seen: true }), alert(2, { staffName: null, amount: null })];
    const repo = fake({ alerts: () => Promise.resolve(ok(page(items))) });
    await mount(alertsPage(repo));
    expect(spies(repo).alerts).toHaveBeenCalledWith(GYM_ID);
    expect(spies(repo).heldTxs).toHaveBeenCalledWith(GYM_ID);
    expect(m('h1').textContent).toBe('Alerts');
    expect(m('[data-testid=alerts-needs]').textContent).toBe('Needs a decision · 3');
    expect(all('[data-testid=alert-card]').map((c) => c.dataset.kind)).toEqual(['refund', 'cash_difference', 'refund']);
    const second = all('[data-testid=alert-card]')[1] as HTMLElement;
    expect(second.textContent).toContain('Drawer is short');
    expect(second.textContent).toContain('Sara · 75 EGP · closing');
    expect(all('[data-testid=alert-card].unseen')).toHaveLength(3);
    expect(m('[data-testid=filter-unseen]').getAttribute('aria-pressed')).toBe('true');
    await click(m('[data-testid=filter-all]'));
    expect(m('[data-testid=filter-all]').getAttribute('aria-pressed')).toBe('true');
    expect(all('[data-testid=alert-card]')).toHaveLength(4);
    expect(all('[data-testid=alert-card].unseen')).toHaveLength(3);
    expect(all('[data-testid=alert-card] time')[0]?.getAttribute('title')).toBeTruthy();
    expect(spies(repo).alerts).toHaveBeenCalledTimes(1);
  });

  it('loads more with the id the page said', async () => {
    const alerts = vi.fn().mockResolvedValueOnce(ok(page([alert(5), alert(4)], { next: 4, unseen: 4 }))).mockResolvedValueOnce(ok(page([alert(3), alert(2)], { next: null })));
    await mount(alertsPage(fake({ alerts })));
    await click(m('[data-testid=alerts-more]'));
    expect(alerts).toHaveBeenLastCalledWith(GYM_ID, 4);
    expect(all('[data-testid=alert-card]')).toHaveLength(4);
    expect(q('[data-testid=alerts-more]')).toBeNull();
  });

  it('a failed load more keeps the list and shows a notice', async () => {
    const alerts = vi.fn().mockResolvedValueOnce(ok(page([alert(5)], { next: 5 }))).mockResolvedValueOnce(failed({ kind: 'server' }));
    await mount(alertsPage(fake({ alerts })));
    await click(m('[data-testid=alerts-more]'));
    expect(all('[data-testid=alert-card]')).toHaveLength(1);
    expect(m('[role=status]').textContent).toContain(en('owa.errServer'));
    expect(q('[data-testid=alerts-more]')).not.toBeNull();
  });

  it('marks one alert seen and updates the card and the count', async () => {
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(5), alert(4)]))) });
    await mount(alertsPage(repo));
    await click(m('[data-testid=alert-seen]'));
    expect(spies(repo).markSeen).toHaveBeenCalledWith(GYM_ID, [5]);
    expect(all('[data-testid=alert-card]')).toHaveLength(1);
    expect(m('[data-testid=alerts-needs]').textContent).toBe('Needs a decision · 1');
  });

  it('a failed mark seen shows a notice and keeps the card unseen', async () => {
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(5)]))), markSeen: () => Promise.resolve(failed({ kind: 'server' })) });
    await mount(alertsPage(repo));
    await click(m('[data-testid=alert-seen]'));
    expect(all('[data-testid=alert-card].unseen')).toHaveLength(1);
    expect(m('[role=status]').textContent).toContain(en('owa.seenFailed'));
  });

  it('mark all seen sends the unseen loaded ids in chunks of the maximum', async () => {
    const many = Array.from({ length: MAX_SEEN_IDS + 5 }, (_, i) => alert(i + 1));
    const repo = fake({ alerts: () => Promise.resolve(ok(page(many))) });
    await mount(alertsPage(repo));
    await click(m('[data-testid=alerts-mark-all]'));
    const calls = spies(repo).markSeen.mock.calls as [string, number[]][];
    expect(calls.map((c) => c[1].length)).toEqual([MAX_SEEN_IDS, 5]);
    expect(q('[data-testid=alert-card]')).toBeNull();
    expect(m('[data-testid=alerts-empty]').textContent).toContain(en('owa.emptyUnseenTitle'));
    expect((m('[data-testid=alerts-mark-all]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('a failed mark all stops, keeps what was not done and shows a notice', async () => {
    const many = Array.from({ length: MAX_SEEN_IDS + 5 }, (_, i) => alert(i + 1));
    const markSeen = vi.fn().mockResolvedValueOnce(ok(MAX_SEEN_IDS)).mockResolvedValueOnce(failed({ kind: 'server' }));
    await mount(alertsPage(fake({ alerts: () => Promise.resolve(ok(page(many))), markSeen })));
    await click(m('[data-testid=alerts-mark-all]'));
    expect(all('[data-testid=alert-card]')).toHaveLength(5);
    expect(m('[role=status]').textContent).toContain(en('owa.markAllFailed'));
  });

  it('empty states depend on the filter', async () => {
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(3, { seen: true })]))) });
    await mount(alertsPage(repo));
    expect(m('[data-testid=alerts-empty]').textContent).toContain('All caught up');
    await click(m('[data-testid=filter-all]'));
    expect(q('[data-testid=alerts-empty]')).toBeNull();
    await mount(alertsPage(fake()));
    await click(m('[data-testid=filter-all]'));
    expect(m('[data-testid=alerts-empty]').textContent).toContain('No alerts');
  });

  it('error shows a retry; not deployed has its own text', async () => {
    const alerts = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(page([alert(1)])));
    await mount(alertsPage(fake({ alerts })));
    expect(text()).toContain(en('state.errorTitle'));
    await click(m('button.btn.pri'));
    expect(q('[data-testid=alert-card]')).not.toBeNull();
    await mount(alertsPage(fake({ alerts: () => Promise.resolve(failed({ kind: 'server', reason: 'not_deployed' })) })));
    expect(m('[data-testid=alerts-not-deployed]').textContent).toContain("Alerts aren't set up yet");
  });

  it('offline disables the buttons', async () => {
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(1)], { next: 1 }))), heldTxs: () => Promise.resolve(ok([held('tx1')])) });
    await mount(alertsPage(repo, owner, false));
    for (const id of ['alert-seen', 'alerts-mark-all', 'alerts-more', 'held-add', 'held-reject']) {
      expect((m(`[data-testid=${id}]`) as HTMLButtonElement).disabled, id).toBe(true);
    }
  });

  it('renders hostile server text as plain text', async () => {
    const markup = '<img src=x onerror=alert(1)>';
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(1, { staffName: '\u202Eabc', reason: markup })]))) });
    await mount(alertsPage(repo));
    expect(q('img')).toBeNull();
    expect(m('[data-testid=alert-card]').textContent).toContain(markup);
    expect(m('[data-testid=alert-card] bdi')).not.toBeNull();
  });

  it('never shows the ids in refs', async () => {
    const repo = fake({ alerts: () => Promise.resolve(ok(page([alert(1, { refs: { tx_id: 'SECRET-TX-ID', seq: 1834 } })]))) });
    await mount(alertsPage(repo));
    expect(text()).not.toContain('SECRET-TX-ID');
    expect(text()).not.toContain('1834');
  });
});

describe('Alerts page: records from the old PC', () => {
  const txs = [held('tx3', { ops: 2, tables: { sales: 2 }, paymentTotal: 10_000 }), held('tx1'), held('tx2', { tables: { subscriptions: 2, expenses: 1, widgets: 1 } })];
  const withHeld = (over: Partial<Record<keyof Fake, (...args: never[]) => unknown>> = {}) => fake({ heldTxs: () => Promise.resolve(ok(txs)), alerts: () => Promise.resolve(ok(page([alert(1)]))), ...over });

  it('a captain never asks for held records and sees no card', async () => {
    const repo = withHeld();
    await mount(alertsPage(repo, captain));
    expect(spies(repo).heldTxs).not.toHaveBeenCalled();
    expect(q('[data-testid=held]')).toBeNull();
    expect(m('[data-testid=alerts-needs]').textContent).toBe('Needs a decision · 1');
  });

  it('the owner sees one card per PC with the count, the amount, the tables and the time range', async () => {
    await mount(alertsPage(withHeld()));
    expect(all('[data-testid=held-group]')).toHaveLength(1);
    expect(m('[data-testid=held-summary]').textContent).toBe('10 records made after the desk moved · 1,100 EGP');
    const tables = m('[data-testid=held-tables]').textContent;
    expect(tables).toContain('5 subscriptions');
    expect(tables).toContain('3 sales');
    expect(tables).toContain('1 expenses');
    expect(tables).toContain('1 other');
    expect(tables).toContain('Office laptop');
    expect(tables).toContain('between');
    expect(m('[data-testid=alerts-needs]').textContent).toBe('Needs a decision · 2');
  });

  it('groups by PC name', async () => {
    const two = [held('tx1'), held('tx2', { deviceName: 'Back office' })];
    await mount(alertsPage(withHeld({ heldTxs: () => Promise.resolve(ok(two)) })));
    expect(all('[data-testid=held-group]')).toHaveLength(2);
  });

  it('accept all: asks first, then decides each batch oldest first and reloads', async () => {
    const order: string[] = [];
    const decideHeld = vi.fn((id: string) => { order.push(id); return Promise.resolve(ok<HeldDecision>('applied')); });
    const heldTxs = vi.fn().mockResolvedValueOnce(ok(txs)).mockResolvedValue(ok([]));
    const repo = withHeld({ decideHeld, heldTxs });
    await mount(alertsPage(repo));
    await click(m('[data-testid=held-add]'));
    expect(m('[role=dialog]').textContent).toContain('Add 10 records worth 1,100 EGP');
    expect(decideHeld).not.toHaveBeenCalled();
    await click(m('[data-testid=held-confirm]'));
    expect(order).toEqual(['tx1', 'tx2', 'tx3']);
    expect(decideHeld).toHaveBeenCalledWith('tx1', true);
    expect(q('[role=dialog]')).toBeNull();
    expect(m('[role=status]').textContent).toContain('Added 10 records.');
    expect(q('[data-testid=held]')).toBeNull();
    expect(spies(repo).alerts).toHaveBeenCalledTimes(2);
    expect(heldTxs).toHaveBeenCalledTimes(2);
  });

  it('reject all sends accept = false', async () => {
    const repo = withHeld();
    await mount(alertsPage(repo));
    await click(m('[data-testid=held-reject]'));
    expect(m('[role=dialog]').textContent).toContain('Throw away 10 records worth 1,100 EGP');
    await click(m('[data-testid=held-confirm]'));
    expect(spies(repo).decideHeld).toHaveBeenCalledTimes(3);
    for (const call of spies(repo).decideHeld.mock.calls) expect(call[1]).toBe(false);
    expect(m('[role=status]').textContent).toContain('Rejected 10 records.');
  });

  it('cancel changes nothing', async () => {
    const repo = withHeld();
    await mount(alertsPage(repo));
    await click(m('[data-testid=held-add]'));
    await click(m('[role=dialog] button'));
    expect(q('[role=dialog]')).toBeNull();
    expect(spies(repo).decideHeld).not.toHaveBeenCalled();
  });

  it('shows the progress and disables the buttons while it runs', async () => {
    const gates: (() => void)[] = [];
    const decideHeld = vi.fn(() => new Promise<Result<HeldDecision>>((resolve) => { gates.push(() => { resolve(ok('applied')); }); }));
    await mount(alertsPage(withHeld({ decideHeld })));
    await click(m('[data-testid=held-add]'));
    await click(m('[data-testid=held-confirm]'));
    expect(m('[data-testid=held-progress]').textContent).toBe('0 / 3');
    expect((m('[data-testid=held-add]') as HTMLButtonElement).disabled).toBe(true);
    expect((m('[data-testid=held-reject]') as HTMLButtonElement).disabled).toBe(true);
    await act(() => { gates[0]?.(); });
    await settle();
    expect(m('[data-testid=held-progress]').textContent).toBe('1 / 3');
    for (let i = 1; i < 3; i++) {
      await act(() => { gates[i]?.(); });
      await settle();
    }
  });

  it('a failure part-way stops, reloads and says how many were done', async () => {
    const decideHeld = vi.fn().mockResolvedValueOnce(ok('applied')).mockResolvedValueOnce(failed({ kind: 'server' }));
    const repo = withHeld({ decideHeld });
    await mount(alertsPage(repo));
    await click(m('[data-testid=held-add]'));
    await click(m('[data-testid=held-confirm]'));
    expect(decideHeld).toHaveBeenCalledTimes(2);
    expect(m('[role=status]').textContent).toContain('Stopped after 1 of 3 batches');
    expect(m('[role=status]').textContent).toContain(en('owa.errServer'));
    expect(spies(repo).heldTxs).toHaveBeenCalledTimes(2);
    expect(spies(repo).alerts).toHaveBeenCalledTimes(2);
    expect((m('[data-testid=held-add]') as HTMLButtonElement).disabled).toBe(false);
  });

  it('Review on a late_ops alert focuses the held card', async () => {
    const repo = withHeld({ alerts: () => Promise.resolve(ok(page([alert(1, { kind: 'late_ops', staffName: null, amount: null })]))) });
    const scroll = vi.fn();
    Element.prototype.scrollIntoView = scroll;
    await mount(alertsPage(repo));
    await click(m('[data-testid=alert-review]'));
    expect(document.activeElement).toBe(m('[data-testid=held]'));
    expect(scroll).toHaveBeenCalled();
  });

  it('a captain gets no Review button', async () => {
    const repo = withHeld({ alerts: () => Promise.resolve(ok(page([alert(1, { kind: 'late_ops' })]))) });
    await mount(alertsPage(repo, captain));
    expect(q('[data-testid=alert-review]')).toBeNull();
  });

  it('writes the card in Arabic', async () => {
    await mount(alertsPage(withHeld()), 'ar');
    expect(m('h1').textContent).toBe('التنبيهات');
    expect(m('[data-testid=held-add]').textContent).toBe('ضيفهم');
    expect(m('[data-testid=held-reject]').textContent).toBe('ارفضهم');
    expect(m('[data-testid=held-summary]').textContent).toContain('10 عملية اتعملت بعد ما نقلت الريسبشن');
  });
});
