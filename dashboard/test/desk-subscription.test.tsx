import { useState } from 'preact/hooks';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import type { PageEnv } from '../src/desk/pageEnv';
import { SubscriptionPage } from '../src/desk/SubscriptionPage';
import { createCustomer } from '../src/desksync/customers';
import { addDays } from '../src/desksync/days';
import { savePackage } from '../src/desksync/packages';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { sellSubscription } from '../src/desksync/subscriptions';
import { ANA, addMember, button, click, ctxFor, domDump, fill, gymToday, makeRig, mount, OWNER, OWNER_PIN, press, q, root, rowsOf, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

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
const ana = (permissions: string[]): StaffRow => ({ id: ANA, name: 'Ana', role: 'staff', permissions, active: true });

interface Calls {
  asked: string[];
  notified: string[];
  opened: string[];
  changed: number;
  settings: number;
}

/** What the page did through its env, and the env itself (a Host re-reads after every `changed`). */
function Host({ rig, customerId, staff, approve, readOnly, calls }: { rig: Rig; customerId: string; staff: StaffRow; approve: boolean; readOnly: boolean; calls: Calls }) {
  const [version, setVersion] = useState(0);
  const env: PageEnv = {
    deps: rig.deps,
    ctx: ctxFor(rig),
    staff,
    readOnly,
    requestOwner: (request) => {
      calls.asked.push(request.code);
      return Promise.resolve(approve);
    },
    refresh: String(version),
    changed: () => {
      calls.changed += 1;
      setVersion((n) => n + 1);
    },
    notify: (message) => {
      calls.notified.push(message);
    },
    openMember: (id) => {
      calls.opened.push(id);
    },
    sell: () => undefined,
    openSettings: () => {
      calls.settings += 1;
    },
    newMember: () => undefined,
    editMember: () => undefined,
    gymName: 'Iron Gym',
    remindUnlocked: false,
  };
  return <SubscriptionPage env={env} customerId={customerId} />;
}

async function open(rig: Rig, customerId: string, options: { staff?: StaffRow; approve?: boolean; readOnly?: boolean; lang?: 'en' | 'ar' } = {}): Promise<Calls> {
  const calls: Calls = { asked: [], notified: [], opened: [], changed: 0, settings: 0 };
  await show(<Host rig={rig} customerId={customerId} staff={options.staff ?? owner} approve={options.approve ?? true} readOnly={options.readOnly ?? false} calls={calls} />, options.lang ?? 'en');
  return calls;
}

/** Three packages (500 / 300 / 1,200 EGP) and members: Newbie (none), Sara (ended), Amr (active). */
async function gym(): Promise<{ rig: Rig; newbie: string; sara: string; amr: string }> {
  const rig = await makeRig();
  const ctx = ctxFor(rig);
  const actor = { staff: owner };
  await savePackage(ctx, actor, { name: 'Monthly', days: 30, list_price: 50_000 });
  await savePackage(ctx, actor, { name: 'Ten sessions', days: 30, sessions: 10, list_price: 30_000 });
  await savePackage(ctx, actor, { name: 'Quarter', days: 90, list_price: 120_000 });
  const newbie = (await createCustomer(ctx, actor, { name: 'Newbie Nada' })).id;
  const sara = (await addMember(rig, 'Sara Ended', { start: -31, days: 30, pay: 50_000 })).id;
  const amr = (await addMember(rig, 'Amr Active', { start: -5, days: 30, pay: 50_000 })).id;
  return { rig, newbie, sara, amr };
}

const pkg = (name: string): HTMLButtonElement => {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.dk-pkg')).find((b) => b.querySelector('b')?.textContent === name);
  if (found === undefined) throw new Error(`no package ${name}`);
  return found;
};
const input = (id: string): HTMLInputElement => q<HTMLInputElement>(`#dk-sell-${id}`);
const confirmButton = (): HTMLButtonElement => q<HTMLButtonElement>('.dk-confirm');
const summary = (): string => q('.dk-sum').textContent;
const submitDialog = async (): Promise<void> => {
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};
const ctrlEnter = async (times = 1): Promise<void> => {
  await act(() => {
    for (let i = 0; i < times; i += 1) document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', ctrlKey: true, bubbles: true, cancelable: true }));
  });
  await settle();
};
const subsOf = (rig: Rig, customerId: string) => rowsOf(rig, `SELECT * FROM subscriptions WHERE customer_id = '${customerId}' ORDER BY rowid`);
const eventsOf = (rig: Rig, kind: string) => rowsOf(rig, `SELECT * FROM subscription_events WHERE kind = '${kind}'`);

describe('the sale screen', () => {
  it('shows the member, the packages and a summary that follows the package', async () => {
    const { rig, newbie } = await gym();
    await open(rig, newbie);
    expect(q('h1').textContent).toBe('New subscription');
    expect(q('.dk-kicker').textContent).toContain('Newbie Nada');
    expect(q('.dk-kicker bdi').textContent).toMatch(/^A\d{8}$/);
    expect(Array.from(root().querySelectorAll('.dk-pkg b')).map((b) => b.textContent)).toEqual(['Monthly', 'Plan 30', 'Quarter', 'Ten sessions']);
    expect(pkg('Monthly').getAttribute('aria-pressed')).toBe('true');
    expect(pkg('Quarter').textContent).toContain('90 days · open sessions');
    expect(pkg('Ten sessions').textContent).toContain('30 days · 10 sessions');
    expect(pkg('Ten sessions').textContent).toContain('300 EGP');
    expect(summary()).toContain('500 EGP');
    await click(pkg('Quarter'));
    expect(pkg('Quarter').getAttribute('aria-pressed')).toBe('true');
    expect(pkg('Monthly').getAttribute('aria-pressed')).toBe('false');
    expect(q('.dk-sum-row.due dd').textContent).toBe('1,200 EGP');
    expect(summary()).toContain('Paid Cash');
    expect(summary()).toMatch(/From .+ to .+/);
    expect(confirmButton().textContent).toContain('Confirm');
    expect(confirmButton().textContent).toContain('Ctrl');
  });

  it('a renewal keeps the package and starts after the current one ends', async () => {
    const { rig, amr } = await gym();
    await open(rig, amr);
    expect(q('h1').textContent).toBe('Renew subscription');
    expect(pkg('Plan 30').getAttribute('aria-pressed')).toBe('true');
    const sub = (await subsOf(rig, amr))[0];
    const end = addDays(String(sub?.start_date), 29);
    expect(input('start').value).toBe(addDays(end, 1));
  });

  it('is written in Arabic with the board words', async () => {
    const { rig, newbie } = await gym();
    await open(rig, newbie, { lang: 'ar' });
    expect(q('h1').textContent).toBe('اشتراك جديد');
    expect(text()).toContain('الباقة');
    expect(text()).toContain('يبدأ من');
    expect(text()).toContain('الملخص');
    expect(confirmButton().textContent).toContain('تأكيد');
  });

  it('sells with a payment and goes back to the member', async () => {
    const { rig, sara } = await gym();
    const calls = await open(rig, sara);
    await click(pkg('Quarter'));
    await fill(input('coach'), 'Captain Hany');
    await click(button('Card'));
    expect(button('Card').getAttribute('aria-pressed')).toBe('true');
    await click(confirmButton());
    const subs = await subsOf(rig, sara);
    expect(subs).toHaveLength(2);
    expect(subs[1]).toMatchObject({ pkg_name: 'Quarter', pkg_days: 90, list_price: 120_000, discount: 0, agreed_price: 120_000, coach_name: 'Captain Hany' });
    const pay = await rowsOf(rig, `SELECT amount, method FROM payments WHERE subscription_id = '${String(subs[1]?.id)}'`);
    expect(pay).toEqual([{ amount: 120_000, method: 'card' }]);
    expect(calls.changed).toBe(1);
    expect(calls.notified).toEqual(['Subscription sold: Quarter']);
    expect(calls.opened).toEqual([sara]);
  });

  it('paid less than due records the debt and says so; nothing paid sells without a payment', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie);
    expect(root().querySelector('.dk-debt-line')).toBeNull();
    await fill(input('paid'), '200');
    expect(q('.dk-debt-line').textContent).toBe('The remaining 300 EGP is recorded as debt');
    expect(q('.dk-sum-row.err').textContent).toContain('New debt');
    expect(q('.dk-sum-row.err').textContent).toContain('300 EGP');
    await fill(input('paid'), '0');
    await click(confirmButton());
    const subs = await subsOf(rig, newbie);
    expect(subs).toHaveLength(1);
    expect(await rowsOf(rig, `SELECT * FROM payments WHERE subscription_id = '${String(subs[0]?.id)}'`)).toEqual([]);
    expect(calls.opened).toEqual([newbie]);
  });

  it('marks wrong money and keeps Confirm off', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie);
    await fill(input('discount'), 'abc');
    expect(input('discount').getAttribute('aria-invalid')).toBe('true');
    expect(q('#dk-sell-discount-err').textContent).toBe('Enter an amount in pounds');
    expect(confirmButton().disabled).toBe(true);
    await fill(input('discount'), '');
    expect(confirmButton().disabled).toBe(false);
    await fill(input('paid'), '600');
    expect(q('#dk-sell-paid-err').textContent).toBe('More than the amount due');
    expect(confirmButton().disabled).toBe(true);
    await fill(input('paid'), '12.345');
    expect(input('paid').getAttribute('aria-invalid')).toBe('true');
    await fill(input('discount'), '9999');
    expect(q('#dk-sell-discount-err').textContent).toBe('This value is out of range.');
    await ctrlEnter();
    expect(await subsOf(rig, newbie)).toEqual([]);
    expect(calls.asked).toEqual([]);
  });

  it('accepts Arabic digits in the money fields', async () => {
    const { rig, newbie } = await gym();
    await open(rig, newbie);
    await fill(input('discount'), '٥٠');
    expect(summary()).toContain('Discount 10%');
    expect(q('.dk-sum-row.due dd').textContent).toBe('450 EGP');
  });

  it('Ctrl+Enter confirms from anywhere, once even when pressed twice fast', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie);
    await ctrlEnter(2);
    expect(await subsOf(rig, newbie)).toHaveLength(1);
    expect(calls.changed).toBe(1);
  });

  it('Esc goes back to the member, but not out of a field with text', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie);
    await press('Escape', input('paid'));
    expect(calls.opened).toEqual([]);
    await press('Escape');
    expect(calls.opened).toEqual([newbie]);
    await click(button('Back'));
    expect(calls.opened).toEqual([newbie, newbie]);
  });

  it('a hostile coach name is stored as text and never rendered as HTML', async () => {
    const { rig, newbie } = await gym();
    await open(rig, newbie);
    await fill(input('coach'), `<script>alert(1)</script>' OR 1=1 --`);
    await click(confirmButton());
    const subs = await subsOf(rig, newbie);
    expect(subs[0]?.coach_name).toBe(`<script>alert(1)</script>' OR 1=1 --`);
    expect(root().querySelector('script')).toBeNull();
  });

  it('refuses a coach name over 80 characters under its field', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie);
    await fill(input('coach'), 'x'.repeat(81));
    await click(confirmButton());
    expect(await subsOf(rig, newbie)).toEqual([]);
    expect(input('coach').getAttribute('aria-invalid')).toBe('true');
    expect(q('#dk-sell-coach-err').textContent).toBe('This is too long.');
    expect(calls.opened).toEqual([]);
    expect(domDump()).not.toContain('too_long');
  });
});

