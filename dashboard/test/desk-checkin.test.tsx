import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApiError } from '../src/desksync/api';
import { DeskApp } from '../src/desk/DeskApp';
import { ANA, addMember, button, click, domDump, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, rowsOf, scan, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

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

async function boot(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn(as, as === 'Owner' ? OWNER_PIN : '111111');
}

async function toCheckIn(rig: Rig, as: 'Owner' | 'Ana' = 'Owner'): Promise<void> {
  await boot(rig, as);
  await click(button('Check-in'));
}

const ownerPin = async (): Promise<void> => {
  await fill(q<HTMLInputElement>('#dk-owner-pin'), OWNER_PIN);
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};

const reason = async (value: string): Promise<void> => {
  await fill(q<HTMLInputElement>('#dk-action-reason'), value);
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};

const checkIns = (rig: Rig) => rowsOf(rig, 'SELECT customer_id, staff_id, result, override_reason FROM check_ins ORDER BY rowid');
const card = (): string => q('.dk-result-wrap').textContent;

describe('check-in by barcode', () => {
  it('opens with the cursor in the scan field and says the scanner is ready', async () => {
    const rig = await makeRig();
    await toCheckIn(rig);
    expect(document.activeElement).toBe(q('input[data-scan]'));
    expect(q('h1').textContent).toBe('Check-in');
    expect(q('.dk-ready').textContent).toContain('Scanner ready');
    expect(card()).toContain('Scan a card or type a name');
    expect(text()).toContain('F2');
  });

  it('lets in an active member (any case, spaces), shows the card and clears the field', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Ahmed Ali', { start: -2, days: 30, phone: '01000000001' });
    await toCheckIn(rig, 'Ana');
    await scan(` ${m.barcode.toLowerCase()} `);
    expect(q('.dk-result').className).toContain('tone-ok');
    expect(card()).toContain('Allowed — welcome, Ahmed');
    expect(card()).toContain('Ahmed Ali');
    expect(card()).toContain(m.barcode);
    expect(card()).toContain('01000000001');
    expect(card()).toContain('Plan 30');
    expect(card()).toContain('27 days left');
    expect(card()).toContain('500 EGP');
    expect(q<HTMLInputElement>('input[data-scan]').value).toBe('');
    expect(await checkIns(rig)).toEqual([{ customer_id: m.id, staff_id: ANA, result: 'ok', override_reason: null }]);
    // the list on the right learns about it
    expect(q('.dk-today-list').textContent).toContain('Ahmed Ali');
    expect(q('.dk-today-list').textContent).toContain('Allowed');
  });

  it('shows "already in at" for a second scan and writes nothing', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await toCheckIn(rig);
    await scan(m.barcode);
    await scan(m.barcode);
    expect(card()).toContain('Already in at');
    expect(q('.dk-result').className).toContain('tone-keep');
    expect(await checkIns(rig)).toHaveLength(1);
  });

  it('a double Enter from the scanner writes once', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await toCheckIn(rig);
    const input = q<HTMLInputElement>('input[data-scan]');
    await fill(input, m.barcode);
    await act(() => {
      input.form?.requestSubmit();
      input.form?.requestSubmit();
    });
    await settle();
    expect(await checkIns(rig)).toHaveLength(1);
    expect(card()).toContain('Allowed');
  });

  const refusals: [string, { start: number; days?: number; sessions?: number }, string, string][] = [
    ['expired', { start: -20, days: 10 }, 'Not allowed · ended', 'tone-err'],
    ['not started', { start: 10, days: 30 }, 'Not allowed · not started yet', 'tone-quiet'],
  ];
  for (const [name, sub, title, tone] of refusals) {
    it(`refuses ${name} with the reason and a "Let in" button`, async () => {
      const rig = await makeRig();
      const m = await addMember(rig, 'Karim', sub);
      await toCheckIn(rig);
      await scan(m.barcode);
      expect(card()).toContain(title);
      expect(q('.dk-result').className).toContain(tone);
      expect(button(/Let in/).disabled).toBe(false);
      expect(card()).toContain('Member page');
      expect((await checkIns(rig))[0]?.result).toBe(name === 'expired' ? 'expired' : 'not_started');
    });
  }

  it('refuses a member with no subscription, and one with no sessions left', async () => {
    const rig = await makeRig();
    const none = await addMember(rig, 'Nada');
    const spent = await addMember(rig, 'Yousef', { start: 0, sessions: 1 });
    await toCheckIn(rig);
    await scan(none.barcode);
    expect(card()).toContain('Not allowed · no subscription');
    await scan(spent.barcode);
    expect(card()).toContain('Allowed');
    // the next day: move the first visit back so the one session is used up
    await rig.db.tx([{ sql: "UPDATE check_ins SET business_date = '2000-01-01' WHERE customer_id = ?", params: [spent.id] }]);
    await scan(spent.barcode);
    expect(card()).toContain('Not allowed · no sessions left');
    expect(card()).toContain('1 of 1 sessions');
    expect(q('.dk-result').className).toContain('tone-warn');
  });

  it('a frozen subscription is refused', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Omar', { start: 0 });
    await rig.db.tx([
      {
        sql: "INSERT INTO subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, days, reason) VALUES ('0194a1b2-0000-7000-8000-00000000f001', 1, ?, 'tx-f1', ?, 'frozen', ?, NULL, NULL)",
        params: [OWNER, m.subscriptionId, new Date().toISOString().slice(0, 10)],
      },
    ]);
    await toCheckIn(rig);
    await scan(m.barcode);
    expect(card()).toContain('Not allowed · frozen');
    expect(q('.dk-result').className).toContain('tone-keep');
  });

  it('an unknown barcode writes nothing and offers a new member', async () => {
    const rig = await makeRig();
    await toCheckIn(rig);
    await scan('A99999999');
    expect(card()).toContain('Not found');
    expect(card()).toContain('A99999999');
    expect(await checkIns(rig)).toEqual([]);
    await click(button(/New member/));
    expect(q('[role=dialog] h2').textContent).toBe('New member');
  });

  it('shows a short message (no codes) when the write is refused', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await toCheckIn(rig);
    vi.spyOn(rig.store, 'write').mockRejectedValueOnce(new Error('disk full: secret path'));
    await scan(m.barcode);
    expect(q('[role=alert]').textContent).toBe('Something went wrong. Try again.');
    expect(domDump()).not.toContain('secret path');
  });
});

