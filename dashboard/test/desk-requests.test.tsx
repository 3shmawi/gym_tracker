import { useState } from 'preact/hooks';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { PageEnv } from '../src/desk/pageEnv';
import { RequestsPage } from '../src/desk/RequestsPage';
import { DeskApiError } from '../src/desksync/api';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { addMember, button, click, ctxFor, fill, makeRig, mount, OWNER, q, root, show, text, unmount, ANA, type Rig } from './deskHarness';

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
const ana = (permissions: StaffRow['permissions']): StaffRow => ({ id: ANA, name: 'Ana', role: 'staff', permissions, active: true });

interface Calls {
  asked: string[];
  notified: string[];
  opened: string[];
}

function Host({ rig, staff, approve, readOnly, unlocked, calls }: { rig: Rig; staff: StaffRow; approve: boolean; readOnly: boolean; unlocked: boolean; calls: Calls }) {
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
      setVersion((n) => n + 1);
    },
    notify: (message) => {
      calls.notified.push(message);
    },
    openMember: (id) => {
      calls.opened.push(id);
    },
    sell: () => undefined,
    openSettings: () => undefined,
    newMember: () => undefined,
    editMember: () => undefined,
    gymName: 'Iron Gym',
    remindUnlocked: false,
    requestsUnlocked: unlocked,
  };
  return <RequestsPage env={env} />;
}

async function open(rig: Rig, options: { staff?: StaffRow; approve?: boolean; readOnly?: boolean; unlocked?: boolean; lang?: 'en' | 'ar' } = {}): Promise<Calls> {
  const calls: Calls = { asked: [], notified: [], opened: [] };
  await show(<Host rig={rig} staff={options.staff ?? owner} approve={options.approve ?? true} readOnly={options.readOnly ?? false} unlocked={options.unlocked ?? false} calls={calls} />, options.lang ?? 'en');
  return calls;
}

const NOW = Date.now();

async function request(rig: Rig, customerId: string, n: number, over: Record<string, unknown> = {}): Promise<string> {
  const requestId = `0194a1b2-0000-7000-8000-00000000d${n.toString().padStart(3, '0')}`;
  await rig.store.applyPulled([
    {
      table: 'member_requests',
      row: {
        id: requestId,
        customer_id: customerId,
        kind: 'renew',
        status: 'pending',
        created_at: NOW - 3_600_000,
        updated_at: NOW - 3_600_000,
        closed_at: null,
        package_id: 'p',
        package_name: 'Monthly',
        price: 50_000,
        method: 'transfer',
        payer: 'Mona Kamal',
        reference: 'REF-9',
        subscription_id: null,
        reason: null,
        decided_by: null,
        decided_at: null,
        decline_reason: null,
        checking_note: null,
        fail_code: null,
        close_note: null,
        done_at: null,
        server_seq: n,
        ...over,
      },
    },
  ]);
  return requestId;
}