describe('the discount limit and the owner', () => {
  it('shows the alert with the Owner PIN button for staff without the permission, and Confirm asks the owner', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie, { staff: ana(['sell', 'subscribe']) });
    expect(root().querySelector('.dk-warn-strip')).toBeNull();
    await fill(input('discount'), '100');
    const strip = q('.dk-warn-strip');
    expect(strip.getAttribute('role')).toBe('alert');
    expect(strip.textContent).toContain('The discount 20% is above the allowed limit (10%).');
    expect(strip.textContent).toContain("owner's approval");
    expect(summary()).toContain('(owner approval)');
    expect(q('.dk-sum-row.warn').textContent).toContain('100 EGP');
    await click(confirmButton());
    expect(calls.asked).toEqual(['discount_over_limit']);
    const subs = await subsOf(rig, newbie);
    expect(subs).toHaveLength(1);
    expect(subs[0]).toMatchObject({ discount: 10_000, agreed_price: 40_000, discount_approved_by: OWNER });
  });

  it('the Owner PIN button approves once; Confirm then does not ask again; a change resets it', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie, { staff: ana(['sell', 'subscribe']) });
    await fill(input('discount'), '100');
    await click(button('Owner PIN'));
    expect(calls.asked).toEqual(['discount_over_limit']);
    expect(q('.dk-approved').textContent).toBe('Approved by the owner');
    expect(root().querySelector('.dk-warn-strip')).toBeNull();
    await fill(input('discount'), '120');
    expect(root().querySelector('.dk-approved')).toBeNull();
    expect(q('.dk-warn-strip')).toBeTruthy();
    await click(button('Owner PIN'));
    await click(confirmButton());
    expect(calls.asked).toEqual(['discount_over_limit', 'discount_over_limit']);
    expect(await subsOf(rig, newbie)).toHaveLength(1);
  });

  it('a cancelled owner PIN sells nothing', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie, { staff: ana(['sell', 'subscribe']), approve: false });
    await fill(input('discount'), '100');
    await click(confirmButton());
    expect(calls.asked).toEqual(['discount_over_limit']);
    expect(await subsOf(rig, newbie)).toEqual([]);
    expect(calls.opened).toEqual([]);
    expect(confirmButton().disabled).toBe(false);
  });

  it('staff who may give the discount see a quiet note and no owner prompt', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie, { staff: ana(['sell', 'subscribe', 'discount_over_limit']) });
    await fill(input('discount'), '100');
    expect(q('.dk-warn-strip').getAttribute('role')).toBe('status');
    expect(root().querySelector('.dk-warn-strip button')).toBeNull();
    await click(confirmButton());
    expect(calls.asked).toEqual([]);
    const subs = await subsOf(rig, newbie);
    expect(subs[0]).toMatchObject({ discount: 10_000, discount_approved_by: ANA });
  });

  it('staff without the subscribe permission need the owner first', async () => {
    const { rig, newbie } = await gym();
    const calls = await open(rig, newbie, { staff: ana(['sell']) });
    await click(confirmButton());
    expect(calls.asked).toEqual(['subscribe']);
    expect(await subsOf(rig, newbie)).toHaveLength(1);
    const other = (await createCustomer(ctxFor(rig), { staff: owner }, { name: 'Other Omar' })).id;
    const denied = await open(rig, other, { staff: ana(['sell']), approve: false });
    await click(confirmButton());
    expect(denied.asked).toEqual(['subscribe']);
    expect(denied.opened).toEqual([]);
    expect(await subsOf(rig, other)).toEqual([]);
  });

  it('the limit follows the Settings value', async () => {
    const { rig, newbie } = await gym();
    await rig.db.tx([{ sql: "INSERT INTO settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at) VALUES ('gym', 1, ?, 'tx-settings', 'Africa/Cairo', 30, 5000, '', '{}', 1)", params: [OWNER] }]);
    await open(rig, newbie, { staff: ana(['sell', 'subscribe']) });
    await fill(input('discount'), '100');
    expect(root().querySelector('.dk-warn-strip')).toBeNull();
    await fill(input('discount'), '200');
    expect(q('.dk-warn-strip').textContent).toContain('(30%)');
  });
});

