import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { checkInCustomer } from '../src/desksync/checkin';
import { ANA, addMember, button, click, ctxFor, domDump, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, rowsOf, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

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

async function toMembers(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await boot(rig, as, lang);
  await click(button(lang === 'ar' ? 'الأعضاء' : 'Members'));
}

const submitDialog = async (): Promise<void> => {
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};
const ownerPin = async (pin = OWNER_PIN): Promise<void> => {
  await fill(q<HTMLInputElement>('#dk-owner-pin'), pin);
  await submitDialog();
};
const names = (): string[] => Array.from(root().querySelectorAll('.dk-table tbody th b')).map((b) => b.textContent);
const tab = (name: RegExp): HTMLButtonElement => {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.dk-list-col .dk-tabs-s button')).find((b) => name.test(b.textContent));
  if (found === undefined) throw new Error(`no tab ${String(name)}`);
  return found;
};
const field = (id: string): HTMLInputElement => q<HTMLInputElement>(`#dk-mf-${id}`);

async function gym(): Promise<Rig> {
  const rig = await makeRig();
  await addMember(rig, 'Ahmed Fresh', { start: 0, pay: 50_000 });
  await addMember(rig, 'Soon Sara', { start: -25, days: 30, pay: 50_000 });
  await addMember(rig, 'Old Omar', { start: -20, days: 10, pay: 50_000 });
  await addMember(rig, 'Debtor Dina', { start: -1, days: 30, pay: 10_000, phone: '01011112222' });
  await addMember(rig, 'Nobody Nour');
  await addMember(rig, 'أحمد علي', { start: 0, pay: 50_000 });
  return rig;
}

describe('the list', () => {
  it('shows the total, the tabs with counts and the table', async () => {
    const rig = await gym();
    await toMembers(rig);
    expect(q('h1').textContent).toContain('Members');
    expect(q('h1 .num').textContent).toBe('6');
    expect(tab(/All/).textContent).toContain('6');
    expect(tab(/Active/).textContent).toContain('4');
    expect(tab(/Ending soon/).textContent).toContain('1');
    expect(tab(/Ended/).textContent).toContain('1');
    expect(tab(/Owes money/).textContent).toContain('1');
    expect(names()).toHaveLength(6);
    const dina = Array.from(root().querySelectorAll('.dk-table tbody tr')).find((r) => r.textContent.includes('Debtor Dina'));
    expect(dina?.textContent).toContain('400 EGP');
    expect(dina?.textContent).toContain('Active');
    expect(dina?.querySelector('[dir=ltr]')?.textContent).toMatch(/^A\d{8}$/);
  });

  it('tabs filter the rows and the table stays a real table with column headers', async () => {
    const rig = await gym();
    await toMembers(rig);
    await click(tab(/Owes money/));
    expect(names()).toEqual(['Debtor Dina']);
    expect(tab(/Owes money/).getAttribute('aria-pressed')).toBe('true');
    await click(tab(/Ended/));
    expect(names()).toEqual(['Old Omar']);
    await click(tab(/Ending soon/));
    expect(names()).toEqual(['Soon Sara']);
    expect(Array.from(root().querySelectorAll('th[scope=col]')).map((h) => h.textContent)).toEqual(['Member', 'Package', 'Status', 'Owes']);
  });

  it('searches by name, folds Arabic letters, and by phone and card', async () => {
    const rig = await gym();
    await toMembers(rig);
    const input = q<HTMLInputElement>('.dk-list-col input');
    await fill(input, 'احمد');
    expect(names()).toEqual(['أحمد علي']);
    expect(q('.dk-count').textContent).toBe('1 results');
    await fill(input, '0101111');
    expect(names()).toEqual(['Debtor Dina']);
    await fill(input, 'ahmed');
    expect(names()).toEqual(['Ahmed Fresh']);
    // the tab counts follow the search
    expect(tab(/All/).textContent).toContain('1');
    await fill(input, 'zzzz');
    expect(text()).toContain('No members match');
    expect(q('h1 .num').textContent).toBe('6');
  });

  it('is empty before the first member, with the F3 button', async () => {
    const rig = await makeRig();
    await toMembers(rig);
    expect(q('.state h2').textContent).toBe('Add your first member');
    await click(button(/New member/));
    expect(q('[role=dialog] h2').textContent).toBe('New member');
  });

  it('shows an error with a retry when the list cannot be read', async () => {
    const rig = await gym();
    const real = rig.store.read.bind(rig.store);
    let failing = true;
    vi.spyOn(rig.store, 'read').mockImplementation((sql, params) => (failing && sql.includes('FROM customers WHERE anonymized_at IS NULL') ? Promise.reject(new Error('x')) : real(sql, params)));
    await toMembers(rig);
    expect(q('.dk-list-col').textContent).toContain('This page could not load');
    failing = false;
    await click(button('Try again'));
    expect(names()).toHaveLength(6);
  });

  it('hostile names are text, long ones are cut with a title, bidi marks are gone', async () => {
    const rig = await makeRig();
    const evil = '<img src=x onerror=alert(1)>';
    await addMember(rig, evil);
    const long = 'Abdelrahman '.repeat(8).trim().slice(0, 80);
    await addMember(rig, long);
    await addMember(rig, 'bidi \u202Etxt\u200F\u2067 name');
    await toMembers(rig);
    expect(root().querySelector('img')).toBeNull();
    expect(names()).toContain(evil);
    expect(names()).toContain('bidi txt name');
    const cut = Array.from(root().querySelectorAll('.dk-table tbody th b')).find((b) => b.textContent === long);
    expect(cut?.getAttribute('title')).toBe(long);
    expect(cut?.getAttribute('dir')).toBeNull();
    expect(domDump()).not.toMatch(/[\u202A-\u202E\u200B-\u200F\u2066-\u2069\uFEFF\u061C]/);
  });

  it('works in Arabic: Arabic tabs, barcodes and phones left to right', async () => {
    const rig = await gym();
    await toMembers(rig, 'Owner', 'ar');
    expect(q('h1').textContent).toContain('الأعضاء');
    expect(tab(/عليه فلوس/).textContent).toContain('1');
    expect(root().querySelector('.dk-table .dk-code-s')?.getAttribute('dir')).toBe('ltr');
    expect(root().querySelector('[style]')).toBeNull();
  });
});

describe('the member panel', () => {
  it('opens the first member like the board, and any member on a click', async () => {
    const rig = await gym();
    await toMembers(rig);
    expect(q('.dk-panel h2').textContent).toBe(names()[0]);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'dina');
    const pick = q<HTMLButtonElement>('.dk-table tbody th button');
    await click(pick);
    const panel = q('.dk-panel');
    expect(panel.querySelector('h2')?.textContent).toBe('Debtor Dina');
    expect(panel.textContent).toContain('01011112222');
    expect(panel.querySelector('.dk-stats')?.textContent).toContain('400 EGP');
    expect(panel.querySelector('.badges')?.textContent).toContain('Active');
    expect(panel.querySelector('.badges')?.textContent).toContain('days left');
    expect(panel.textContent).toContain('Deleting a member hides their name, phone and photo');
  });

  it('the tabs show subscriptions, payments, attendance and notes', async () => {
    const rig = await gym();
    const m = await addMember(rig, 'Zed Zaki', { start: -3, days: 30, pay: 20_000 });
    await checkInCustomer(ctxFor(rig), { staff: { id: OWNER, name: 'Owner', role: 'owner', permissions: [], active: true } }, m.id);
    await toMembers(rig);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'zed');
    const body = (): string => q('#dk-mp-body').textContent;
    expect(body()).toContain('Plan 30');
    expect(body()).toContain('Paid 200 EGP');
    await click(button('Payments'));
    expect(body()).toContain('200 EGP');
    expect(body()).toContain('Cash');
    await click(button('Attendance'));
    expect(body()).toContain('Allowed');
    expect(q('.dk-stats').textContent).toContain('1');
    await click(button('Notes'));
    expect(body()).toContain('No notes.');
  });

  it('a row of the Today list opens that member in the panel', async () => {
    const rig = await gym();
    const m = await addMember(rig, 'Zed Zaki', { start: 0 });
    await checkInCustomer(ctxFor(rig), { staff: { id: OWNER, name: 'Owner', role: 'owner', permissions: [], active: true } }, m.id);
    await boot(rig);
    await click(button(/Zed Zaki/));
    expect(q('h1').textContent).toContain('Members');
    expect(q('.dk-panel h2').textContent).toBe('Zed Zaki');
  });
});

