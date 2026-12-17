import { useState } from 'preact/hooks';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import type { PageEnv } from '../src/desk/pageEnv';
import { REDUCE_KEY, setReduceEffects } from '../src/desk/prefs';
import { SettingsPage } from '../src/desk/SettingsPage';
import { DeskApiError } from '../src/desksync/api';
import { savePackage } from '../src/desksync/packages';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { saveStaff } from '../src/desksync/staffAdmin';
import { ANA, ANA_PIN, button, click, ctxFor, domDump, fill, makeRig, mount, OWNER, OWNER_PIN, q, root, rowsOf, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
  window.localStorage.removeItem(REDUCE_KEY);
});
afterEach(() => {
  unmount();
  setReduceEffects(false);
  window.localStorage.removeItem(REDUCE_KEY);
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const owner: StaffRow = { id: OWNER, name: 'Owner', role: 'owner', permissions: [...PERMISSIONS], active: true };
const ana: StaffRow = { id: ANA, name: 'Ana', role: 'staff', permissions: ['sell'], active: true };

interface Calls {
  asked: string[];
  notified: string[];
  changed: number;
}

function Host({ rig, staff, approve, readOnly, calls }: { rig: Rig; staff: StaffRow; approve: boolean; readOnly: boolean; calls: Calls }) {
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
    openMember: () => undefined,
    sell: () => undefined,
    openSettings: () => undefined,
    newMember: () => undefined,
    editMember: () => undefined,
    gymName: 'Iron Gym',
    remindUnlocked: false,
  };
  return <SettingsPage env={env} />;
}

async function open(rig: Rig, options: { staff?: StaffRow; approve?: boolean; readOnly?: boolean; lang?: 'en' | 'ar' } = {}): Promise<Calls> {
  const calls: Calls = { asked: [], notified: [], changed: 0 };
  await show(<Host rig={rig} staff={options.staff ?? owner} approve={options.approve ?? true} readOnly={options.readOnly ?? false} calls={calls} />, options.lang ?? 'en');
  return calls;
}

async function gym(): Promise<Rig> {
  const rig = await makeRig();
  const ctx = ctxFor(rig);
  await savePackage(ctx, { staff: owner }, { name: 'Monthly', days: 30, list_price: 50_000 });
  await savePackage(ctx, { staff: owner }, { name: 'Ten sessions', days: 45, sessions: 10, list_price: 30_050, max_freeze_days: 7 });
  const old = await savePackage(ctx, { staff: owner }, { name: 'Old offer', days: 10, list_price: 10_000 });
  await savePackage(ctx, { staff: owner }, { id: old, name: 'Old offer', days: 10, list_price: 10_000, active: false });
  return rig;
}

const submit = async (): Promise<void> => {
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};
const dialogInput = (id: string): HTMLInputElement => q<HTMLInputElement>(`[role=dialog] #${id}`);
const section = (id: string): HTMLElement => q(`#dk-set-${id}`);
const field = (id: string): HTMLInputElement => q<HTMLInputElement>(`#dk-set-${id}`);
const saveButton = (id: string): HTMLButtonElement => {
  const found = Array.from(section(id).querySelectorAll<HTMLButtonElement>('button')).find((b) => b.textContent === 'Save');
  if (found === undefined) throw new Error('no Save');
  return found;
};
const dbStaff = (rig: Rig, name: string) => rowsOf(rig, `SELECT * FROM desk_staff WHERE name = '${name}'`);
const dbPackages = (rig: Rig, name: string) => rowsOf(rig, `SELECT * FROM packages WHERE name = '${name}'`);
const settingsRow = async (rig: Rig) => (await rowsOf(rig, "SELECT * FROM settings WHERE id = 'gym'"))[0];

describe('the page', () => {
  it('lists the sections, the packages and the staff cards', async () => {
    const rig = await gym();
    await saveStaff(ctxFor(rig), { staff: owner }, { name: 'Gone Gina', permissions: ['sell'], active: false });
    await open(rig);
    expect(q('h1').textContent).toBe('Settings');
    const nav = q('nav[aria-label="Settings sections"]');
    expect(Array.from(nav.querySelectorAll('button')).map((b) => b.textContent)).toEqual(['Packages', 'Products', 'Staff and permissions', 'Discount and alerts', 'Receipt and WhatsApp', 'Appearance', 'Check-in QR', 'Updates']);
    expect(text()).toContain('Changes here need the owner PIN.');
    expect(nav.querySelector('[aria-current=page]')?.textContent).toBe('Packages');

    const rows = Array.from(section('packages').querySelectorAll('tbody tr')).map((r) => Array.from(r.querySelectorAll('th, td')).map((c) => c.textContent));
    expect(rows).toEqual([
      ['Monthly', '30', 'Open', '30', '500 EGP', 'Yes'],
      ['Ten sessions', '45', '10', '7', '300.50 EGP', 'Yes'],
      ['Old offer', '10', 'Open', '30', '100 EGP', 'No'],
    ]);
    expect(Array.from(section('packages').querySelectorAll('th[scope=col]')).map((h) => h.textContent)).toEqual(['Name', 'Days', 'Sessions', 'Freeze', 'Price', 'Active']);

    const cards = Array.from(section('staff').querySelectorAll('.dk-staff-card'));
    expect(cards).toHaveLength(3);
    const ownerCard = cards.find((c) => c.textContent.includes('Owner'));
    expect(Array.from(ownerCard?.querySelectorAll('.dk-perm') ?? []).map((c) => c.textContent)).toEqual(['All permissions']);
    const anaCard = cards.find((c) => c.querySelector('b')?.textContent === 'Ana');
    expect(anaCard?.querySelector('.cap')?.textContent).toBe('Staff');
    expect(Array.from(anaCard?.querySelectorAll('.dk-perm.ok') ?? []).map((c) => c.textContent)).toEqual(['Allowed: Sell']);
    expect(anaCard?.querySelectorAll('.dk-perm.off')).toHaveLength(10);
    expect(anaCard?.querySelector('.dk-perm.off')?.textContent).toBe('Not allowed: Subscriptions');
    const gina = cards.find((c) => c.querySelector('b')?.textContent === 'Gone Gina');
    expect(gina?.querySelector('.cap')?.textContent).toBe('Staff · inactive');
  });

  it('is in Arabic with the board words', async () => {
    const rig = await gym();
    await open(rig, { lang: 'ar' });
    expect(q('h1').textContent).toBe('الإعدادات');
    expect(text()).toContain('الباقات');
    expect(text()).toContain('الموظفين والصلاحيات');
    expect(text()).toContain('الخصم والتنبيهات');
    expect(text()).toContain('+ باقة');
    expect(text()).toContain('كل الصلاحيات');
    expect(text()).toContain('مفتوح');
  });

  it('the nav buttons move the current section', async () => {
    const rig = await gym();
    await open(rig);
    await click(button('Staff and permissions'));
    expect(button('Staff and permissions').getAttribute('aria-current')).toBe('page');
    expect(button('Packages').getAttribute('aria-current')).toBeNull();
  });

  it('says there are no packages', async () => {
    const rig = await makeRig();
    await open(rig);
    expect(section('packages').textContent).toContain('No packages yet. Add the first one.');
  });

  it('shows an error with a retry when it cannot read', async () => {
    const rig = await gym();
    const real = rig.store.read.bind(rig.store);
    let failing = true;
    vi.spyOn(rig.store, 'read').mockImplementation((sql, params) => (failing && sql.includes('FROM packages') ? Promise.reject(new Error('x')) : real(sql, params)));
    await open(rig);
    expect(text()).toContain('This page could not load');
    failing = false;
    await click(button('Try again'));
    expect(section('packages')).toBeTruthy();
  });

  it('read-only: every write control is off', async () => {
    const rig = await gym();
    await open(rig, { readOnly: true });
    for (const el of root().querySelectorAll<HTMLElement>('.dk-set-body button, .dk-set-body input, .dk-set-body textarea')) {
      // Appearance and Updates are not saved data: they work in a trial that ended too.
      if (el.closest('#dk-set-appearance, #dk-set-updates') !== null) continue;
      expect(el.matches(':disabled'), `${el.tagName} ${el.id} ${el.textContent}`).toBe(true);
    }
  });
});

describe('packages', () => {
  it('staff ask the owner first; the owner saves directly', async () => {
    const rig = await gym();
    const asStaff = await open(rig, { staff: ana });
    await click(button('+ Package'));
    expect(q('[role=dialog] h2').textContent).toBe('New package');
    await fill(dialogInput('dk-pf-name'), 'Weekly');
    await fill(dialogInput('dk-pf-days'), '7');
    await fill(dialogInput('dk-pf-price'), '150.5');
    await submit();
    expect(asStaff.asked).toEqual(['settings']);
    expect(await dbPackages(rig, 'Weekly')).toMatchObject([{ days: 7, sessions: null, list_price: 15_050, max_freeze_days: 30, active: 1, private: 0 }]);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(asStaff.notified).toEqual(['Package saved.']);
    expect(section('packages').textContent).toContain('Weekly');

    const direct = await open(rig);
    await click(button('+ Package'));
    await fill(dialogInput('dk-pf-name'), 'Daily');
    await fill(dialogInput('dk-pf-days'), '1');
    await fill(dialogInput('dk-pf-sessions'), '1');
    await fill(dialogInput('dk-pf-price'), '20');
    await submit();
    expect(direct.asked).toEqual([]);
    expect(await dbPackages(rig, 'Daily')).toMatchObject([{ days: 1, sessions: 1, list_price: 2000 }]);
  });

  it('a refused owner PIN saves nothing and keeps the dialog open', async () => {
    const rig = await gym();
    const calls = await open(rig, { staff: ana, approve: false });
    await click(button('+ Package'));
    await fill(dialogInput('dk-pf-name'), 'Weekly');
    await fill(dialogInput('dk-pf-price'), '150');
    await submit();
    expect(calls.asked).toEqual(['settings']);
    expect(await dbPackages(rig, 'Weekly')).toEqual([]);
    expect(q('[role=dialog] h2').textContent).toBe('New package');
  });

  it('edits a package: the note, the Active box, and the price stays text-safe', async () => {
    const rig = await gym();
    await open(rig);
    await click(section('packages').querySelector<HTMLButtonElement>('tbody tr:nth-child(2) .dk-name-btn') ?? document.body);
    expect(q('[role=dialog] h2').textContent).toBe('Edit package');
    expect(q('[role=dialog]').textContent).toContain('Sold subscriptions keep their old price and days.');
    expect(dialogInput('dk-pf-name').value).toBe('Ten sessions');
    expect(dialogInput('dk-pf-price').value).toBe('300.5');
    expect(dialogInput('dk-pf-sessions').value).toBe('10');
    const activeBox = Array.from(root().querySelectorAll<HTMLLabelElement>('[role=dialog] label.chk')).find((l) => l.textContent.includes('Active'))?.querySelector('input');
    if (activeBox === null || activeBox === undefined) throw new Error('no Active box');
    await click(activeBox);
    await submit();
    const row = (await dbPackages(rig, 'Ten sessions'))[0];
    expect(row).toMatchObject({ active: 0, list_price: 30_050, max_freeze_days: 7 });
    expect(section('packages').querySelectorAll('tbody tr')[1]?.textContent).toContain('No');
  });

  it('checks the fields and shows the error under the right one', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await click(button('+ Package'));
    await fill(dialogInput('dk-pf-days'), '');
    await fill(dialogInput('dk-pf-sessions'), 'abc');
    await submit();
    expect(q('#dk-pf-days-err').textContent).toBe('This is required.');
    expect(q('#dk-pf-sessions-err').textContent).toBe('This value is not valid.');
    expect(q('#dk-pf-price-err').textContent).toBe('This is required.');
    expect(dialogInput('dk-pf-days').getAttribute('aria-invalid')).toBe('true');
    await fill(dialogInput('dk-pf-days'), '30');
    await fill(dialogInput('dk-pf-sessions'), '');
    await fill(dialogInput('dk-pf-price'), '10.999');
    await submit();
    expect(q('#dk-pf-price-err').textContent).toBe('Enter an amount in pounds');
    await fill(dialogInput('dk-pf-price'), '10');
    await submit();
    expect(q('#dk-pf-name-err').textContent).toBe('This is required.');
    await fill(dialogInput('dk-pf-days'), '99999');
    await fill(dialogInput('dk-pf-name'), 'Fine');
    await submit();
    expect(q('#dk-pf-days-err').textContent).toBe('This value is out of range.');
    expect(await dbPackages(rig, 'Fine')).toEqual([]);
    expect(calls.changed).toBe(0);
  });

  it('hostile names: 81 characters refused, markup kept as text', async () => {
    const rig = await gym();
    await open(rig);
    await click(button('+ Package'));
    await fill(dialogInput('dk-pf-name'), 'n'.repeat(81));
    await fill(dialogInput('dk-pf-price'), '10');
    await submit();
    expect(q('#dk-pf-name-err').textContent).toBe('This is too long.');
    await fill(dialogInput('dk-pf-name'), `<script>alert(1)</script>' OR 1=1 --`);
    await submit();
    expect((await dbPackages(rig, `<script>alert(1)</script>'' OR 1=1 --`))[0]).toBeTruthy();
    expect(root().querySelector('script')).toBeNull();
    expect(section('packages').textContent).toContain(`<script>alert(1)</script>' OR 1=1 --`);
  });
});

