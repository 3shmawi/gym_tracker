// W3a screens: the Cash page, the Expenses page, collecting a debt and refunding
// a payment from the member panel, and the "no shift" banner. Driven through the
// whole desk (DeskApp), with the real in-memory desk data underneath.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { openSession, openShift } from '../src/desksync/cash';
import { loadSettings } from '../src/desksync/settings';
import { ANA, ANA_PIN, addMember, button, click, ctxFor, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, rowsOf, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
});
afterEach(() => {
  unmount();
  vi.useRealTimers();
  vi.restoreAllMocks();
  document.querySelectorAll('.dk-print-host').forEach((el) => {
    el.remove();
  });
});

const owner = { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true };

async function boot(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn(as, as === 'Owner' ? OWNER_PIN : ANA_PIN);
}

const submitDialog = async (): Promise<void> => {
  await act(() => {
    q<HTMLFormElement>('[role=dialog] form').requestSubmit();
  });
  await settle();
};
const dialog = (): HTMLElement | null => root().querySelector<HTMLElement>('[role=dialog]');
const input = (selector: string): HTMLInputElement => q<HTMLInputElement>(selector);
const banner = (): HTMLElement | null => root().querySelector<HTMLElement>('[data-banner="no_shift"]');
/** The print host waits one frame (60 ms at most) before it calls the printer. */
const printed = (): Promise<void> => act(() => new Promise<void>((resolve) => setTimeout(resolve, 100)));
const closeButton = (): HTMLButtonElement => q<HTMLButtonElement>('.dk-close-btn');

async function toCash(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await boot(rig, as, lang);
  await click(button(lang === 'ar' ? 'الخزنة' : 'Cash'));
}

async function openedRig(float = 10_000): Promise<Rig> {
  const rig = await makeRig();
  await openShift(ctxFor(rig), { staff: owner }, float);
  return rig;
}