describe('the member form', () => {
  const open = async (): Promise<void> => {
    const rig = await makeRig();
    await toMembers(rig);
    await press('F3');
  };

  it('shows a message under the field for each error code and keeps the dialog open', async () => {
    await open();
    expect(document.activeElement).toBe(field('name'));
    await act(() => {
      q<HTMLFormElement>('[role=dialog] form').requestSubmit();
    });
    await settle();
    expect(q('#dk-mf-name-err').textContent).toBe('This is required.');
    expect(q('#dk-mf-name-err').getAttribute('role')).toBe('alert');
    expect(field('name').getAttribute('aria-invalid')).toBe('true');
    expect(field('name').getAttribute('aria-describedby')).toBe('dk-mf-name-err');

    await fill(field('name'), 'x'.repeat(81));
    await submitDialog();
    expect(q('#dk-mf-name-err').textContent).toBe('This is too long.');

    await fill(field('name'), 'Valid Name');
    await fill(field('phone'), '123');
    await submitDialog();
    expect(q('#dk-mf-phone-err').textContent).toBe('This value is not valid.');

    await fill(field('phone'), '');
    await fill(field('year'), '1800');
    await submitDialog();
    expect(q('#dk-mf-birth_year-err').textContent).toBe('This value is out of range.');

    await fill(field('year'), 'abcd');
    await submitDialog();
    expect(q('#dk-mf-birth_year-err').textContent).toBe('This value is not valid.');
    expect(root().querySelector('[role=dialog]')).not.toBeNull();

    await fill(field('notes'), 'n'.repeat(501));
    await fill(field('year'), '');
    await submitDialog();
    expect(q('#dk-mf-notes-err').textContent).toBe('This is too long.');
  });

  it('Esc cancels without saving', async () => {
    const rig = await makeRig();
    await toMembers(rig);
    await press('F3');
    await fill(field('name'), 'Nobody');
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(await rowsOf(rig, 'SELECT id FROM customers')).toEqual([]);
  });

  it('creates a member, shows the new card number and opens the member page', async () => {
    const rig = await makeRig();
    await toMembers(rig, 'Ana');
    await click(button(/New member/));
    await fill(field('name'), '  Mona   Said ');
    await fill(field('phone'), '٠١٠٠ ١٢٣ ٤٥٦٧');
    await click(q<HTMLInputElement>('input[name=dk-mf-gender][value=f]'));
    await fill(field('year'), '1995');
    await fill(field('notes'), 'knee injury');
    await submitDialog();
    expect(root().querySelector('[role=dialog]')).toBeNull();
    const notice = q('.dk-notice');
    expect(notice.textContent).toContain('Member added. Card number: A00000001');
    expect(q('.dk-panel h2').textContent).toBe('Mona Said');
    expect(q('.dk-panel').textContent).toContain('A00000001');
    expect(await rowsOf(rig, 'SELECT name, phone, gender, birth_year, notes, staff_id FROM customers')).toEqual([
      { name: 'Mona Said', phone: '01001234567', gender: 'f', birth_year: 1995, notes: 'knee injury', staff_id: ANA },
    ]);
  });

  it('edits a member: the form starts with their data, Enter saves', async () => {
    const rig = await gym();
    await toMembers(rig);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'dina');
    await click(button('Edit'));
    expect(field('name').value).toBe('Debtor Dina');
    expect(field('phone').value).toBe('01011112222');
    expect(q('[role=dialog] h2').textContent).toBe('Edit member');
    await fill(field('name'), 'Dina Renamed');
    await submitDialog();
    expect(q('.dk-notice').textContent).toContain('Changes saved.');
    expect(q('.dk-panel h2').textContent).toBe('Dina Renamed');
  });

  it('maps a write refusal to a short sentence', async () => {
    const rig = await makeRig();
    await toMembers(rig);
    await press('F3');
    await fill(field('name'), 'Mona');
    vi.spyOn(rig.store, 'write').mockRejectedValueOnce(new Error('sqlite: disk I/O error at /secret'));
    await submitDialog();
    expect(q('[role=dialog] [role=alert]').textContent).toBe('Something went wrong. Try again.');
    expect(domDump()).not.toContain('/secret');
  });
});

