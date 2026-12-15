import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { PageEnv } from '../src/desk/pageEnv';
import { ReportsPage } from '../src/desk/ReportsPage';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { recordExpense } from '../src/desksync/expenses';
import { addMember, click, ctxFor, fill, makeRig, mount, OWNER, q, root, settle, show, unmount, ANA, type Rig } from './deskHarness';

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

const owner: StaffRow = { id: OWNER, name: 'Owner', role: 'owner', permissions: [...PERMISSIONS], active: true };
const ana: StaffRow = { id: ANA, name: 'Ana', role: 'staff', permissions: ['reports'], active: true };

function page(rig: Rig, staff: StaffRow) {
  const env: PageEnv = {
    deps: rig.deps,
    ctx: ctxFor(rig),
    staff,
    readOnly: false,
    requestOwner: () => Promise.resolve(false),
    refresh: '0',
    changed: () => undefined,
    notify: () => undefined,
    openMember: () => undefined,
    sell: () => undefined,
    openSettings: () => undefined,
    newMember: () => undefined,
    editMember: () => undefined,
    gymName: 'Iron Gym',
    remindUnlocked: false,
  };
  return <ReportsPage env={env} />;
}

const byId = (id: string): HTMLElement => q(`[data-testid="${id}"]`);
const has = (id: string): boolean => root().querySelector(`[data-testid="${id}"]`) !== null;

async function gym(): Promise<Rig> {
  const rig = await makeRig();
  await addMember(rig, 'Sara Ali', { start: 0, days: 30, pay: 50_000, pkg: 'Monthly' });
  await recordExpense(ctxFor(rig), { staff: owner }, { category: 'rent', amount: 20_000, fromDrawer: false });
  return rig;
}

describe('Reports on the desk', () => {
  it('shows this month for the owner: totals, the day table, categories, and no export or synced-ago line', async () => {
    const rig = await gym();
    await show(page(rig, owner));
    expect(q('h1').textContent).toBe('Money');
    expect(byId('money-in').textContent).toContain('500');
    expect(byId('money-out').textContent).toContain('200');
    expect(byId('money-net').textContent).toContain('300');
    expect(byId('subs-count').textContent).toBe('1');
    expect(has('money-table')).toBe(true);
    expect(has('money-cats')).toBe(true);
    expect(has('money-csv')).toBe(false);
    expect(has('money-asof')).toBe(false);
    expect(root().textContent).toContain('Iron Gym');
  });

  it('gives staff with reports the captain shape: no categories', async () => {
    const rig = await gym();
    await show(page(rig, ana));
    expect(byId('money-in').textContent).toContain('500');
    expect(has('money-cats')).toBe(false);
    expect(has('money-csv')).toBe(false);
  });

  it('switches presets from the local data, and an empty range says so', async () => {
    const rig = await gym();
    await show(page(rig, owner));
    await click(byId('preset-last_month'));
    await settle();
    expect(has('money-empty')).toBe(true);
    await click(byId('preset-today'));
    await settle();
    expect(byId('money-in').textContent).toContain('500');
    expect(byId('preset-today').getAttribute('aria-pressed')).toBe('true');
  });

  it('checks a custom range like the web page', async () => {
    const rig = await gym();
    await show(page(rig, owner));
    await click(byId('preset-custom'));
    await fill(q<HTMLInputElement>('[data-testid="custom-to"]'), '2099-01-01');
    await click(byId('custom-apply'));
    expect(byId('custom-error').textContent.length).toBeGreaterThan(0);
    await fill(q<HTMLInputElement>('[data-testid="custom-to"]'), '2026-12-09');
    await fill(q<HTMLInputElement>('[data-testid="custom-from"]'), '2026-12-09');
    await click(byId('custom-apply'));
    await settle();
    expect(has('custom-error')).toBe(false);
  });

  it('works offline and in Arabic', async () => {
    const rig = await gym();
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    await show(page(rig, owner), 'ar');
    expect(q('h1').textContent).toBe('الفلوس');
    expect(byId('money-in').textContent).toContain('500');
    expect(byId('money-refresh').hasAttribute('disabled')).toBe(false);
  });

  it('shows the desk error state with a retry when the read fails', async () => {
    const rig = await gym();
    const read = vi.spyOn(rig.store, 'read').mockRejectedValue(new Error('boom'));
    await show(page(rig, owner));
    expect(root().textContent).toContain('Try again');
    read.mockRestore();
    await click(Array.from(root().querySelectorAll<HTMLButtonElement>('button')).find((b) => /Try again/.test(b.textContent)) ?? q('button'));
    await settle();
    expect(byId('money-in').textContent).toContain('500');
  });
});