describe('freeze, extend and void', () => {
  const cardOf = (title: string): HTMLElement => {
    const found = Array.from(root().querySelectorAll<HTMLElement>('.dk-aside-card')).find((c) => c.querySelector('h2')?.textContent === title);
    if (found === undefined) throw new Error(`no card ${title}`);
    return found;
  };

  it('has the cards only for a member with a current subscription', async () => {
    const { rig, newbie, sara, amr } = await gym();
    await open(rig, newbie);
    expect(root().querySelector('.dk-aside-card')).toBeNull();
    await open(rig, sara);
    expect(root().querySelector('.dk-aside-card')).toBeNull();
    await open(rig, amr);
    expect(cardOf('Freeze').textContent).toContain('Used 0 of 30 freeze days');
    expect(cardOf('Void subscription')).toBeTruthy();
  });

  it('freezes and unfreezes through a confirmation', async () => {
    const { rig, amr } = await gym();
    const calls = await open(rig, amr);
    await click(button('Freeze from today'));
    expect(q('[role=dialog] h2').textContent).toBe('Freeze from today?');
    expect(q('[role=dialog]').textContent).toContain('Days stop counting until you unfreeze.');
    await submitDialog();
    expect((await eventsOf(rig, 'frozen')).length).toBe(1);
    expect(calls.notified).toEqual(['Subscription frozen']);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    // the page read again: the button is now Unfreeze (a later minute, so the two events keep their order)
    vi.advanceTimersByTime(60_000);
    await click(button('Unfreeze'));
    expect(q('[role=dialog] h2').textContent).toBe('Unfreeze now?');
    await submitDialog();
    expect((await eventsOf(rig, 'unfrozen')).length).toBe(1);
    expect(calls.notified).toEqual(['Subscription frozen', 'Subscription unfrozen']);
    expect(button('Freeze from today')).toBeTruthy();
    expect(calls.asked).toEqual([]);
  });

  it('staff without the permission need the owner PIN to freeze; a denied PIN opens nothing', async () => {
    const { rig, amr } = await gym();
    const denied = await open(rig, amr, { staff: ana(['sell']), approve: false });
    await click(button('Freeze from today'));
    expect(denied.asked).toEqual(['subscribe']);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    const calls = await open(rig, amr, { staff: ana(['sell']) });
    await click(button('Freeze from today'));
    expect(calls.asked).toEqual(['subscribe']);
    await submitDialog();
    expect((await eventsOf(rig, 'frozen')).length).toBe(1);
  });

  it('past the free days the button asks for the owner PIN (the owner role does not)', async () => {
    const { rig, newbie } = await gym();
    const ctx = ctxFor(rig);
    const none = await savePackage(ctx, { staff: owner }, { name: 'No freeze', days: 30, list_price: 10_000, max_freeze_days: 0 });
    await sellSubscription(ctx, { staff: owner }, { customerId: newbie, packageId: none, startDate: await gymToday(rig), discount: 0 });
    const calls = await open(rig, newbie, { staff: ana(['sell', 'subscribe']) });
    await click(button('Freeze (owner PIN)'));
    expect(calls.asked).toEqual(['freeze_over_limit']);
    await submitDialog();
    expect((await eventsOf(rig, 'frozen')).length).toBe(1);
    const asOwner = await open(rig, newbie, { staff: owner });
    expect(root().querySelector('.dk-aside-card button')?.textContent).toBe('Unfreeze');
    expect(asOwner.asked).toEqual([]);
  });

  it('extends with days and a reason, as the owner; staff ask the owner first', async () => {
    const { rig, amr } = await gym();
    const staffCalls = await open(rig, amr, { staff: ana(['sell', 'subscribe']), approve: false });
    await click(button('Extend days (owner)'));
    expect(staffCalls.asked).toEqual(['extend_subscription']);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    const calls = await open(rig, amr, { staff: ana(['sell', 'subscribe']) });
    await click(button('Extend days (owner)'));
    expect(calls.asked).toEqual(['extend_subscription']);
    const dialog = q('[role=dialog]');
    expect(dialog.querySelector('label[for=dk-action-number]')?.textContent).toBe('Days to add (1 to 365)');
    expect(dialog.textContent).toContain('Free days. The owner is alerted.');
    await fill(q<HTMLInputElement>('#dk-action-number'), '0');
    await fill(q<HTMLInputElement>('#dk-action-reason'), 'gift');
    await submitDialog();
    expect(q('[role=dialog] [role=alert]').textContent).toBe('This value is out of range.');
    await fill(q<HTMLInputElement>('#dk-action-number'), '٥');
    await submitDialog();
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(await eventsOf(rig, 'extended')).toMatchObject([{ days: 5, reason: 'gift' }]);
    expect(calls.notified).toEqual(['Extended by 5 days']);
  });

  it('extending needs a reason', async () => {
    const { rig, amr } = await gym();
    await open(rig, amr);
    await click(button('Extend days (owner)'));
    await fill(q<HTMLInputElement>('#dk-action-number'), '3');
    await submitDialog();
    expect(q('[role=dialog] [role=alert]').textContent).toBe('This is required.');
    expect(await eventsOf(rig, 'extended')).toEqual([]);
  });

  it('voiding needs a reason, the owner for staff, and a confirmation; the cards go away after', async () => {
    const { rig, amr } = await gym();
    const calls = await open(rig, amr, { staff: ana(['sell', 'subscribe']) });
    await click(button('Void'));
    expect(q('#dk-void-err').textContent).toBe('Write a reason');
    expect(q('#dk-void-reason').getAttribute('aria-invalid')).toBe('true');
    expect(calls.asked).toEqual([]);
    await fill(q<HTMLInputElement>('#dk-void-reason'), 'entered by mistake');
    expect(root().querySelector('#dk-void-err')).toBeNull();
    await click(button('Void'));
    expect(calls.asked).toEqual(['void_subscription']);
    expect(q('[role=dialog] h2').textContent).toBe('Void this subscription?');
    expect(q('[role=dialog]').textContent).toContain('It is not deleted');
    await submitDialog();
    expect(await eventsOf(rig, 'voided')).toMatchObject([{ reason: 'entered by mistake' }]);
    expect(calls.notified).toEqual(['Subscription voided']);
    expect(calls.opened).toEqual([]);
    expect(root().querySelector('.dk-aside-card')).toBeNull();
  });

  it('refuses a void reason over 200 characters in the dialog', async () => {
    const { rig, amr } = await gym();
    await open(rig, amr);
    await fill(q<HTMLInputElement>('#dk-void-reason'), `<img src=x onerror=alert(1)>${'y'.repeat(200)}`);
    await click(button('Void'));
    await submitDialog();
    expect(q('[role=dialog] [role=alert]').textContent).toBe('This is too long.');
    expect(await eventsOf(rig, 'voided')).toEqual([]);
    expect(root().querySelector('img')).toBeNull();
  });
});