describe('check-in by name', () => {
  it('lists up to 8 matches, then a pick checks that member in', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Ahmed Ali', { start: 0 });
    const hassan = await addMember(rig, 'Ahmed Hassan', { start: 0 });
    await addMember(rig, 'Mona', { start: 0 });
    await toCheckIn(rig);
    await scan('ahmed');
    const list = q('.dk-matches');
    expect(list.querySelectorAll('li')).toHaveLength(2);
    expect(await checkIns(rig)).toEqual([]);
    const pick = Array.from(list.querySelectorAll('button')).find((b) => b.textContent.includes('Ahmed Hassan'));
    if (pick === undefined) throw new Error('no pick');
    await click(pick);
    expect(card()).toContain('Allowed — welcome, Ahmed');
    expect((await checkIns(rig))[0]?.customer_id).toBe(hassan.id);
    expect(root().querySelector('.dk-matches')).toBeNull();
  });

  it('says so when nobody matches, and finds Arabic names with folded letters', async () => {
    const rig = await makeRig();
    await addMember(rig, 'أحمد علي', { start: 0 });
    await toCheckIn(rig);
    await scan('nobody here');
    expect(text()).toContain('No member matches “nobody here”.');
    await scan('احمد');
    expect(q('.dk-matches').textContent).toContain('أحمد علي');
  });

  it('a phone number that is not a card finds its owner', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona', { start: 0, phone: '01012345678' });
    await toCheckIn(rig);
    await scan('01012345678');
    expect(q('.dk-matches').textContent).toContain('Mona');
  });

  it('Esc empties the field and the matches', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona', { start: 0 });
    await toCheckIn(rig);
    await scan('mon');
    expect(root().querySelector('.dk-matches')).not.toBeNull();
    const input = q<HTMLInputElement>('input[data-scan]');
    await fill(input, 'abc');
    await press('Escape', input);
    expect(input.value).toBe('');
    expect(root().querySelector('.dk-matches')).toBeNull();
  });
});

