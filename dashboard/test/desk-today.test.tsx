import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DeskApp } from '../src/desk/DeskApp';
import { TodayView } from '../src/desk/TodayView';
import { checkInCustomer } from '../src/desksync/checkin';
import { I18nContext, makeI18n } from '../src/i18n';
import { addMember, button, click, ctxFor, makeRig, mount, OWNER, OWNER_PIN, press, q, root, show, signIn, text, unmount, type Rig } from './deskHarness';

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

const actor = { staff: { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true } };

async function boot(rig: Rig, lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn('Owner', OWNER_PIN);
}

const kpi = (label: string): string => {
  const tile = Array.from(root().querySelectorAll('.dk-kpi')).find((t) => t.querySelector('.k')?.textContent === label);
  return tile?.querySelector('.v')?.textContent ?? 'missing';
};

describe('Today', () => {
  it('has an empty state with the new-member button before the first member', async () => {
    const rig = await makeRig();
    await boot(rig);
    expect(q('h1').textContent).toBe('Today');
    expect(q('.state h2').textContent).toBe('Add your first member');
    expect(root().querySelector('.dk-kpis')).toBeNull();
    await click(button(/New member/));
    expect(q('[role=dialog] h2').textContent).toBe('New member');
  });

  it('shows the live numbers, the last check-ins and the subscriptions card; income, packages and alerts are not drawn', async () => {
    const rig = await makeRig();
    const members = [
      await addMember(rig, 'Ahmed Fresh', { start: 0 }),
      await addMember(rig, 'Soon Sara', { start: -25, days: 30 }),
      await addMember(rig, 'Old Omar', { start: -20, days: 10 }),
    ];
    await addMember(rig, 'Nobody Nour');
    for (const m of members) await checkInCustomer(ctxFor(rig), actor, m.id);
    await boot(rig);
    expect(q('.dk-lead').textContent).toBe('2 checked in so far');
    expect(kpi('Check-ins')).toBe('2');
    expect(kpi('Active subscriptions')).toBe('2');
    expect(kpi('Ending this week')).toBe('1');
    const recent = q('.dk-rows').textContent;
    expect(recent).toContain('Ahmed Fresh');
    expect(recent).toContain('Refused · ended');
    expect(q('.dk-donut svg').getAttribute('aria-label')).toBe('3 subscriptions: 2 active, 0 frozen, 1 ended, 0 out of sessions');
    expect(q('.dk-legend').textContent).toContain('Active2');
    const page = q('main').textContent;
    for (const hidden of ['Income', 'Cash', 'Alerts', 'WhatsApp']) expect(page).not.toContain(hidden);
    expect(root().querySelector('[style]')).toBeNull();
  });

  it('lists only the last 8 check-ins', async () => {
    const rig = await makeRig();
    for (let i = 1; i <= 10; i += 1) {
      const m = await addMember(rig, `Member ${i}`, { start: 0 });
      await checkInCustomer(ctxFor(rig), actor, m.id);
    }
    await boot(rig);
    expect(root().querySelectorAll('.dk-rows li')).toHaveLength(8);
    expect(kpi('Check-ins')).toBe('10');
  });

  it('"All check-ins" and the check-in button open Check-in; F2 from here too', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Sara', { start: 0 });
    await boot(rig);
    await click(button(/All check-ins/));
    expect(q('h1').textContent).toBe('Check-in');
    await click(button('Today'));
    await click(button(/^Check in/));
    expect(q('h1').textContent).toBe('Check-in');
    await click(button('Today'));
    await press('F2');
    expect(q('h1').textContent).toBe('Check-in');
  });

  it('shows an error with a retry when the numbers cannot be read', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Sara', { start: 0 });
    const real = rig.store.read.bind(rig.store);
    let failing = true;
    vi.spyOn(rig.store, 'read').mockImplementation((sql, params) => (failing && sql.includes('FROM customers WHERE archived_at IS NULL') ? Promise.reject(new Error('x')) : real(sql, params)));
    await boot(rig);
    expect(q('main').textContent).toContain('This page could not load');
    failing = false;
    await click(button('Try again'));
    expect(q('h1').textContent).toBe('Today');
    expect(kpi('Check-ins')).toBe('0');
  });

  it('a locked PC keeps the explanation instead of the numbers', async () => {
    const rig = await makeRig({ meta: { desk_state: 'revoked' } });
    await boot(rig);
    expect(q('main.dk-page h2').textContent).toBe('This PC was locked');
  });

  it('reads again after a write (a check-in updates the tile)', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await boot(rig);
    expect(kpi('Check-ins')).toBe('0');
    await click(button('Check-in'));
    const { scan } = await import('./deskHarness');
    await scan(m.barcode);
    await click(button('Today'));
    expect(kpi('Check-ins')).toBe('1');
  });

  it('renders in Arabic with Western digits', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'محمد عبد الرحمن', { start: 0 });
    await checkInCustomer(ctxFor(rig), actor, m.id);
    await boot(rig, 'ar');
    expect(q('h1').textContent).toBe('النهارده');
    expect(q('.dk-lead').textContent).toBe('1 دخلوا لحد دلوقتي');
    expect(text()).toContain('هتخلص الأسبوع ده');
  });
});