describe('the Cash page', () => {
  it('with no shift offers to open one; the dialog opens with Enter and shows the expected amount after', async () => {
    const rig = await makeRig();
    await toCash(rig);
    expect(text()).toContain('No shift is open');
    expect(root().querySelector('.dk-count')).toBeNull();
    await click(button('Open a shift'));
    expect(dialog()?.textContent).toContain('Open the shift');
    expect(input('#dk-amt-amount').value).toBe('0');
    await fill(input('#dk-amt-amount'), '100');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect((await openSession(rig.store, await loadSettings(rig.store)))?.float).toBe(10_000);
    expect(q('[data-testid="cash-expected"]').textContent).toBe('100 EGP');
    expect(text()).toContain('0 operations in this shift');
  });

  it('Esc cancels the open dialog and nothing is opened', async () => {
    const rig = await makeRig();
    await toCash(rig);
    await click(button('Open a shift'));
    expect(dialog()).not.toBeNull();
    await press('Escape');
    expect(dialog()).toBeNull();
    expect(await openSession(rig.store, await loadSettings(rig.store))).toBeNull();
  });

  it('starts the next float at what the last shift counted', async () => {
    const rig = await openedRig(5_000);
    await toCash(rig);
    await fill(input('#dk-cash-counted'), '50');
    await click(closeButton());
    await click(button('Open a shift'));
    expect(input('#dk-amt-amount').value).toBe('50');
  });

  it('shows the difference as you type, in words, and the alert sentence only over the setting', async () => {
    const rig = await openedRig();
    await toCash(rig);
    const status = (): string => q('.dk-diff').textContent;
    expect(status()).toContain('Type the amount');
    await fill(input('#dk-cash-counted'), '100');
    expect(q('.dk-diff').className).toContain('ok');
    expect(status()).toContain('Matches');
    await fill(input('#dk-cash-counted'), '90');
    expect(q('.dk-diff').className).toContain('short');
    expect(status()).toContain('−10');
    expect(status()).toContain('10 EGP short of the expected amount.');
    expect(status()).not.toContain('alert');
    await fill(input('#dk-cash-counted'), '40');
    expect(status()).toContain('60 EGP short');
    expect(status()).toContain('The owner gets an alert because the difference is over 50 EGP.');
    await fill(input('#dk-cash-counted'), '125.5');
    expect(q('.dk-diff').className).toContain('over');
    expect(status()).toContain('+25.5');
    expect(status()).toContain('25.50 EGP over the expected amount.');
  });

  it('closing needs a note when the count differs, and closing prints the report once', async () => {
    const rig = await openedRig();
    const print = vi.fn();
    rig.deps.print = print;
    await toCash(rig);
    expect(closeButton().disabled).toBe(true);
    await fill(input('#dk-cash-counted'), '40');
    expect(closeButton().disabled).toBe(false);
    await click(closeButton());
    expect(q('[role=alert]').textContent).toContain('Write a note');
    expect(print).not.toHaveBeenCalled();
    expect(await openSession(rig.store, await loadSettings(rig.store))).not.toBeNull();

    await fill(input('#dk-cash-note'), 'coins missing');
    await click(closeButton());
    await printed();
    expect(print).toHaveBeenCalledTimes(1);
    expect(await openSession(rig.store, await loadSettings(rig.store))).toBeNull();
    expect(q('.dk-notice').textContent).toContain('Shift closed');
    const [row] = await rowsOf(rig, "SELECT counted, expected, note FROM cash_session_events WHERE kind = 'closed'");
    expect(row).toEqual({ counted: 4_000, expected: 10_000, note: 'coins missing' });

    // The report was rendered outside the app, for the printer, then goes on afterprint.
    const sheet = document.querySelector('.dk-print-host .dk-shiftrep');
    expect(sheet?.textContent).toContain('Shift report');
    expect(sheet?.textContent).toContain('Iron Gym');
    expect(sheet?.textContent).toContain('coins missing');
    expect(sheet?.textContent).toContain('−60');
    window.dispatchEvent(new Event('afterprint'));
    expect(document.querySelector('.dk-print-host')).toBeNull();

    // The past shifts table has it, flagged: 60 is over the 50 EGP alert.
    const cells = Array.from(q('.dk-table.cash tbody tr').querySelectorAll('td')).map((c) => c.textContent.trim());
    expect(cells[1]).toBe('100 EGP');
    expect(cells[2]).toBe('40 EGP');
    expect(cells[3]).toContain('−60');
    expect(q('.dk-table.cash .dk-flag').getAttribute('aria-label')).toBe('Over the alert limit');
    // Back to "no shift".
    expect(text()).toContain('No shift is open');
  });

  it('a matching count closes with no note, and a small difference is not flagged', async () => {
    const rig = await openedRig();
    rig.deps.print = vi.fn();
    await toCash(rig);
    await fill(input('#dk-cash-counted'), '110');
    await fill(input('#dk-cash-note'), 'tip');
    await click(closeButton());
    expect(q('.dk-table.cash tbody tr').textContent).toContain('+10');
    expect(root().querySelector('.dk-table.cash .dk-flag')).toBeNull();
  });

  it('refuses a count that is not an amount', async () => {
    const rig = await openedRig();
    await toCash(rig);
    await fill(input('#dk-cash-counted'), 'abc');
    await click(closeButton());
    expect(q('[role=alert]').textContent).toContain('not valid');
    expect(await openSession(rig.store, await loadSettings(rig.store))).not.toBeNull();
  });

  it('lists the past shifts, or says there are none', async () => {
    const rig = await makeRig();
    await toCash(rig);
    expect(text()).toContain('No shift has been closed yet.');
  });

  it('a person without the cash permission goes through the owner PIN, for opening and for closing', async () => {
    const rig = await makeRig();
    await toCash(rig, 'Ana');
    await click(button('Open a shift'));
    expect(dialog()?.textContent).toContain('Opening or closing the cash');
    await fill(input('#dk-owner-pin'), OWNER_PIN);
    await submitDialog();
    expect(input('#dk-amt-amount')).not.toBeNull();
    await fill(input('#dk-amt-amount'), '20');
    await submitDialog();
    expect((await openSession(rig.store, await loadSettings(rig.store)))?.float).toBe(2_000);
    rig.deps.print = vi.fn();
    await fill(input('#dk-cash-counted'), '20');
    await click(closeButton());
    expect(dialog()?.textContent).toContain('Opening or closing the cash');
    await press('Escape');
    expect(await openSession(rig.store, await loadSettings(rig.store))).not.toBeNull();
    await click(closeButton());
    await fill(input('#dk-owner-pin'), OWNER_PIN);
    await submitDialog();
    expect(await openSession(rig.store, await loadSettings(rig.store))).toBeNull();
    const [row] = await rowsOf(rig, "SELECT staff_id FROM cash_session_events WHERE kind = 'closed'");
    expect(row).toEqual({ staff_id: ANA });
  });

  it('is in Arabic, right to left, with the words of the board', async () => {
    const rig = await openedRig();
    await toCash(rig, 'Owner', 'ar');
    expect(text()).toContain('المفروض يكون في الدرج');
    expect(text()).toContain('عدّيت كام؟');
    await fill(input('#dk-cash-counted'), '90');
    expect(q('.dk-diff').textContent.replace(/[\u2066-\u2069]/g, '')).toContain('ناقص 10 ج.م عن المتوقع.');
    expect(button('اقفل الوردية واطبع التقرير')).not.toBeNull();
  });

  it('read-only: nothing can be opened or closed', async () => {
    const rig = await makeRig({ license: 'trial', pairedAt: Date.now() - 20 * 86_400_000 });
    await toCash(rig);
    expect(button('Open a shift').disabled).toBe(true);
  });
});