describe('states', () => {
  it('read-only: every write control is off and the note says so', async () => {
    const { rig, amr } = await gym();
    await open(rig, amr, { readOnly: true });
    expect(text()).toContain('Read-only: this action is off.');
    expect(confirmButton().disabled).toBe(true);
    for (const el of root().querySelectorAll<HTMLButtonElement>('.dk-pkg, .dk-aside-card button')) expect(el.matches(':disabled'), el.textContent).toBe(true);
    for (const id of ['start', 'coach', 'discount']) expect(input(id).disabled).toBe(true);
    expect(q<HTMLInputElement>('#dk-void-reason').disabled).toBe(true);
    await ctrlEnter();
    expect(await subsOf(rig, amr)).toHaveLength(1);
  });

  it('no packages: the owner is sent to Settings, staff are told to ask', async () => {
    const rig = await makeRig();
    const member = await createCustomer(ctxFor(rig), { staff: owner }, { name: 'Lonely Lina' });
    const asOwner = await open(rig, member.id);
    expect(q('.state h2').textContent).toBe('No packages yet');
    await click(button('Add a package'));
    expect(asOwner.settings).toBe(1);
    await open(rig, member.id, { staff: ana(['sell', 'subscribe']) });
    expect(text()).toContain('Ask the owner to add packages in Settings');
    expect(root().querySelector('.state button')).toBeNull();
  });

  it('a member that is not there (or was deleted) is not available', async () => {
    const { rig } = await gym();
    const calls = await open(rig, 'no-such-member');
    expect(q('.state h2').textContent).toBe('This member is not available');
    expect(root().querySelector('.dk-confirm')).toBeNull();
    await click(button('Back'));
    expect(calls.opened).toEqual(['no-such-member']);
  });

  it('shows an error with a retry when the data cannot be read', async () => {
    const { rig, newbie } = await gym();
    const real = rig.store.read.bind(rig.store);
    let failing = true;
    vi.spyOn(rig.store, 'read').mockImplementation((sql, params) => (failing && sql.includes('FROM packages') ? Promise.reject(new Error('x')) : real(sql, params)));
    await open(rig, newbie);
    expect(text()).toContain('This page could not load');
    failing = false;
    await click(button('Try again'));
    expect(root().querySelector('.dk-pkg')).not.toBeNull();
  });
});