describe('TodayView alone', () => {
  const stats = { checkedIn: 0, active: 0, expiringWeek: 0, expiringContacted: 0, inactiveCount: 0, subs: { all: 0, active: 0, frozen: 0, expired: 0, no_sessions: 0 }, members: 3 };
  it('draws no arcs for no subscriptions and no rows for no check-ins', async () => {
    await show(
      <I18nContext.Provider value={makeI18n('en')}>
        <TodayView data={{ stats, recent: [], requests: 0 }} readOnly={false} onNew={() => undefined} onFollowup={() => undefined} onCheckIn={() => undefined} onRequests={() => undefined} onOpenMember={() => undefined} />
      </I18nContext.Provider>,
    );
    expect(root().querySelectorAll('.seg')).toHaveLength(0);
    expect(text()).toContain('Nobody has checked in yet today.');
  });

  it('shows how many ending-soon members were contacted and opens Follow-up', async () => {
    const onFollowup = vi.fn();
    await show(
      <I18nContext.Provider value={makeI18n('en')}>
        <TodayView data={{ stats: { ...stats, expiringWeek: 5, expiringContacted: 2 }, recent: [], requests: 0 }} readOnly={false} onNew={() => undefined} onFollowup={onFollowup} onCheckIn={() => undefined} onRequests={() => undefined} onOpenMember={() => undefined} />
      </I18nContext.Provider>,
    );
    expect(root().querySelector('[data-testid=dk-expiring-contacted]')?.textContent).toContain('2');
    const open = Array.from(root().querySelectorAll('button')).find((b) => b.textContent.includes('Open Follow-up'));
    expect(open).toBeDefined();
    if (open !== undefined) await click(open);
    expect(onFollowup).toHaveBeenCalledTimes(1);
  });

  it('shows how many member requests wait and opens Requests', async () => {
    const onRequests = vi.fn();
    for (const [lang, word] of [['en', 'Waiting: 3'], ['ar', 'مستنية: 3']] as const) {
      await show(
        <I18nContext.Provider value={makeI18n(lang)}>
          <TodayView data={{ stats, recent: [], requests: 3 }} readOnly={false} onNew={() => undefined} onFollowup={() => undefined} onCheckIn={() => undefined} onRequests={onRequests} onOpenMember={() => undefined} />
        </I18nContext.Provider>,
      );
      expect(root().querySelector('[data-testid=dk-requests-count]')?.textContent).toBe(word);
    }
    await click(root().querySelector('[data-testid=dk-requests-tile] button') as HTMLElement);
    expect(onRequests).toHaveBeenCalledTimes(1);
  });

  it('says no request waits when there is none', async () => {
    await show(
      <I18nContext.Provider value={makeI18n('en')}>
        <TodayView data={{ stats, recent: [], requests: 0 }} readOnly={false} onNew={() => undefined} onFollowup={() => undefined} onCheckIn={() => undefined} onRequests={() => undefined} onOpenMember={() => undefined} />
      </I18nContext.Provider>,
    );
    expect(root().querySelector('[data-testid=dk-requests-count]')?.textContent).toBe('No requests waiting');
  });

  it('shows how many members stopped coming, in English and Arabic', async () => {
    for (const [lang, word] of [['en', 'stopped coming'], ['ar', 'بطّلوا ييجوا']] as const) {
      await show(
        <I18nContext.Provider value={makeI18n(lang)}>
          <TodayView data={{ stats: { ...stats, inactiveCount: 7 }, recent: [], requests: 0 }} readOnly={false} onNew={() => undefined} onFollowup={() => undefined} onCheckIn={() => undefined} onRequests={() => undefined} onOpenMember={() => undefined} />
        </I18nContext.Provider>,
      );
      const tile = root().querySelector('[data-testid=dk-inactive-count]')?.textContent ?? '';
      expect(tile).toContain('7');
      expect(tile).toContain(word);
    }
  });
});