describe('override and void', () => {
  async function refused(rig: Rig, as: 'Owner' | 'Ana'): Promise<{ id: string; barcode: string }> {
    const m = await addMember(rig, 'Karim Sami', { start: -20, days: 10 });
    await toCheckIn(rig, as);
    await scan(m.barcode);
    return m;
  }

  it('the owner has the permission: reason dialog, then the member is let in (F8)', async () => {
    const rig = await makeRig();
    const m = await refused(rig, 'Owner');
    await press('F8');
    expect(q('[role=dialog] h2').textContent).toContain('Karim Sami');
    expect(root().querySelector('#dk-owner-pin')).toBeNull();
    await reason('   ');
    expect(q('[role=dialog] [role=alert]').textContent).toBe('This is required.');
    await reason('will renew tomorrow');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(card()).toContain('Let in by override');
    expect(q('.dk-result').className).toContain('tone-new');
    const rows = await checkIns(rig);
    expect(rows.at(-1)).toMatchObject({ customer_id: m.id, staff_id: OWNER, result: 'override', override_reason: 'will renew tomorrow' });
    expect(q('.dk-today-list').textContent).toContain('«will renew tomorrow»');
  });

  it('staff without the permission need the owner PIN first, once', async () => {
    const rig = await makeRig();
    await refused(rig, 'Ana');
    await click(button(/Let in/));
    expect(q('[role=dialog] h2').textContent).toBe('Owner PIN needed');
    await ownerPin();
    expect(q('[role=dialog] h2').textContent).toContain('Karim Sami');
    await reason('manager said ok');
    const last = (await checkIns(rig)).at(-1);
    expect(last).toMatchObject({ staff_id: ANA, result: 'override', override_reason: 'manager said ok' });
    const logged = await rowsOf(rig, "SELECT details FROM staff_events WHERE kind = 'owner_pin_used'");
    expect(logged).toHaveLength(1);
    expect(String(logged[0]?.details)).toContain('check_in_override');
  });

  it('cancelling the owner PIN, or the reason, writes nothing', async () => {
    const rig = await makeRig();
    await refused(rig, 'Ana');
    const before = (await checkIns(rig)).length;
    await click(button(/Let in/));
    await click(button(/Cancel/));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await click(button(/Let in/));
    await ownerPin();
    await click(button(/Cancel/));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(await checkIns(rig)).toHaveLength(before);
  });

  it('a wrong owner PIN does not open the reason dialog', async () => {
    const rig = await makeRig();
    await refused(rig, 'Ana');
    await click(button(/Let in/));
    await fill(q<HTMLInputElement>('#dk-owner-pin'), '000000');
    await act(() => {
      q<HTMLFormElement>('[role=dialog] form').requestSubmit();
    });
    await settle();
    expect(q('[role=dialog] [role=alert]').textContent).toContain('Wrong PIN');
    expect(root().querySelector('#dk-action-reason')).toBeNull();
  });

  it('voids a check-in with a required reason (owner PIN for staff without "void")', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await toCheckIn(rig, 'Ana');
    await scan(m.barcode);
    await click(button('Void check-in of Sara'));
    await ownerPin();
    await reason('');
    expect(q('[role=dialog] [role=alert]').textContent).toBe('This is required.');
    await reason('scanned by mistake');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(await rowsOf(rig, 'SELECT reason FROM check_in_voids')).toEqual([{ reason: 'scanned by mistake' }]);
    const item = q('.dk-item.voided');
    expect(item.textContent).toContain('Cancelled');
    expect(item.querySelector('button')).toBeNull();
    // the card can be scanned again after a void
    await scan(m.barcode);
    expect(card()).toContain('Allowed');
  });

  it('the list has the tabs All / Override / Refused with counts', async () => {
    const rig = await makeRig();
    const ok = await addMember(rig, 'Sara', { start: 0 });
    const bad = await addMember(rig, 'Karim', { start: -20, days: 10 });
    await toCheckIn(rig);
    await scan(ok.barcode);
    await scan(bad.barcode);
    const tab = (name: RegExp) => Array.from(root().querySelectorAll<HTMLButtonElement>('[role=tab]')).find((b) => name.test(b.textContent));
    expect(tab(/All/)?.textContent).toContain('1');
    expect(tab(/Refused/)?.textContent).toContain('1');
    await click(tab(/Refused/) ?? button('x'));
    expect(q('.dk-list').textContent).toContain('Karim');
    expect(q('.dk-list').textContent).not.toContain('Sara');
    await click(tab(/Override/) ?? button('x'));
    expect(text()).toContain('Nothing here');
  });
});