describe('staff', () => {
  const newStaffForm = async (): Promise<void> => {
    await click(button('+ Staff'));
    await fill(dialogInput('dk-sf-name'), 'Mona Reception');
  };

  it('creates staff with permissions and a PIN, then that PIN signs in', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await newStaffForm();
    expect(q('[role=dialog]').textContent).toContain('Make sales');
    expect(q('label[for=dk-sf-owner]').textContent).toBe('Your owner PIN');
    await click(q<HTMLInputElement>('[role=dialog] input[type=checkbox]'));
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    const rows = await dbStaff(rig, 'Mona Reception');
    expect(rows).toHaveLength(1);
    expect(JSON.parse(String(rows[0]?.permissions))).toEqual(['sell']);
    expect(rig.pin.pins.get(String(rows[0]?.id))?.pin).toBe('654321');
    expect(calls.notified).toEqual(['Staff saved.']);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(section('staff').textContent).toContain('Mona Reception');
    expect(calls.asked).toEqual([]);
    expect(domDump()).not.toContain('654321');
    expect((await rig.deps.staff.unlock(String(rows[0]?.id), '654321')).ok).toBe(true);
  });

  it('refuses PINs that do not match or are not six digits, before anything is saved', async () => {
    const rig = await gym();
    await open(rig);
    await newStaffForm();
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654322');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    expect(q('#dk-sf-repeat-err').textContent).toBe("The PINs don't match");
    expect(await dbStaff(rig, 'Mona Reception')).toEqual([]);
    // the fields were cleared after the attempt
    expect(dialogInput('dk-sf-pin').value).toBe('');
    await fill(dialogInput('dk-sf-pin'), '12345');
    await fill(dialogInput('dk-sf-repeat'), '12345');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    expect(q('#dk-sf-pin-err').textContent).toBe('The PIN must be 6 digits');
    expect(await dbStaff(rig, 'Mona Reception')).toEqual([]);
    expect(rig.pin.calls.filter((c) => c === 'set')).toHaveLength(2);
  });

  it('a PIN step that fails keeps the staff row once and moves the dialog to "Set PIN"', async () => {
    const rig = await gym();
    await open(rig);
    await newStaffForm();
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), '000000');
    await submit();
    expect(await dbStaff(rig, 'Mona Reception')).toHaveLength(1);
    expect(q('[role=dialog] h2').textContent).toBe('Change PIN of Mona Reception');
    expect(q('[role=dialog]').textContent).toContain('The staff was saved; set the PIN again.');
    expect(q('#dk-sp-owner-err').textContent).toBe('The owner PIN is wrong');
    await fill(dialogInput('dk-sp-pin'), '654321');
    await fill(dialogInput('dk-sp-repeat'), '654321');
    await fill(dialogInput('dk-sp-owner'), OWNER_PIN);
    await submit();
    expect(await dbStaff(rig, 'Mona Reception')).toHaveLength(1);
    expect(rig.pin.pins.get(String((await dbStaff(rig, 'Mona Reception'))[0]?.id))?.pin).toBe('654321');
    expect(root().querySelector('[role=dialog]')).toBeNull();
  });

  it('staff adding staff must type the owner PIN: a wrong one saves nothing', async () => {
    const rig = await gym();
    const calls = await open(rig, { staff: ana });
    await newStaffForm();
    expect(q('label[for=dk-sf-owner]').textContent).toBe('Owner PIN');
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), '000000');
    await submit();
    expect(q('#dk-sf-owner-err').textContent).toBe('The owner PIN is wrong');
    expect(await dbStaff(rig, 'Mona Reception')).toEqual([]);
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    expect(await dbStaff(rig, 'Mona Reception')).toHaveLength(1);
    expect(calls.asked).toEqual([]);
    const events = await rowsOf(rig, "SELECT details FROM staff_events WHERE kind = 'owner_pin_used'");
    expect(events).toHaveLength(1);
    expect(String(events[0]?.details)).toContain('settings');
  });

  it('edits a staff row (the owner PIN first for staff), and the owner row only has a name', async () => {
    const rig = await gym();
    const calls = await open(rig, { staff: ana });
    await click(section('staff').querySelectorAll<HTMLButtonElement>('.dk-name-btn')[1] ?? document.body);
    expect(q('[role=dialog] h2').textContent).toBe('Edit staff');
    expect(root().querySelector('#dk-sf-pin')).toBeNull();
    await fill(dialogInput('dk-sf-name'), 'Ana Hassan');
    await submit();
    expect(calls.asked).toEqual(['settings']);
    expect(await dbStaff(rig, 'Ana Hassan')).toHaveLength(1);
    await click(section('staff').querySelector<HTMLButtonElement>('.dk-name-btn') ?? document.body);
    expect(q('[role=dialog] h2').textContent).toBe('Edit staff');
    expect(root().querySelectorAll('[role=dialog] input[type=checkbox]')).toHaveLength(0);
  });

  it('refuses a name over 80 characters and keeps markup as text', async () => {
    const rig = await gym();
    await open(rig);
    await click(button('+ Staff'));
    await fill(dialogInput('dk-sf-name'), 'x'.repeat(81));
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    expect(q('#dk-sf-name-err').textContent).toBe('This is too long.');
    expect(await rowsOf(rig, "SELECT * FROM desk_staff WHERE name LIKE 'xxxx%'")).toEqual([]);
    await fill(dialogInput('dk-sf-name'), '<b>Bold</b>');
    await fill(dialogInput('dk-sf-pin'), '654321');
    await fill(dialogInput('dk-sf-repeat'), '654321');
    await fill(dialogInput('dk-sf-owner'), OWNER_PIN);
    await submit();
    expect(await dbStaff(rig, '<b>Bold</b>')).toHaveLength(1);
    expect(root().querySelector('.dk-set-body b b')).toBeNull();
  });

  it('Change PIN: three fields, the right owner label, nothing echoed', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await click(button('Change PIN of Ana'));
    expect(q('[role=dialog] h2').textContent).toBe('Change PIN of Ana');
    expect(q('label[for=dk-sp-owner]').textContent).toBe('Your owner PIN');
    await fill(dialogInput('dk-sp-pin'), '222222');
    await fill(dialogInput('dk-sp-repeat'), '222223');
    await fill(dialogInput('dk-sp-owner'), OWNER_PIN);
    await submit();
    expect(q('#dk-sp-repeat-err').textContent).toBe("The PINs don't match");
    expect(rig.pin.pins.get(ANA)?.pin).toBe(ANA_PIN);
    await fill(dialogInput('dk-sp-pin'), '222222');
    await fill(dialogInput('dk-sp-repeat'), '222222');
    await fill(dialogInput('dk-sp-owner'), OWNER_PIN);
    expect(domDump()).not.toContain('222222');
    await submit();
    expect(rig.pin.pins.get(ANA)?.pin).toBe('222222');
    expect(calls.notified).toEqual(['The PIN was changed.']);
    expect(calls.asked).toEqual([]);
    expect(root().querySelector('[role=dialog]')).toBeNull();

    await click(button('Change PIN of Owner'));
    expect(q('label[for=dk-sp-owner]').textContent).toBe('Current owner PIN');
    await fill(dialogInput('dk-sp-pin'), '333333');
    await fill(dialogInput('dk-sp-repeat'), '333333');
    await fill(dialogInput('dk-sp-owner'), '999999');
    await submit();
    expect(q('#dk-sp-owner-err').textContent).toBe('The owner PIN is wrong');
    expect(rig.pin.pins.get('owner')?.pin).toBe(OWNER_PIN);
    expect(q('[role=dialog] h2').textContent).toBe('Change PIN of Owner');
  });

  it('Esc closes the form', async () => {
    const rig = await gym();
    await open(rig);
    await click(button('+ Package'));
    const dialogs = (): number => root().querySelectorAll('[role=dialog]').length;
    expect(dialogs()).toBe(1);
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
    });
    await settle();
    expect(dialogs()).toBe(0);
  });
});