describe('archive and delete', () => {
  it('archives (with an undo) and unarchives', async () => {
    const rig = await gym();
    await toMembers(rig);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'dina');
    await click(button('Archive'));
    expect(q('.dk-notice').textContent).toContain('The member was archived.');
    expect(await rowsOf(rig, "SELECT name FROM customers WHERE archived_at IS NOT NULL")).toEqual([{ name: 'Debtor Dina' }]);
    // A search still finds an archived member (badged), so it can be unarchived later.
    expect(names()).toEqual(['Debtor Dina']);
    expect(q('.dk-list-col tbody').textContent).toContain('Archived');
    await click(button('Undo'));
    expect(names()).toEqual(['Debtor Dina']);
    expect(await rowsOf(rig, 'SELECT name FROM customers WHERE archived_at IS NOT NULL')).toEqual([]);
  });

  it('deleting needs the owner PIN for staff, then a confirmation with the board note', async () => {
    const rig = await gym();
    await toMembers(rig, 'Ana');
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'dina');
    await click(button('Delete member'));
    expect(q('[role=dialog] h2').textContent).toBe('Owner PIN needed');
    await ownerPin('000000');
    expect(q('[role=dialog] [role=alert]').textContent).toContain('Wrong PIN');
    await ownerPin();
    expect(q('[role=dialog] h2').textContent).toBe('Delete this member?');
    expect(q('[role=dialog]').textContent).toContain('Deleting a member hides their name, phone and photo; the money stays in the accounts.');
    await submitDialog();
    expect(root().querySelector('[role=dialog]')).toBeNull();
    const row = (await rowsOf(rig, "SELECT name, phone, anonymized_at FROM customers WHERE phone IS NULL AND name = 'Deleted customer'"))[0];
    expect(row?.anonymized_at).not.toBeNull();
    expect(names()).not.toContain('Debtor Dina');
    expect(domDump()).not.toContain('01011112222');
  });

  it('cancelling the owner PIN or the confirmation keeps the member', async () => {
    const rig = await gym();
    await toMembers(rig, 'Ana');
    await click(button('Delete member'));
    await click(button(/Cancel/));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await click(button('Delete member'));
    await ownerPin();
    await click(button(/Cancel/));
    expect(await rowsOf(rig, 'SELECT id FROM customers WHERE anonymized_at IS NOT NULL')).toEqual([]);
  });

  it('the owner confirms without a PIN', async () => {
    const rig = await gym();
    await toMembers(rig);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'nour');
    await click(button('Delete member'));
    expect(q('[role=dialog] h2').textContent).toBe('Delete this member?');
    await submitDialog();
    expect(q('.dk-notice').textContent).toContain('The member was deleted.');
  });

  it('a deleted member shows as "Deleted member" with no actions and no personal data', async () => {
    const rig = await gym();
    const gone = await addMember(rig, 'Gone Gamal', { start: 0, phone: '01099998888' });
    const actor = { staff: { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true } };
    await checkInCustomer(ctxFor(rig), actor, gone.id);
    const { anonymizeCustomer } = await import('../src/desksync/customers');
    await anonymizeCustomer(ctxFor(rig), actor, gone.id);
    await boot(rig);
    expect(text()).toContain('Deleted member');
    await click(button(/Deleted member/));
    const panel = q('.dk-panel');
    expect(panel.querySelector('h2')?.textContent).toBe('Deleted member');
    expect(panel.querySelector('.dk-panel-acts')).toBeNull();
    expect(panel.textContent).toContain('This member was deleted. The money stays in the accounts.');
    expect(domDump()).not.toContain('Gone Gamal');
    expect(domDump()).not.toContain('01099998888');
  });
});

describe('read-only', () => {
  it('lists and search work, every write is off', async () => {
    const rig = await gym();
    await rig.store.setMetaMany({ license: 'none', paired_at: String(Date.now() - 30 * 86_400_000) });
    await toMembers(rig, 'Ana');
    expect(names()).toHaveLength(6);
    await fill(q<HTMLInputElement>('.dk-list-col input'), 'dina');
    expect(names()).toEqual(['Debtor Dina']);
    for (const label of ['Edit', 'Archive', 'Delete member']) expect(button(label).disabled).toBe(true);
    expect(button(/New member/).disabled).toBe(true);
    expect(q('.dk-banner.err')).not.toBeNull();
  });
});

describe('table cells keep the page direction', () => {
  it('no th/td in a desk table carries dir=auto (Arabic page, Latin names)', async () => {
    const rig = await gym();
    await toMembers(rig, 'Owner', 'ar');
    const cells = Array.from(root().querySelectorAll('.dk-table th, .dk-table td'));
    expect(cells.length).toBeGreaterThan(0);
    for (const cell of cells) expect(cell.closest('[dir="auto"]')).toBeNull();
    expect(root().querySelector('.dk-table td .dk-ell bdi')).not.toBeNull();
  });
});