describe('the no-shift banner', () => {
  it('shows on Today, Check-in and Members with the way to open a shift, and not elsewhere', async () => {
    const rig = await makeRig();
    await boot(rig);
    expect(banner()?.textContent).toContain('No shift is open');
    expect(banner()?.textContent).toContain("Cash isn't counted in a drawer.");
    await click(button('Check-in'));
    expect(banner()).not.toBeNull();
    await click(button('Members'));
    expect(banner()).not.toBeNull();
    await click(button('Settings'));
    expect(banner()).toBeNull();
    await click(button('Expenses'));
    expect(banner()).toBeNull();
    await click(button('Today'));
    await click(q<HTMLButtonElement>('[data-banner="no_shift"] button'));
    expect(q('h1').textContent).toContain('Cash');
    expect(banner()).toBeNull();
  });

  it('goes away once a shift is open and comes back when it is closed', async () => {
    const rig = await makeRig();
    await boot(rig);
    expect(banner()).not.toBeNull();
    await click(q<HTMLButtonElement>('[data-banner="no_shift"] button'));
    await click(button('Open a shift'));
    await submitDialog();
    await click(button('Today'));
    expect(banner()).toBeNull();
    await click(button('Cash'));
    rig.deps.print = vi.fn();
    await fill(input('#dk-cash-counted'), '0');
    await click(closeButton());
    await click(button('Today'));
    expect(banner()).not.toBeNull();
  });
});