describe('discount, alerts, receipt, appearance', () => {
  it('shows what is saved, with the zone list, and Save waits for a change', async () => {
    const rig = await gym();
    await open(rig);
    expect(field('limit').value).toBe('10');
    expect(field('cash').value).toBe('50');
    expect(field('tz').value).toBe('Africa/Cairo');
    expect(Array.from(root().querySelectorAll('#dk-set-zones option')).map((o) => o.getAttribute('value'))).toEqual(['Africa/Cairo', 'Asia/Riyadh', 'Asia/Dubai', 'Asia/Kuwait', 'Asia/Qatar', 'Asia/Amman', 'Asia/Beirut', 'Africa/Tripoli', 'Africa/Tunis', 'Africa/Casablanca', 'Europe/London']);
    expect(field('tz').getAttribute('list')).toBe('dk-set-zones');
    expect(saveButton('discount').disabled).toBe(true);
    expect(saveButton('receipt').disabled).toBe(true);
    await fill(field('limit'), '25');
    expect(saveButton('discount').disabled).toBe(false);
    expect(saveButton('receipt').disabled).toBe(true);
    await fill(field('limit'), '10');
    expect(saveButton('discount').disabled).toBe(true);
  });

  it('saves only the discount section; the owner directly, staff after the owner PIN', async () => {
    const rig = await gym();
    await rig.db.tx([{ sql: "INSERT INTO settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at) VALUES ('gym', 1, ?, 'tx-settings', 'Africa/Cairo', 10, 5000, 'Welcome', '{}', 1)", params: [OWNER] }]);
    const calls = await open(rig);
    await fill(field('limit'), '25');
    await fill(field('cash'), '75.5');
    await fill(field('tz'), 'Asia/Riyadh');
    await click(saveButton('discount'));
    expect(calls.asked).toEqual([]);
    expect(await settingsRow(rig)).toMatchObject({ discount_limit_pct: 25, cash_diff_alert: 7550, time_zone: 'Asia/Riyadh', receipt_header: 'Welcome' });
    expect(calls.notified).toEqual(['Settings saved.']);
    expect(saveButton('discount').disabled).toBe(true);

    const staffCalls = await open(rig, { staff: ana });
    await fill(field('limit'), '5');
    await click(saveButton('discount'));
    expect(staffCalls.asked).toEqual(['settings']);
    expect(await settingsRow(rig)).toMatchObject({ discount_limit_pct: 5, cash_diff_alert: 7550 });
    const denied = await open(rig, { staff: ana, approve: false });
    await fill(field('limit'), '6');
    await click(saveButton('discount'));
    expect(denied.asked).toEqual(['settings']);
    expect(await settingsRow(rig)).toMatchObject({ discount_limit_pct: 5 });
  });

  it('saves only the receipt header', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await fill(q<HTMLInputElement>('#dk-set-header'), 'Iron Gym · Nasr City');
    await click(saveButton('receipt'));
    expect(await settingsRow(rig)).toMatchObject({ receipt_header: 'Iron Gym · Nasr City', discount_limit_pct: 10, cash_diff_alert: 5000 });
    expect(calls.notified).toEqual(['Settings saved.']);
  });

  it('shows wrong values under their field and writes nothing', async () => {
    const rig = await gym();
    await open(rig);
    await fill(field('limit'), '101');
    await click(saveButton('discount'));
    expect(q('#dk-set-limit-err').textContent).toBe('This value is out of range.');
    await fill(field('limit'), 'ten');
    await click(saveButton('discount'));
    expect(q('#dk-set-limit-err').textContent).toBe('This value is not valid.');
    await fill(field('limit'), '10');
    await fill(field('cash'), 'x');
    await click(saveButton('discount'));
    expect(q('#dk-set-cash-err').textContent).toBe('Enter an amount in pounds');
    await fill(field('cash'), '50');
    await fill(field('tz'), 'Mars/Base');
    await click(saveButton('discount'));
    expect(q('#dk-set-tz-err').textContent).toBe('This value is not valid.');
    await fill(q<HTMLInputElement>('#dk-set-header'), 'h'.repeat(201));
    await click(saveButton('receipt'));
    expect(q('#dk-set-header-err').textContent).toBe('This is too long.');
    expect(await settingsRow(rig)).toBeUndefined();
  });

  it('keeps markup in the receipt header as text', async () => {
    const rig = await gym();
    await open(rig);
    await fill(q<HTMLInputElement>('#dk-set-header'), '<img src=x onerror=alert(1)>');
    await click(saveButton('receipt'));
    expect((await settingsRow(rig))?.receipt_header).toBe('<img src=x onerror=alert(1)>');
    expect(root().querySelector('img')).toBeNull();
  });

  it('Reduce effects toggles the class and the saved choice', async () => {
    const rig = await gym();
    await open(rig);
    const box = q<HTMLInputElement>('#dk-set-appearance input[type=checkbox]');
    expect(box.checked).toBe(false);
    expect(document.documentElement.classList.contains('dk-reduce')).toBe(false);
    await click(box);
    expect(document.documentElement.classList.contains('dk-reduce')).toBe(true);
    expect(window.localStorage.getItem(REDUCE_KEY)).toBe('1');
    await click(q<HTMLInputElement>('#dk-set-appearance input[type=checkbox]'));
    expect(document.documentElement.classList.contains('dk-reduce')).toBe(false);
    expect(window.localStorage.getItem(REDUCE_KEY)).toBe('0');
  });

  it('the shell applies a saved choice at start and the Settings page changes it live', async () => {
    const rig = await gym();
    window.localStorage.setItem(REDUCE_KEY, '1');
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Owner', OWNER_PIN);
    expect(q('.dk-app').classList.contains('dk-reduce')).toBe(true);
    expect(document.documentElement.classList.contains('dk-reduce')).toBe(true);
    await click(button('Settings'));
    await click(q<HTMLInputElement>('#dk-set-appearance input[type=checkbox]'));
    expect(q('.dk-app').classList.contains('dk-reduce')).toBe(false);
    expect(window.localStorage.getItem(REDUCE_KEY)).toBe('0');
  });
});