describe('shortcuts', () => {
  it('F2 goes to Check-in with the cursor in the scan field, from any page and while typing', async () => {
    const rig = await makeRig();
    await boot(rig);
    expect(q('h1').textContent).toBe('Today');
    await press('F2');
    expect(q('h1').textContent).toBe('Check-in');
    expect(document.activeElement).toBe(q('input[data-scan]'));
    const search = q<HTMLInputElement>('.dk-search input');
    await act(() => {
      search.focus();
    });
    await press('F2', search);
    expect(document.activeElement).toBe(q('input[data-scan]'));
  });

  it('F3 opens the new member form; Esc closes it; shortcuts are off behind a dialog', async () => {
    const rig = await makeRig();
    await boot(rig);
    await press('F3');
    expect(q('[role=dialog] h2').textContent).toBe('New member');
    await press('F2');
    expect(q('h1').textContent).toBe('Today');
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
  });

  it('F4 opens the member of the card; F4 and F8 are off while typing in another field', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Karim Sami', { start: -20, days: 10 });
    await toCheckIn(rig);
    await scan(m.barcode);
    const search = q<HTMLInputElement>('.dk-search input');
    await act(() => {
      search.focus();
    });
    await press('F4', search);
    await press('F8', search);
    expect(q('h1').textContent).toBe('Check-in');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await press('F4');
    expect(q('h1').textContent).toContain('Members');
    expect(q('.dk-panel h2').textContent).toBe('Karim Sami');
  });

  it('F4 also works from inside the scan field (the scanner keeps focus)', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'Sara', { start: 0 });
    await toCheckIn(rig);
    await scan(m.barcode);
    await vi.advanceTimersByTimeAsync(5);
    await press('F4', q('input[data-scan]'));
    expect(q('.dk-panel h2').textContent).toBe('Sara');
  });

  it('Ctrl K focuses the member search; Enter opens Members with the query; Esc clears', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Mona Said', { start: 0 });
    await addMember(rig, 'Omar', { start: 0 });
    await boot(rig);
    const search = q<HTMLInputElement>('.dk-search input');
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'k', ctrlKey: true, bubbles: true, cancelable: true }));
    });
    expect(document.activeElement).toBe(search);
    await fill(search, 'mona');
    await press('Escape', search);
    expect(search.value).toBe('');
    await fill(search, 'mona');
    await press('Enter', search);
    expect(q('h1').textContent).toContain('Members');
    expect(q<HTMLInputElement>('.dk-list-col input').value).toBe('mona');
    expect(q('.dk-table').textContent).toContain('Mona Said');
    expect(q('.dk-table').textContent).not.toContain('Omar');
    expect(search.value).toBe('');
  });
});