describe('the Expenses page', () => {
  const rows = (): HTMLElement[] => Array.from(root().querySelectorAll<HTMLElement>('.dk-table.exp tbody tr'));

  it('records an expense from the form and lists it with the totals', async () => {
    const rig = await makeRig();
    await boot(rig);
    await click(button('Expenses'));
    expect(text()).toContain('No expenses in this period');
    input('#dk-exp-note');
    await act(() => {
      const select = q<HTMLSelectElement>('#dk-exp-category');
      select.value = 'rent';
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await fill(input('#dk-exp-amount'), '8000');
    await fill(input('#dk-exp-note'), 'December rent');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    expect(q('.dk-notice').textContent).toContain('Expense recorded');
    expect(rows()).toHaveLength(1);
    expect(rows()[0]?.textContent).toContain('December rent');
    expect(rows()[0]?.textContent).toContain('Rent');
    expect(rows()[0]?.textContent).toContain('8,000 EGP');
    expect(q('.dk-kpis').textContent).toContain('8,000 EGP');
    expect(q('.dk-kpis').textContent).toContain('Rent');
    expect(input('#dk-exp-amount').value).toBe('');
    const [row] = await rowsOf(rig, 'SELECT category, amount, paid_from_drawer, note, cash_session_id FROM expenses');
    expect(row).toEqual({ category: 'rent', amount: 800_000, paid_from_drawer: 1, note: 'December rent', cash_session_id: null });
  });

  it('stamps the open shift, and unticking the drawer box keeps it out of the drawer', async () => {
    const rig = await openedRig();
    await boot(rig);
    await click(button('Expenses'));
    await act(() => {
      input('#dk-exp-drawer').click();
    });
    await fill(input('#dk-exp-amount'), '12.5');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    const session = (await openSession(rig.store, await loadSettings(rig.store)))?.id;
    expect(await rowsOf(rig, 'SELECT amount, paid_from_drawer, cash_session_id FROM expenses')).toEqual([{ amount: 1_250, paid_from_drawer: 0, cash_session_id: session }]);
    expect(rows()[0]?.textContent).toContain('No');
  });

  it('shows what is wrong with the amount and writes nothing', async () => {
    const rig = await makeRig();
    await boot(rig);
    await click(button('Expenses'));
    await fill(input('#dk-exp-amount'), 'abc');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    expect(q('#dk-exp-amount-err').textContent).toContain('not valid');
    await fill(input('#dk-exp-amount'), '0');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    expect(q('#dk-exp-amount-err')).not.toBeNull();
    await fill(input('#dk-exp-amount'), '5');
    await fill(input('#dk-exp-note'), 'n'.repeat(501));
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    expect(q('#dk-exp-note-err').textContent).toContain('too long');
    expect(await rowsOf(rig, 'SELECT id FROM expenses')).toEqual([]);
  });

  it('voids an expense with a reason, and keeps it listed as voided', async () => {
    const rig = await makeRig();
    await boot(rig);
    await click(button('Expenses'));
    await fill(input('#dk-exp-amount'), '60');
    await fill(input('#dk-exp-note'), 'Cleaning stuff');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    await click(button('Void: Cleaning stuff'));
    expect(dialog()?.textContent).toContain('Void this expense?');
    await submitDialog();
    expect(q('#dk-action-err').textContent).toContain('required');
    await fill(input('#dk-action-reason'), 'entered twice');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect(rows()[0]?.textContent).toContain('Voided');
    expect(rows()[0]?.querySelector('button')).toBeNull();
    expect(q('.dk-kpis').textContent).toContain('0 EGP');
    const [row] = await rowsOf(rig, "SELECT kind, amount, note FROM expenses WHERE kind = 'expense_void'");
    expect(row).toEqual({ kind: 'expense_void', amount: 6_000, note: 'entered twice' });
  });

  it('the tabs change the period: today, this week (from Saturday) and this month', async () => {
    const wednesday = Date.UTC(2026, 11, 16, 10, 0, 0); // Dec 16, 12:00 in Cairo
    vi.setSystemTime(wednesday);
    const rig = await makeRig();
    const { recordExpense } = await import('../src/desksync/expenses');
    const ctx = ctxFor(rig);
    const spend = async (daysAgo: number, category: string, amount: number): Promise<void> => {
      vi.setSystemTime(wednesday - daysAgo * 86_400_000);
      await recordExpense(ctx, { staff: owner }, { category, amount, fromDrawer: false });
    };
    await spend(20, 'rent', 900_000); // Nov 26: last month
    await spend(5, 'utilities', 7_000); // Fri Dec 11: this month, before the week
    await spend(2, 'cleaning', 3_000); // Mon Dec 14: this week
    await spend(0, 'other', 1_000); // today
    vi.setSystemTime(wednesday);
    await boot(rig);
    await click(button('Expenses'));
    const tab = (name: string): HTMLButtonElement => {
      const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.seg button')).find((b) => b.textContent === name);
      if (found === undefined) throw new Error(`no tab ${name}`);
      return found;
    };
    expect(tab('Today').getAttribute('aria-pressed')).toBe('true');
    expect(rows()).toHaveLength(1);
    expect(q('.dk-kpis').textContent).toContain("Today's expenses");
    await click(tab('This week'));
    expect(tab('This week').getAttribute('aria-pressed')).toBe('true');
    expect(rows()).toHaveLength(2);
    expect(q('.dk-kpis').textContent).toContain('40 EGP');
    await click(tab('This month'));
    expect(rows()).toHaveLength(3);
    expect(q('.dk-kpis').textContent).toContain('110 EGP');
    expect(q('.dk-kpis').textContent).toContain('Electricity and water');
  });

  it('a person without the expenses permission needs the owner PIN to record, and without void to void', async () => {
    const rig = await makeRig();
    await boot(rig, 'Ana');
    await click(button('Expenses'));
    await fill(input('#dk-exp-amount'), '10');
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    expect(dialog()?.textContent).toContain('Recording an expense');
    await press('Escape');
    expect(await rowsOf(rig, 'SELECT id FROM expenses')).toEqual([]);
    await click(q<HTMLButtonElement>('.dk-exp-submit'));
    await fill(input('#dk-owner-pin'), OWNER_PIN);
    await submitDialog();
    expect(rows()).toHaveLength(1);
    await click(root().querySelector<HTMLButtonElement>('.dk-table.exp tbody button') ?? button('Void'));
    expect(dialog()?.textContent).toContain('Voiding an expense');
  });
});

describe('collecting a debt and refunding, in the member panel', () => {
  async function dina(): Promise<Rig> {
    const rig = await makeRig();
    await addMember(rig, 'Debtor Dina', { start: -1, days: 30, pay: 10_000 });
    return rig;
  }
  async function openPayments(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
    await boot(rig, as, lang);
    await click(button(lang === 'ar' ? 'الأعضاء' : 'Members'));
    await click(button(lang === 'ar' ? 'المدفوعات' : 'Payments'));
  }
  const collect = (): HTMLButtonElement => q<HTMLButtonElement>('.dk-debt-bar button');

  it('shows the debt with a Collect button only while there is one', async () => {
    const rig = await dina();
    await openPayments(rig);
    expect(q('.dk-debt-bar').textContent).toContain('Debt: 400 EGP');
    expect(collect().textContent).toBe('Collect');
    const own = q('#dk-mp-body').textContent;
    expect(own).toContain('Subscription');
    expect(own).toContain('100 EGP');
    expect(own).toContain('Owner');
  });

  it('Collect opens a dialog on the full debt with the four methods; Esc cancels, Enter collects', async () => {
    const rig = await dina();
    await openPayments(rig);
    await click(collect());
    expect(input('#dk-amt-amount').value).toBe('400');
    const chips = Array.from(q('[role=dialog]').querySelectorAll('.seg button')).map((b) => b.textContent);
    expect(chips).toEqual(['Cash', 'Card', 'Wallet', 'Transfer']);
    await press('Escape');
    expect(dialog()).toBeNull();
    expect(await rowsOf(rig, "SELECT id FROM payments WHERE kind = 'payment'")).toHaveLength(1);

    await click(collect());
    await click(Array.from(q('[role=dialog]').querySelectorAll<HTMLButtonElement>('.seg button')).find((b) => b.textContent === 'Wallet') as HTMLButtonElement);
    await fill(input('#dk-amt-amount'), '150');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect(q('.dk-notice').textContent).toContain('Payment collected: 150 EGP');
    expect(q('.dk-debt-bar').textContent).toContain('Debt: 250 EGP');
    expect(await rowsOf(rig, "SELECT amount, method FROM payments WHERE kind = 'payment' ORDER BY rowid")).toEqual([
      { amount: 10_000, method: 'cash' },
      { amount: 15_000, method: 'wallet' },
    ]);
    expect(q('#dk-mp-body').textContent).toContain('Debt payment');
  });

  it('refuses more than the debt and keeps the dialog open', async () => {
    const rig = await dina();
    await openPayments(rig);
    await click(collect());
    await fill(input('#dk-amt-amount'), '400.01');
    await submitDialog();
    expect(q('#dk-amt-amount-err').textContent).toContain('More than the amount due');
    expect(dialog()).not.toBeNull();
    await fill(input('#dk-amt-amount'), '400');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect(root().querySelector('.dk-debt-bar')).toBeNull();
  });

  it('refunds part of a payment: a reason is required, and the refund shows as minus, linked to its payment', async () => {
    const rig = await dina();
    await openPayments(rig);
    await click(q<HTMLButtonElement>('#dk-mp-body li .btn'));
    expect(dialog()?.textContent).toContain('Refund a payment');
    expect(input('#dk-amt-amount').value).toBe('100');
    await fill(input('#dk-amt-amount'), '30');
    await submitDialog();
    expect(q('#dk-amt-text-err').textContent).toContain('required');
    await fill(input('#dk-amt-text'), 'wrong person');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect(q('.dk-notice').textContent).toContain('Refunded: 30 EGP');
    const body = q('#dk-mp-body').textContent;
    expect(body).toContain('− 30 EGP');
    expect(body).toContain('for the payment of');
    expect(q('.dk-debt-bar').textContent).toContain('Debt: 430 EGP');
    expect(await rowsOf(rig, "SELECT amount, refund_of IS NOT NULL AS linked FROM payments WHERE kind = 'refund'")).toEqual([{ amount: 3_000, linked: 1 }]);
    // 70 EGP is left to refund; more is refused.
    await click(q<HTMLButtonElement>('#dk-mp-body li .btn'));
    expect(input('#dk-amt-amount').value).toBe('70');
    await fill(input('#dk-amt-amount'), '70.01');
    await fill(input('#dk-amt-text'), 'x');
    await submitDialog();
    expect(q('#dk-amt-amount-err')).not.toBeNull();
    await press('Escape');
  });

  it('a person without the permission needs the owner PIN, for both', async () => {
    const rig = await dina();
    await openPayments(rig, 'Ana');
    // Ana has `sell`: collecting needs no PIN.
    await click(collect());
    expect(dialog()?.textContent).toContain('Collect a payment');
    await press('Escape');
    // Refunding needs `void`: the owner PIN comes first.
    await click(q<HTMLButtonElement>('#dk-mp-body li .btn'));
    expect(dialog()?.textContent).toContain('Refunding a payment');
    await press('Escape');
    expect(await rowsOf(rig, "SELECT id FROM payments WHERE kind = 'refund'")).toEqual([]);
  });

  it('in Arabic the dialogs and the board words are there', async () => {
    const rig = await dina();
    await openPayments(rig, 'Owner', 'ar');
    expect(q('.dk-debt-bar').textContent.replace(/[\u2066-\u2069]/g, '')).toContain('عليه 400 ج.م');
    await click(collect());
    expect(dialog()?.textContent).toContain('تحصيل دفعة');
    expect(Array.from(q('[role=dialog]').querySelectorAll('.seg button')).map((b) => b.textContent)).toEqual(['كاش', 'كارت', 'محفظة', 'تحويل']);
  });
});