describe('WhatsApp messages', () => {
  const box = (list: string): HTMLInputElement => q<HTMLInputElement>(`#dk-set-wa-${list}`);

  it('shows the default text, a preview and the link budget', async () => {
    const rig = await gym();
    await open(rig);
    expect(box('expiring').value).toContain('{name}');
    expect(q('[data-testid=dk-wa-preview-expiring]').textContent).not.toContain('{name}');
    expect(q('#dk-set-wa-expiring-count').textContent).toMatch(/\/ 500.*Link length: \d+ \/ 1,800/s);
    expect(saveButton('whatsapp').disabled).toBe(true);
  });

  it('previews one name, while the counter uses the longest name', async () => {
    const rig = await gym();
    await open(rig);
    await fill(box('debt'), '{name}');
    const preview = q('[data-testid=dk-wa-preview-debt]').textContent;
    expect(preview).toBe('Mohamed Abdelrahman');
    expect(q('#dk-set-wa-debt-count').textContent).toContain('6 / 500');
    expect(q('#dk-set-wa-debt-count').textContent).toMatch(/Link length: (\d+) \/ 1,800/);
    const used = Number(/Link length: (\d+)/.exec(q('#dk-set-wa-debt-count').textContent)?.[1]);
    expect(used).toBeGreaterThan(encodeURIComponent('Mohamed Abdelrahman').length + 20);
  });

  it('a chip goes at the end when never focused, then after a token, and Undo restores the text', async () => {
    const rig = await gym();
    await open(rig);
    await fill(box('debt'), 'Hi');
    const within = (label: string): HTMLButtonElement => {
      const found = Array.from(box('debt').closest('.dk-wa')?.querySelectorAll<HTMLButtonElement>('button') ?? []).find((b) => (b.getAttribute('aria-label') ?? b.textContent) === label);
      if (found === undefined) throw new Error(label);
      return found;
    };
    const chip = (name: string): HTMLButtonElement => within(`Add {${name}} to the message`);
    const undo = (): HTMLButtonElement => within('Undo');
    expect(undo().disabled).toBe(true);
    await click(chip('name'));
    await settle();
    expect(box('debt').value).toBe('Hi{name}');
    expect(undo().disabled).toBe(false);
    box('debt').setSelectionRange(4, 4);
    box('debt').dispatchEvent(new Event('select'));
    await click(chip('amount'));
    await settle();
    expect(box('debt').value).toBe('Hi{name}{amount}');
    await click(undo());
    await settle();
    expect(box('debt').value).toBe('Hi{name}');
    expect(undo().disabled).toBe(true);
  });

  it('saves only what differs from the default and keeps other keys', async () => {
    const rig = await gym();
    await rig.db.tx([{ sql: "INSERT INTO settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at) VALUES ('gym', 1, ?, 'tx-settings', 'Africa/Cairo', 10, 5000, '', '{\"other\":\"keep\"}', 1)", params: [OWNER] }]);
    const calls = await open(rig);
    await fill(box('debt'), 'Hi {name}, you owe {amount}');
    await click(saveButton('whatsapp'));
    expect(calls.notified).toEqual(['Settings saved.']);
    expect(JSON.parse(String((await settingsRow(rig))?.wa_templates))).toEqual({ other: 'keep', debt: 'Hi {name}, you owe {amount}' });
  });

  it('Reset to default drops the saved text', async () => {
    const rig = await gym();
    await open(rig);
    await fill(box('expired'), 'custom {name}');
    await click(saveButton('whatsapp'));
    const reset = Array.from(section('whatsapp').querySelectorAll<HTMLButtonElement>('button')).filter((b) => b.textContent === 'Reset to default');
    await click(reset[1] ?? reset[0] ?? q<HTMLButtonElement>('button'));
    await click(saveButton('whatsapp'));
    expect(JSON.parse(String((await settingsRow(rig))?.wa_templates))).toEqual({});
  });

  it('refuses control characters and long text, and shows markup as text', async () => {
    const rig = await gym();
    await open(rig);
    await fill(box('debt'), 'a\tb');
    expect(q('#dk-set-wa-debt-err').textContent).toBe('Remove tabs and other special characters.');
    expect(saveButton('whatsapp').disabled).toBe(true);
    await fill(box('debt'), 'x'.repeat(501));
    expect(q('#dk-set-wa-debt-err').textContent).toBe('At most 500 characters and 15 lines.');
    await fill(box('debt'), '<img src=x onerror=alert(1)> {name}');
    expect(root().querySelector('img')).toBeNull();
    expect(q('[data-testid=dk-wa-preview-debt]').textContent).toContain('<img src=x');
  });

  it('is read-only when the desk is', async () => {
    const rig = await gym();
    await open(rig, { readOnly: true });
    expect(box('debt').disabled).toBe(true);
  });
});