describe('read-only and states', () => {
  it('a desk after the trial can look but not check in', async () => {
    const rig = await makeRig();
    await addMember(rig, 'Sara', { start: 0 });
    await rig.store.setMetaMany({ license: 'none', paired_at: String(Date.now() - 30 * 86_400_000) });
    await toCheckIn(rig, 'Ana');
    expect(q<HTMLInputElement>('input[data-scan]').disabled).toBe(true);
    expect(q('.dk-ready').textContent).toContain('Read-only');
    expect(q('.dk-banner.err')).not.toBeNull();
    await press('F3');
    expect(q('[role=alert].dk-notice').textContent).toBe('The desk is read-only right now.');
    expect(root().querySelector('[role=dialog]')).toBeNull();
  });

  it('a locked (revoked) PC keeps Check-in readable but off', async () => {
    const rig = await makeRig({ meta: { desk_state: 'revoked' } });
    await toCheckIn(rig, 'Ana');
    expect(q<HTMLInputElement>('input[data-scan]').disabled).toBe(true);
  });

  it('the list shows an empty state, then an error with a retry', async () => {
    const rig = await makeRig();
    await toCheckIn(rig);
    expect(q('.dk-today-list').textContent).toContain('Nothing here');
    const real = rig.store.read.bind(rig.store);
    let failing = true;
    vi.spyOn(rig.store, 'read').mockImplementation((sql, params) => (failing && sql.includes('FROM check_ins c JOIN customers') ? Promise.reject(new Error('x')) : real(sql, params)));
    await click(button('Today'));
    await click(button('Check-in'));
    expect(q('.dk-today-list').textContent).toContain('This page could not load');
    failing = false;
    await click(button('Try again'));
    expect(q('.dk-today-list').textContent).toContain('Nothing here');
  });

  it('works in Arabic: right-to-left strings, barcode and phone left-to-right, Western digits', async () => {
    const rig = await makeRig();
    const m = await addMember(rig, 'محمد عبد الرحمن', { start: -1, phone: '01000000009' });
    await boot(rig, 'Owner', 'ar');
    await click(button('تسجيل الحضور'));
    await scan(m.barcode);
    expect(card()).toContain('مسموح — أهلاً يا محمد');
    expect(card()).toContain('باقي 28 يوم');
    const meta = Array.from(root().querySelectorAll('.dk-cmeta bdi')).map((b) => [b.getAttribute('dir'), b.textContent]);
    expect(meta).toEqual([['ltr', m.barcode], ['ltr', '01000000009']]);
    expect(q('.dk-cname').getAttribute('dir')).toBe('auto');
    expect(root().querySelector('[style]')).toBeNull();
  });

  it('hostile names render as text only', async () => {
    const rig = await makeRig();
    const evil = '<img src=x onerror=alert(1)>';
    const m = await addMember(rig, `${evil} \u202Eabc\u200F`, { start: 0 });
    await toCheckIn(rig);
    await scan(m.barcode);
    expect(root().querySelector('img')).toBeNull();
    expect(card()).toContain(evil);
    expect(card()).not.toMatch(/[\u202A-\u202E\u200B-\u200F\u2066-\u2069\uFEFF\u061C]/);
    await scan('x'.repeat(5000));
    expect(q<HTMLInputElement>('input[data-scan]').maxLength).toBe(100);
  });

  it('a long name is cut with an ellipsis and keeps its title', async () => {
    const rig = await makeRig();
    const long = 'Abdelrahman '.repeat(6).trim();
    const m = await addMember(rig, long, { start: 0 });
    await toCheckIn(rig);
    await scan(m.barcode);
    expect(q('.dk-cname').getAttribute('title')).toBe(long);
  });
});

