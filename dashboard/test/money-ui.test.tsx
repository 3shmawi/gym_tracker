import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import { MoneyPage } from '../src/desk-owner/MoneyPage';
import type { DeskOwnerRepository, ReportRange } from '../src/desk-owner/api';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import { emptyRange, range } from './moneyFixtures';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-13T10:00:00Z'); // a Sunday: this week starts on Saturday 2026-12-12
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const captain: ManagedGym = { ...owner, role: 'captain', permissions: new Set(['desk_reports' as const]) };

type Call = [string, string, string, { from: string; to: string } | null | undefined];
function fake(answer: (call: Call) => ReturnType<DeskOwnerRepository['reportRange']> = () => Promise.resolve(ok(range()))) {
  const reportRange = vi.fn((...args: Call) => answer(args));
  return { reportRange, repo: { reportRange } as unknown as DeskOwnerRepository };
}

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
  vi.restoreAllMocks();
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
const q = (s: string) => host.querySelector<HTMLElement>(s);
function m(s: string): HTMLElement {
  const el = host.querySelector<HTMLElement>(s);
  if (!el) throw new Error(`missing ${s}`);
  return el;
}
const all = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
async function type(el: HTMLElement, value: string) {
  await act(() => {
    (el as HTMLInputElement).value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
const page = (repo: DeskOwnerRepository, g: ManagedGym = owner, online = true, from?: string, to?: string) => <MoneyPage gym={g} desk={repo} online={online} from={from} to={to} />;
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];

describe('Money page', () => {
  it('shows the loading state first', async () => {
    const { repo } = fake(() => new Promise(() => undefined));
    await mount(page(repo));
    expect(q('[aria-busy=true]')).not.toBeNull();
    expect((m('[data-testid=money-refresh]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('asks for this month and its previous calendar month by default', async () => {
    const { repo, reportRange } = fake();
    await mount(page(repo));
    expect(reportRange).toHaveBeenCalledWith(GYM_ID, '2026-12-01', '2026-12-13', { from: '2026-11-01', to: '2026-11-13' });
    expect(m('[data-testid=preset-this_month]').getAttribute('aria-pressed')).toBe('true');
    expect(m('h1').textContent).toBe('Money');
  });

  it('moves a preset to the gym\'s date when the gym is already a day ahead', async () => {
    // 12:00 UTC on 13 December is 02:00 on 14 December at UTC+14.
    vi.setSystemTime(new Date('2026-12-13T12:00:00Z'));
    const { repo, reportRange } = fake(() => Promise.resolve(ok(range({ time_zone: 'Pacific/Kiritimati' }))));
    await mount(page(repo));
    expect(reportRange).toHaveBeenLastCalledWith(GYM_ID, '2026-12-01', '2026-12-14', { from: '2026-11-01', to: '2026-11-14' });
    expect(m('[data-testid=preset-this_month]').getAttribute('aria-pressed')).toBe('true');
  });

  it('shows the money card, the chart, the day table and every section', async () => {
    const { repo } = fake();
    await mount(page(repo));
    expect(m('[data-testid=money-net]').textContent).toMatch(/^[-−]1,008 EGP$/);
    expect(m('[data-testid=money-in]').textContent).toContain('1,057 EGP');
    expect(m('[data-testid=money-refunds]').textContent).toMatch(/[-−]100 EGP/);
    expect(m('[data-testid=money-out]').textContent).toMatch(/[-−]1,965 EGP/);
    expect(m('[data-testid=money-stock]').textContent).toMatch(/[-−]400 EGP/);
    expect(m('[data-testid=money-methods]').textContent).toContain('Cash 870 EGP');
    expect(m('[data-testid=money-compare]').textContent).toContain('Compared with');
    expect(m('[data-testid=money-net-change]').textContent).toMatch(/186%.* vs /);
    expect(m('[data-testid=money-chart]').getAttribute('role')).toBe('img');
    expect(m('[data-testid=money-chart]').getAttribute('dir')).toBe('ltr');
    expect(m('[data-testid=money-chart]').getAttribute('aria-label')).toMatch(/^Best day: .*300 EGP$/);
    expect(all('[data-testid=money-chart] .rng-grp')).toHaveLength(30);
    expect(all('[data-testid=money-table] tbody tr')).toHaveLength(30);
    expect(all('[data-testid=money-table] th[scope=col]')).toHaveLength(5);
    expect(m('[data-testid=money-table-total]').textContent).toContain('Total');
    expect(m('[data-testid=money-cats]').textContent).toContain('1,250 EGP');
    expect(m('[data-testid=money-cats]').textContent).toContain('Stock purchase');
    expect(m('[data-testid=money-cats]').textContent).toContain('salary Ahmed');
    expect(m('[data-testid=subs-count]').textContent).toBe('5');
    expect(m('[data-testid=subs-new]').textContent).toBe('4');
    expect(m('[data-testid=subs-renewals]').textContent).toBe('1');
    expect(m('[data-testid=money-packages]').textContent).toContain('Monthly');
    expect(m('[data-testid=money-products]').textContent).toContain('Protein bar');
    expect(all('[data-testid=money-sessions-table] tbody tr')).toHaveLength(2);
    expect(m('[data-testid=money-sessions-table]').textContent).toContain('⚑');
    expect(all('[data-testid=session-note]').map((n) => n.textContent)).toContain('forgot to close');
  });

  it('shows hostile server text as text only, never as markup', async () => {
    const evil = '<img src=x onerror=alert(1)>\u202e=HYPERLINK("http://evil")';
    const { repo } = fake(() =>
      Promise.resolve(
        ok(
          range({
            money_out: { total: 1, stock_purchases: 0, by_category: [{ category: evil, amount: 100 }] },
            subscriptions: { count: 1, new: 1, renewals: 0, value: 1, by_package: [{ package: evil, count: 1, value: 1 }] },
            products: [{ name: evil, qty: 1, revenue: 1 }],
            cash_sessions: [{ opened_at: '2026-11-05T06:00:00+00:00', closed_at: '2026-11-05T18:00:00+00:00', business_date: '2026-11-05', staff_name: evil, expected: 1, counted: 1, difference: 0, flagged: false, note: evil }],
          }),
        ),
      ),
    );
    await mount(page(repo));
    expect(host.querySelector('img')).toBeNull();
    expect(host.querySelector('script')).toBeNull();
    expect(m('[data-testid=money-cats]').textContent).toContain('<img src=x');
    expect(m('[data-testid=money-products]').textContent).toContain('<img src=x');
    expect(m('[data-testid=money-packages]').textContent).toContain('<img src=x');
    expect(m('[data-testid=money-sessions]').textContent).toContain('<img src=x');
    expect(all('bdi').length).toBeGreaterThan(3);
  });

  it('shows the empty state for a period with no money', async () => {
    const { repo } = fake(() => Promise.resolve(ok(emptyRange())));
    await mount(page(repo));
    expect(m('[data-testid=money-empty]').textContent).toContain(en('rng.emptyTitle'));
    expect(q('[data-testid=money-net]')).toBeNull();
  });

  it('shows an error with a retry that asks again', async () => {
    const answers = [failed({ kind: 'server' }), ok(range())] as const;
    let n = 0;
    const { repo, reportRange } = fake(() => Promise.resolve(answers[Math.min(n++, 1)] as ReturnType<typeof ok<ReportRange>>));
    await mount(page(repo));
    expect(q('[data-testid=money-net]')).toBeNull();
    await click(m('.state .btn.pri'));
    expect(reportRange).toHaveBeenCalledTimes(2);
    expect(q('[data-testid=money-net]')).not.toBeNull();
  });

  it('says so when the server does not have the report yet', async () => {
    const { repo } = fake(() => Promise.resolve(failed({ kind: 'server', reason: 'not_deployed' })));
    await mount(page(repo));
    expect(m('[data-testid=money-not-deployed]').textContent).toContain(en('owt.notDeployedTitle'));
  });

  it('keeps the last report and disables refresh when offline', async () => {
    const { repo } = fake();
    await mount(page(repo, owner, false));
    expect(q('[data-testid=money-net]')).not.toBeNull();
    expect((m('[data-testid=money-refresh]') as HTMLButtonElement).disabled).toBe(true);
  });

  it('keeps the numbers when a refresh fails, and says so', async () => {
    const answers = [ok(range()), failed({ kind: 'offline' as const })];
    let n = 0;
    const { repo } = fake(() => Promise.resolve(answers[Math.min(n++, 1)] as ReturnType<typeof ok<ReportRange>>));
    await mount(page(repo));
    await click(m('[data-testid=money-refresh]'));
    expect(q('[data-testid=money-net]')).not.toBeNull();
    expect(m('.banner.err').textContent).toContain(en('owt.errOffline'));
  });

  it('switches presets, asks the right ranges, and answers from memory the second time', async () => {
    const { repo, reportRange } = fake();
    await mount(page(repo));
    await click(m('[data-testid=preset-today]'));
    expect(reportRange).toHaveBeenLastCalledWith(GYM_ID, '2026-12-13', '2026-12-13', { from: '2026-12-12', to: '2026-12-12' });
    await click(m('[data-testid=preset-this_week]'));
    expect(reportRange).toHaveBeenLastCalledWith(GYM_ID, '2026-12-12', '2026-12-13', { from: '2026-12-05', to: '2026-12-06' });
    await click(m('[data-testid=preset-last_month]'));
    expect(reportRange).toHaveBeenLastCalledWith(GYM_ID, '2026-11-01', '2026-11-30', { from: '2026-10-01', to: '2026-10-31' });
    expect(m('[data-testid=preset-last_month]').getAttribute('aria-pressed')).toBe('true');
    expect(window.location.search).toBe('?from=2026-11-01&to=2026-11-30');
    const calls = reportRange.mock.calls.length;
    await click(m('[data-testid=preset-today]'));
    expect(reportRange).toHaveBeenCalledTimes(calls); // cached
    await click(m('[data-testid=money-refresh]'));
    expect(reportRange).toHaveBeenCalledTimes(calls + 1); // refresh drops the memory
  });

  it('drops the memory on a forbidden answer', async () => {
    const answers = [ok(range()), failed({ kind: 'forbidden' as const }), ok(range())];
    let n = 0;
    const { repo, reportRange } = fake(() => Promise.resolve(answers[Math.min(n++, 2)] as ReturnType<typeof ok<ReportRange>>));
    await mount(page(repo));
    await click(m('[data-testid=preset-today]'));
    expect(q('[data-testid=money-net]')).toBeNull();
    await click(m('[data-testid=preset-this_month]'));
    expect(reportRange).toHaveBeenCalledTimes(3); // not served from memory
  });

  it('follows a range in the address, and falls back to this month for a bad one', async () => {
    const a = fake();
    await mount(page(a.repo, owner, true, '2026-11-02', '2026-11-20'));
    expect(a.reportRange).toHaveBeenCalledWith(GYM_ID, '2026-11-02', '2026-11-20', { from: '2026-10-14', to: '2026-11-01' });
    expect(m('[data-testid=preset-custom]').getAttribute('aria-pressed')).toBe('true');
    const b = fake();
    await mount(page(b.repo, owner, true, '2025-01-01', '2026-12-01'));
    expect(b.reportRange).toHaveBeenCalledWith(GYM_ID, '2026-12-01', '2026-12-13', expect.anything());
  });

  it('takes a custom range and refuses a bad one with a message', async () => {
    const { repo, reportRange } = fake();
    await mount(page(repo));
    await click(m('[data-testid=preset-custom]'));
    const calls = reportRange.mock.calls.length;
    await type(m('[data-testid=custom-from]'), '2026-12-10');
    await type(m('[data-testid=custom-to]'), '2026-12-01');
    await click(m('[data-testid=custom-apply]'));
    expect(m('[data-testid=custom-error]').textContent).toBe(en('rng.err.order'));
    await type(m('[data-testid=custom-from]'), '2025-01-01');
    await type(m('[data-testid=custom-to]'), '2026-12-01');
    await click(m('[data-testid=custom-apply]'));
    expect(m('[data-testid=custom-error]').textContent).toBe(en('rng.err.tooLong'));
    await type(m('[data-testid=custom-from]'), '');
    await click(m('[data-testid=custom-apply]'));
    expect(m('[data-testid=custom-error]').textContent).toBe(en('rng.err.incomplete'));
    await type(m('[data-testid=custom-from]'), '2026-12-01');
    await type(m('[data-testid=custom-to]'), '2026-12-20');
    await click(m('[data-testid=custom-apply]'));
    expect(m('[data-testid=custom-error]').textContent).toBe(en('rng.err.future'));
    expect(reportRange).toHaveBeenCalledTimes(calls);
    await type(m('[data-testid=custom-from]'), '2026-12-02');
    await type(m('[data-testid=custom-to]'), '2026-12-09');
    await click(m('[data-testid=custom-apply]'));
    expect(reportRange).toHaveBeenLastCalledWith(GYM_ID, '2026-12-02', '2026-12-09', { from: '2026-11-24', to: '2026-12-01' });
    expect(q('[data-testid=money-custom]')).toBeNull();
  });

  it('shows only the money in when the previous period is empty, no change at all', async () => {
    const { repo } = fake(() => Promise.resolve(ok(range({ previous: { from: '2026-10-01', to: '2026-10-31', money_in: 0, refunds: 0, money_out: 0, net: 0, subscriptions: 0 } }))));
    await mount(page(repo));
    expect(all('.rng-delta')).toHaveLength(0);
  });

  it('puts the change of money out the other way round', async () => {
    const { repo } = fake(() => Promise.resolve(ok(range({ previous: { from: '2026-10-01', to: '2026-10-31', money_in: 100_000, refunds: 1_000, money_out: 100_000, net: -35_300, subscriptions: 2 } }))));
    await mount(page(repo));
    const out = m('[data-testid=money-out] .rng-delta');
    expect(out.getAttribute('data-direction')).toBe('up');
    expect(out.classList.contains('bad')).toBe(true);
    expect(m('[data-testid=money-in] .rng-delta').classList.contains('good')).toBe(true);
  });

  it('draws weekly bars over 62 days', async () => {
    const days = Array.from({ length: 90 }, (_, i) => ({ date: new Date(Date.UTC(2026, 8, 1 + i)).toISOString().slice(0, 10), in: 100, refunds: 0, out: 10, net: 90 }));
    const { repo } = fake(() => Promise.resolve(ok(range({ from: '2026-09-01', to: '2026-11-29', days }))));
    await mount(page(repo));
    expect(all('[data-testid=money-chart] .rng-grp').length).toBeLessThan(20);
    expect(m('[data-testid=money-chart]').getAttribute('aria-label')).toMatch(/^Best week/);
    expect(m('#rng-chart').textContent).toBe(en('rng.chartWeeks'));
  });
});

describe('owner and captain', () => {
  it('gives the owner the categories, the notes and the export menu', async () => {
    const { repo } = fake();
    await mount(page(repo));
    expect(q('[data-testid=money-cats]')).not.toBeNull();
    expect(q('[data-testid=session-note]')).not.toBeNull();
    expect(q('[data-testid=money-csv]')).not.toBeNull();
  });

  it('gives a captain with desk_reports no categories, no notes and no export button', async () => {
    const { repo } = fake(() => Promise.resolve(ok(range({}, false))));
    await mount(page(repo, captain));
    expect(q('[data-testid=money-net]')).not.toBeNull();
    expect(q('[data-testid=money-cats]')).toBeNull();
    expect(q('[data-testid=session-note]')).toBeNull();
    expect(q('[data-testid=money-csv]')).toBeNull();
    expect(host.textContent).not.toContain('forgot to close');
    expect(m('[data-testid=money-sessions-table]').textContent).toContain('Sara');
  });

  it('never shows a note to a captain even if a reply carried one', async () => {
    const { repo } = fake();
    await mount(page(repo, captain));
    expect(q('[data-testid=session-note]')).toBeNull();
  });
});

describe('CSV export', () => {
  it('downloads one file per table, named by table and range', async () => {
    const created: string[] = [];
    let blob: Blob | undefined;
    URL.createObjectURL = vi.fn((b: Blob | MediaSource) => {
      blob = b as Blob;
      created.push('blob:x');
      return 'blob:x';
    });
    URL.revokeObjectURL = vi.fn();
    const names: string[] = [];
    vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (this: HTMLAnchorElement) {
      names.push(this.download);
    });
    const { repo } = fake();
    await mount(page(repo));
    expect(q('#rng-csv-menu')).toBeNull();
    await click(m('[data-testid=money-csv]'));
    expect(m('[data-testid=money-csv]').getAttribute('aria-expanded')).toBe('true');
    expect(all('#rng-csv-menu button')).toHaveLength(5);
    await click(m('[data-testid=csv-days]'));
    await click(m('[data-testid=money-csv]'));
    await click(m('[data-testid=csv-sessions]'));
    expect(names).toEqual(['azm-money-days-2026-11-01-2026-11-30.csv', 'azm-money-sessions-2026-11-01-2026-11-30.csv']);
    expect(created).toHaveLength(2);
    expect(blob?.type).toContain('text/csv');
    expect(q('#rng-csv-menu')).toBeNull();
  });
});

describe('Arabic', () => {
  it('shows the page in Arabic with right-to-left friendly numbers', async () => {
    const { repo } = fake();
    await mount(page(repo), 'ar');
    expect(m('h1').textContent).toBe(messageTables.ar['rng.title']);
    expect(m('[data-testid=preset-today]').textContent).toBe(messageTables.ar['rng.p.today']);
    expect(host.textContent).not.toMatch(/[٠-٩]/);
    expect(m('[data-testid=money-chart]').getAttribute('dir')).toBe('ltr');
  });
});