describe('the check-in QR section', () => {
  const CODE = 'K7QX2MK7QX2MK7QX';
  const savedCode = (rig: Rig) => rig.store.getMeta('door_code');
  const typeCode = async (value: string): Promise<void> => {
    await click(button('I have the printed code'));
    await fill(q<HTMLInputElement>('#dk-set-door-code'), value);
  };
  const saveTyped = async (): Promise<void> => {
    await act(() => {
      section('door').querySelector('form')?.requestSubmit();
    });
    await settle();
  };

  it('says the desk has no QR yet, and offers the two actions', async () => {
    const rig = await gym();
    await open(rig);
    expect(section('door').querySelector('h2')?.textContent).toBe('Check-in QR');
    expect(section('door').textContent).toContain('This desk does not have the check-in QR yet.');
    expect(Array.from(section('door').querySelectorAll('button')).map((b) => b.textContent)).toEqual(['I have the printed code', 'Make a new code']);
  });

  it('checks a typed code with the server and saves it; the signed-in owner needs no PIN', async () => {
    const rig = await gym();
    rig.door.current = CODE;
    const calls = await open(rig);
    await typeCode(`  azm-checkin:${CODE.toLowerCase()} `);
    await saveTyped();
    expect(rig.door.checks).toEqual([CODE]);
    expect(await savedCode(rig)).toBe(CODE);
    expect(calls.asked).toEqual([]);
    expect(calls.notified).toEqual(['The check-in QR is saved on this desk.']);
    expect(section('door').textContent).toContain('This desk has the check-in QR.');
    expect(section('door').textContent).not.toContain(CODE);
  });

  it('a malformed code is refused here and never sent', async () => {
    const rig = await gym();
    rig.door.current = CODE;
    await open(rig);
    await typeCode('x');
    for (const bad of ['short', `${CODE}0`, "x'; drop table desk_meta; --", '<b>x</b>']) {
      await fill(q<HTMLInputElement>('#dk-set-door-code'), bad);
      await saveTyped();
      expect(q('#dk-set-door-code-err').textContent).toBe('That is not a check-in code. It has 16 letters and digits.');
      expect(section('door').querySelector('b b')).toBeNull();
    }
    expect(rig.door.checks).toEqual([]);
    expect(await savedCode(rig)).toBeNull();
  });

  it('a code that is not the gym code, or a gym without one, saves nothing', async () => {
    const rig = await gym();
    rig.door.current = 'ABCDEFGHJKMNPQRS';
    await open(rig);
    await typeCode(CODE);
    await saveTyped();
    expect(q('#dk-set-door-code-err').textContent).toBe('This is not the code the gym uses now.');
    rig.door.current = null;
    await saveTyped();
    expect(q('#dk-set-door-code-err').textContent).toBe('The gym has no check-in code yet. Make a new one.');
    expect(await savedCode(rig)).toBeNull();
  });

  it('offline and throttled are said in words', async () => {
    const rig = await gym();
    await open(rig);
    await typeCode(CODE);
    rig.door.error = new DeskApiError(0, 'network');
    await saveTyped();
    expect(q('#dk-set-door-code-err').textContent).toBe('No internet. Try again when the connection is back.');
    rig.door.error = new DeskApiError(429, 'throttled');
    await saveTyped();
    expect(q('#dk-set-door-code-err').textContent).toBe('Too many wrong tries. Wait 10 minutes and try again.');
    expect(await savedCode(rig)).toBeNull();
  });

  it('staff must bring the owner PIN once; a refusal saves nothing', async () => {
    const rig = await gym();
    rig.door.current = CODE;
    const calls = await open(rig, { staff: ana, approve: false });
    await typeCode(CODE);
    await saveTyped();
    expect(calls.asked).toEqual(['settings']);
    expect(rig.door.checks).toEqual([]);
    expect(await savedCode(rig)).toBeNull();
  });

  it('a new code asks first: the printed QR stops working; Cancel changes nothing', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await click(button('Make a new code'));
    expect(q('[role=dialog] h2').textContent).toBe('Make a new check-in code?');
    expect(q('[role=dialog]').textContent).toContain('The QR printed at the door, if there is one, will stop working.');
    await click(button(/Cancel/));
    expect(rig.door.rotates).toBe(0);
    expect(await savedCode(rig)).toBeNull();
    await click(button('Make a new code'));
    await click(q<HTMLButtonElement>('[role=dialog] button.danger'));
    expect(rig.door.rotates).toBe(1);
    expect(await savedCode(rig)).toBe('MMMMMMMMMMMMMMMM');
    expect(calls.notified).toEqual(['A new check-in code was made and saved on this desk.']);
    expect(section('door').textContent).toContain('This desk has the check-in QR.');
  });

  it('a failed rotate keeps the dialog open with the reason and the old code', async () => {
    const rig = await gym();
    await rig.store.setMeta('door_code', CODE);
    await open(rig);
    rig.door.error = new DeskApiError(0, 'network');
    await click(button('Make a new code'));
    await click(q<HTMLButtonElement>('[role=dialog] button.danger'));
    expect(q('[role=dialog] [role=alert]').textContent).toBe('No internet. Try again when the connection is back.');
    expect(await savedCode(rig)).toBe(CODE);
  });

  it('is in Egyptian Arabic', async () => {
    const rig = await gym();
    await open(rig, { lang: 'ar' });
    expect(section('door').querySelector('h2')?.textContent).toBe('QR الحضور');
    expect(Array.from(section('door').querySelectorAll('button')).map((b) => b.textContent)).toEqual(['عندي كود متعلق', 'اعمل كود جديد']);
  });
});