describe('the door check-in QR panel', () => {
  const CODE = 'K7QX2MK7QX2MK7QX';
  const panel = (): HTMLElement => q('#dk-door');
  const toggle = (): HTMLButtonElement => button(/Show check-in QR|اعرض QR الحضور/);
  const isOpen = (): boolean => root().querySelector('#dk-door') !== null;

  it('is closed at first, shows the saved code as a large QR with the caption, and remembers it is open', async () => {
    const rig = await makeRig();
    await rig.store.setMeta('door_code', CODE);
    await rig.store.setMeta('door_code_checked_at', String(Date.now()));
    await toCheckIn(rig);
    expect(isOpen()).toBe(false);
    expect(toggle().getAttribute('aria-expanded')).toBe('false');
    await click(toggle());
    expect(toggle().getAttribute('aria-expanded')).toBe('true');
    const svg = panel().querySelector('svg');
    expect(svg?.getAttribute('role')).toBe('img');
    expect(svg?.getAttribute('aria-label')).toBe('Check-in QR code');
    expect(panel().querySelector('.dk-door-cap')?.textContent).toBe('Scan it with the camera in the Azm app to check in');
    // the QR holds `azm-checkin:<code>`, as the owner website makes it
    const { qrPath, checkinPayload } = await import('../src/desk/qrSvg');
    expect(panel().querySelector('path')?.getAttribute('d')).toBe(qrPath(checkinPayload(CODE)).d);
    // never printed as text
    expect(panel().textContent).not.toContain(CODE);
    expect(await rig.store.getMeta('door_panel_open')).toBe('1');
    // saved a minute ago: the server is not asked
    expect(rig.door.checks).toEqual([]);
  });

  it('opens by itself when it was left open, and the caption is Egyptian Arabic', async () => {
    const rig = await makeRig({ meta: { door_code: CODE, door_panel_open: '1', door_code_checked_at: String(Date.now()) } });
    await boot(rig, 'Owner', 'ar');
    await click(button('تسجيل الحضور'));
    expect(isOpen()).toBe(true);
    expect(panel().querySelector('.dk-door-cap')?.textContent).toBe('امسح بالكاميرا من تطبيق عزم عشان تسجّل حضورك');
    expect(panel().querySelector('svg')?.getAttribute('aria-label')).toBe('كود QR الحضور');
  });

  it('closes with its button and with Escape, and remembers it', async () => {
    const rig = await makeRig({ meta: { door_code: CODE, door_panel_open: '1', door_code_checked_at: String(Date.now()) } });
    await toCheckIn(rig);
    expect(isOpen()).toBe(true);
    await click(panel().querySelector<HTMLButtonElement>('button') ?? toggle());
    expect(isOpen()).toBe(false);
    expect(await rig.store.getMeta('door_panel_open')).toBe('0');
    await click(toggle());
    expect(isOpen()).toBe(true);
    // Escape in a field with text clears the field (the scan field's own job), not the panel
    const field = q<HTMLInputElement>('input[data-scan]');
    await fill(field, 'abc');
    await press('Escape', field);
    expect(isOpen()).toBe(true);
    await press('Escape');
    expect(isOpen()).toBe(false);
    expect(await rig.store.getMeta('door_panel_open')).toBe('0');
  });

  it('has an empty state when no code is saved; the owner gets a way to Settings, staff do not', async () => {
    const rig = await makeRig({ meta: { door_panel_open: '1' } });
    await toCheckIn(rig, 'Ana');
    expect(panel().textContent).toContain('There is no check-in QR on this desk. The owner can add it from Settings.');
    expect(panel().querySelector('svg')).toBeNull();
    expect(Array.from(panel().querySelectorAll('button')).map((b) => b.textContent)).toEqual(['Close Esc']);
  });

  it('the owner opens Settings from the empty state', async () => {
    const rig = await makeRig({ meta: { door_panel_open: '1' } });
    await toCheckIn(rig, 'Owner');
    await click(button('Open Settings'));
    expect(q('h1').textContent).toBe('Settings');
  });

  it('asks the server once the saved code is 10 minutes old; a code that still matches stays', async () => {
    const rig = await makeRig({ meta: { door_code: CODE, door_panel_open: '1', door_code_checked_at: String(Date.now() - 11 * 60_000) } });
    rig.door.current = CODE;
    await toCheckIn(rig);
    expect(rig.door.checks).toEqual([CODE]);
    expect(panel().querySelector('svg')).not.toBeNull();
    expect(Number(await rig.store.getMeta('door_code_checked_at'))).toBeGreaterThan(Date.now() - 60_000);
  });

  it('a code the owner replaced online is cleared, with the reason', async () => {
    const rig = await makeRig({ meta: { door_code: CODE, door_panel_open: '1' } });
    rig.door.current = 'ABCDEFGHJKMNPQRS';
    await toCheckIn(rig);
    expect(panel().querySelector('svg')).toBeNull();
    expect(panel().textContent).toContain('The code was changed from the owner website. Add it again from Settings.');
    expect(await rig.store.getMeta('door_code')).toBeNull();
  });

  it('offline or throttled: the saved QR stays', async () => {
    const rig = await makeRig({ meta: { door_code: CODE, door_panel_open: '1' } });
    rig.door.error = new DeskApiError(0, 'network');
    await toCheckIn(rig);
    expect(panel().querySelector('svg')).not.toBeNull();
    expect(await rig.store.getMeta('door_code')).toBe(CODE);
  });

  it('a damaged saved value shows the empty state, never a QR', async () => {
    const rig = await makeRig({ meta: { door_code: "'; drop table x; --", door_panel_open: '1' } });
    await toCheckIn(rig);
    expect(panel().querySelector('svg')).toBeNull();
    expect(panel().textContent).toContain('There is no check-in QR on this desk.');
  });
});