describe('entry points', () => {
  async function toMembers(rig: Rig, as: 'Owner' | 'Ana' = 'Owner'): Promise<void> {
    await show(<DeskApp deps={rig.deps} />);
    await signIn(as, as === 'Owner' ? OWNER_PIN : '111111');
    await click(button('Members'));
  }
  const ownerPin = async (): Promise<void> => {
    await fill(q<HTMLInputElement>('#dk-owner-pin'), OWNER_PIN);
    await submitDialog();
  };

  it('the member panel offers New subscription or Renew, and the rail keeps Members lit', async () => {
    const { rig } = await gym();
    await toMembers(rig);
    const search = q<HTMLInputElement>('.dk-list-col input');
    await fill(search, 'Newbie');
    expect(button('New subscription').textContent).toContain('F5');
    await click(button('New subscription'));
    expect(q('h1').textContent).toBe('New subscription');
    expect(button('Members').getAttribute('aria-current')).toBe('page');
    await click(button('Back'));
    expect(q('.dk-panel h2').textContent).toBe('Newbie Nada');
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'Sara');
    await click(q('.dk-table tbody .dk-name-btn'));
    expect(button('Renew').textContent).toContain('F5');
  });

  it('F5 opens the sale screen for the open member; sell, pay part, land back on the member with the debt', async () => {
    const { rig } = await gym();
    await toMembers(rig, 'Ana');
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'Sara');
    await press('F5');
    expect(q('h1').textContent).toBe('Renew subscription');
    await click(pkg('Quarter'));
    await fill(input('paid'), '1000');
    await ctrlEnter();
    // Ana may only sell: the owner PIN for the subscription
    expect(q('[role=dialog] h2').textContent).toBe('Owner PIN needed');
    await ownerPin();
    expect(q('.dk-notice').textContent).toContain('Subscription sold: Quarter');
    expect(q('.dk-panel h2').textContent).toBe('Sara Ended');
    expect(q('.dk-stats .debt').textContent).toContain('200 EGP');
    expect(button('Members').getAttribute('aria-current')).toBe('page');
  });

  it('F5 does nothing behind a dialog', async () => {
    const { rig } = await gym();
    await toMembers(rig);
    await press('F3');
    await press('F5');
    expect(root().querySelector('.dk-sell')).toBeNull();
  });

  it('F5 works from the search field (the field has focus when Members opens)', async () => {
    const { rig } = await gym();
    await toMembers(rig);
    await press('F5', q('.dk-list-col input'));
    expect(root().querySelector('.dk-sell')).not.toBeNull();
  });

  it('a refused card that can be renewed offers Renew (F5) on the check-in screen', async () => {
    const { rig } = await gym();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Owner', OWNER_PIN);
    await press('F2');
    const barcode = String((await rowsOf(rig, "SELECT barcode FROM customers WHERE name = 'Sara Ended'"))[0]?.barcode);
    await fill(q<HTMLInputElement>('input[data-scan]'), barcode);
    await act(() => {
      q<HTMLInputElement>('input[data-scan]').form?.requestSubmit();
    });
    await settle();
    expect(button('Renew').textContent).toContain('F5');
    await press('F5');
    expect(q('h1').textContent).toBe('Renew subscription');
  });
});