async function gym(): Promise<{ rig: Rig; sara: string; omar: string }> {
  const rig = await makeRig();
  const sara = await addMember(rig, 'Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000, pkg: 'Monthly' });
  const omar = await addMember(rig, 'Omar Nabil', { start: -28, days: 30, pay: 50_000, pkg: 'Monthly' });
  return { rig, sara: sara.id, omar: omar.id };
}

const rows = (): HTMLElement[] => Array.from(root().querySelectorAll<HTMLElement>('[data-row]'));
const panel = (): HTMLElement => q('[data-testid=dk-req-panel]');
const inPanel = (label: RegExp): HTMLButtonElement => {
  const found = Array.from(panel().querySelectorAll<HTMLButtonElement>('button')).find((b) => label.test(b.textContent));
  if (found === undefined) throw new Error(`no button ${label.source}`);
  return found;
};
const dialog = (): HTMLElement => q('[role=dialog]');

describe('Requests page', () => {
  it('lists the open requests with the oldest first, and shows the panel of the first', async () => {
    const { rig, sara, omar } = await gym();
    await request(rig, omar, 2, { created_at: NOW - 60_000 });
    await request(rig, sara, 1, { created_at: NOW - 3_600_000 });
    await open(rig);
    expect(q('h1').textContent).toBe('Member requests');
    expect(rows().map((r) => r.textContent)).toEqual([expect.stringContaining('Sara Ali'), expect.stringContaining('Omar Nabil')]);
    expect(panel().textContent).toContain('Sara Ali');
    expect(panel().textContent).toContain('Mona Kamal');
    expect(panel().textContent).toContain('REF-9');
    expect(panel().textContent).toContain('Monthly');
  });

  it('shows the empty state and the closed tab', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1, { status: 'declined', decline_reason: 'No payment seen', closed_at: NOW - 60_000 });
    await open(rig);
    expect(text()).toContain('No requests waiting');
    await click(button('Closed'));
    expect(rows()).toHaveLength(1);
    expect(panel().textContent).toContain('No payment seen');
  });

  it('flags a reference used before', async () => {
    const { rig, sara, omar } = await gym();
    await request(rig, sara, 1, { reference: 'DUP-1', created_at: NOW - 2 * 86_400_000 });
    await request(rig, omar, 2, { reference: 'DUP-1' });
    await open(rig);
    await click(rows()[1] as HTMLElement);
    expect(panel().textContent).toContain('Reference already used on');
  });

  it('accept asks to confirm, then sends the decision with the staff row', async () => {
    const { rig, sara } = await gym();
    const id = await request(rig, sara, 1);
    const calls = await open(rig);
    await click(inPanel(/^Accept/));
    expect(dialog().textContent).toContain('Check the transfer');
    await click(Array.from(dialog().querySelectorAll('button')).find((b) => b.textContent.startsWith('Accept')) as HTMLElement);
    expect(rig.decisions.calls).toEqual([{ request_id: id, staff_id: OWNER, decision: 'accept', text: null }]);
    expect(calls.notified).toContain('Request accepted.');
  });

  it('decline needs a reason and sends it', async () => {
    const { rig, sara } = await gym();
    const id = await request(rig, sara, 1);
    await open(rig);
    await click(inPanel(/^Decline/));
    const submit = Array.from(dialog().querySelectorAll('button')).find((b) => b.textContent.startsWith('Decline')) as HTMLElement;
    await click(submit);
    expect(rig.decisions.calls).toHaveLength(0);
    expect(dialog().textContent).toContain('required');
    await fill(q<HTMLInputElement>('#dk-action-reason'), 'Transfer not received');
    await click(submit);
    expect(rig.decisions.calls).toEqual([{ request_id: id, staff_id: OWNER, decision: 'decline', text: 'Transfer not received' }]);
  });

  it('says so when someone else decided first, and keeps the dialog open', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    rig.decisions.error = new DeskApiError(409, 'already_decided');
    await open(rig);
    await click(inPanel(/^Accept/));
    await click(Array.from(dialog().querySelectorAll('button')).find((b) => b.textContent.startsWith('Accept')) as HTMLElement);
    expect(dialog().textContent).toContain('Someone already decided');
  });

  it('staff without requests need the owner PIN; a refusal answers nothing', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    const calls = await open(rig, { staff: ana(['sell', 'subscribe']), approve: false });
    await click(inPanel(/^Accept/));
    expect(calls.asked).toEqual(['requests']);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(rig.decisions.calls).toHaveLength(0);
  });

  it('staff unlocked by the owner PIN are not asked again', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1, { kind: 'freeze', subscription_id: 'x', package_name: null, price: null, method: null, payer: null, reference: null });
    const calls = await open(rig, { staff: ana(['sell']), unlocked: true });
    await click(inPanel(/^Accept/));
    expect(calls.asked).toEqual([]);
    expect(dialog().textContent).toContain('freeze');
  });

  it('offline: the answer buttons are disabled with "Needs internet", WhatsApp still works', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    await open(rig);
    expect(inPanel(/^Accept/).disabled).toBe(true);
    expect(inPanel(/^Decline/).disabled).toBe(true);
    expect(panel().textContent).toContain('Needs internet');
    await click(inPanel(/WhatsApp/));
    expect(rig.whatsapp.calls).toHaveLength(1);
    expect(rig.whatsapp.calls[0]?.digits).toBe('201012345678');
    expect(rig.whatsapp.calls[0]?.text).toContain('Sara Ali');
  });

  it('read-only: nothing can be answered', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    await open(rig, { readOnly: true });
    expect(inPanel(/^Accept/).disabled).toBe(true);
  });

  it('a member without a mobile has no WhatsApp or call; the call link is a tel: link otherwise', async () => {
    const { rig, sara, omar } = await gym();
    await request(rig, sara, 1, { created_at: NOW - 2 * 3_600_000 });
    await request(rig, omar, 2);
    await open(rig);
    expect(panel().querySelector('a[href^="tel:"]')?.getAttribute('href')).toBe('tel:+201012345678');
    await click(rows()[1] as HTMLElement);
    expect(panel().querySelector('a[href^="tel:"]')).toBeNull();
    expect(Array.from(panel().querySelectorAll('button')).some((b) => /WhatsApp/.test(b.textContent))).toBe(false);
  });

  it('shows an accepted request as waiting for this desk, and a failed one with the reason', async () => {
    const { rig, sara, omar } = await gym();
    await request(rig, sara, 1, { status: 'accepted', created_at: NOW - 2 * 3_600_000 });
    await request(rig, omar, 2, { status: 'failed', fail_code: 'price_changed' });
    await open(rig);
    expect(panel().textContent).toContain('applies it at the next sync');
    await click(rows()[1] as HTMLElement);
    expect(panel().textContent).toContain('the package price changed');
    expect(panel().querySelector('button.pri')).toBeNull();
  });

  it('opens the member', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    const calls = await open(rig);
    await click(inPanel(/Open member/));
    expect(calls.opened).toEqual([sara]);
  });

  it('works in Arabic', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1);
    await open(rig, { lang: 'ar' });
    expect(q('h1').textContent).toBe('طلبات الأعضاء');
    expect(panel().textContent).toContain('تجديد');
  });

  it('shows hostile text as plain text', async () => {
    const { rig, sara } = await gym();
    await request(rig, sara, 1, { payer: '<img src=x onerror=alert(1)>', reference: 'A-1' });
    await open(rig);
    expect(panel().querySelector('img')).toBeNull();
    expect(panel().textContent).toContain('<img src=x onerror=alert(1)>');
  });
});
