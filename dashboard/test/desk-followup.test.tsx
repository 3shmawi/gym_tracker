import { useState } from 'preact/hooks';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import type { PageEnv } from '../src/desk/pageEnv';
import { FollowupPage } from '../src/desk/FollowupPage';
import { PERMISSIONS, type StaffRow } from '../src/desksync/staff';
import { saveSettings } from '../src/desksync/settings';
import { addMember, click, ctxFor, makeRig, mount, OWNER, q, root, rowsOf, settle, show, text, unmount, ANA, type Rig } from './deskHarness';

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
    remindUnlocked: unlocked,
  };
  return <FollowupPage env={env} />;
}

async function open(rig: Rig, options: { staff?: StaffRow; approve?: boolean; readOnly?: boolean; unlocked?: boolean; lang?: 'en' | 'ar' } = {}): Promise<Calls> {
  const calls: Calls = { asked: [], notified: [], opened: [] };
  await show(<Host rig={rig} staff={options.staff ?? owner} approve={options.approve ?? true} readOnly={options.readOnly ?? false} unlocked={options.unlocked ?? false} calls={calls} />, options.lang ?? 'en');
  return calls;
}

/** Sara ends in 3 days (a mobile), Omar ends in 2 days (no phone), Lina ended 3 days ago, Hady owes. */
async function gym(): Promise<Rig> {
  const rig = await makeRig();
  await addMember(rig, 'Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000, pkg: 'Monthly' });
  await addMember(rig, 'Omar Nabil', { start: -28, days: 30, pay: 50_000, pkg: 'Monthly' });
  await addMember(rig, 'Lina Samy', { phone: '01112345678', start: -14, days: 10, pay: 50_000, pkg: 'Short' });
  await addMember(rig, 'Hady Fouad', { phone: '01212345678', start: -2, days: 30, pay: 10_000, pkg: 'Monthly' });
  return rig;
}

const rowOf = (name: string): HTMLElement => {
  const found = Array.from(root().querySelectorAll<HTMLElement>('tbody tr')).find((r) => r.textContent.includes(name));
  if (found === undefined) throw new Error(`no row for ${name}`);
  return found;
};
const btn = (row: HTMLElement, label: RegExp): HTMLButtonElement => {
  const found = Array.from(row.querySelectorAll<HTMLButtonElement>('button')).find((b) => label.test(b.getAttribute('aria-label') ?? b.textContent));
  if (found === undefined) throw new Error(`no button ${label.source}`);
  return found;
};
const chip = (label: RegExp): HTMLButtonElement => {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.dk-tabs-s button')).find((b) => label.test(b.textContent));
  if (found === undefined) throw new Error(`no chip ${label.source}`);
  return found;
};
const reminders = (rig: Rig) => rowsOf(rig, 'SELECT list, channel, subscription_id FROM reminders');

describe('Follow-up page', () => {
  it('lists the members ending soon with their counts', async () => {
    const rig = await gym();
    await open(rig);
    expect(q('h1').textContent).toBe('Follow-up');
    expect(chip(/Ending soon/).textContent).toContain('2');
    expect(chip(/Ended/).textContent).toContain('1');
    expect(chip(/Owes/).textContent).toContain('1');
    const names = Array.from(root().querySelectorAll('tbody tr')).map((r) => r.textContent);
    expect(names.some((n) => n.includes('Sara Ali'))).toBe(true);
    expect(names.some((n) => n.includes('Lina'))).toBe(false);
  });

  it('WhatsApp opens the chat with the rendered text and then marks the row', async () => {
    const rig = await gym();
    const calls = await open(rig);
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(rig.whatsapp.calls).toHaveLength(1);
    expect(rig.whatsapp.calls[0]?.digits).toBe('201012345678');
    expect(rig.whatsapp.calls[0]?.text).toContain('Sara Ali');
    expect(rig.whatsapp.calls[0]?.text).not.toContain('{');
    expect(await reminders(rig)).toMatchObject([{ list: 'expiring', channel: 'whatsapp' }]);
    expect(calls.notified).toHaveLength(1);
    // The row moved out of "Not contacted".
    expect(text()).not.toContain('Sara Ali');
    await click(chip(/^Contacted/));
    expect(text()).toContain('Sara Ali');
  });

  it('a failed open writes no mark', async () => {
    const rig = await gym();
    rig.whatsapp.fail = true;
    const calls = await open(rig);
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(await reminders(rig)).toHaveLength(0);
    expect(calls.notified).toEqual(['Could not open WhatsApp. Nothing was marked.']);
  });

  it('a member without a mobile has no WhatsApp button, only Mark contacted', async () => {
    const rig = await gym();
    await open(rig);
    const row = rowOf('Omar Nabil');
    expect(row.textContent).toContain('No mobile number');
    await click(btn(row, /Mark contacted/));
    expect(await reminders(rig)).toMatchObject([{ list: 'expiring', channel: 'other' }]);
    expect(rig.whatsapp.calls).toHaveLength(0);
  });

  it('uses a saved template', async () => {
    const rig = await gym();
    await saveSettings(ctxFor(rig), { staff: owner }, { wa_templates: { expiring: 'Hello {name}!' } });
    await open(rig);
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(rig.whatsapp.calls[0]?.text).toBe('Hello Sara Ali!');
  });

  it('staff without remind need the owner PIN, once per action', async () => {
    const rig = await gym();
    const calls = await open(rig, { staff: ana(['sell']), approve: false });
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(calls.asked).toEqual(['remind']);
    expect(rig.whatsapp.calls).toHaveLength(0);
    expect(await reminders(rig)).toHaveLength(0);
  });

  it('staff unlocked by the owner PIN can mark', async () => {
    const rig = await gym();
    const calls = await open(rig, { staff: ana(['sell']), unlocked: true });
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(calls.asked).toEqual([]);
    expect(await reminders(rig)).toHaveLength(1);
  });

  it('read-only: WhatsApp opens, nothing is written, Mark is disabled', async () => {
    const rig = await gym();
    await open(rig, { readOnly: true });
    expect(btn(rowOf('Sara Ali'), /Mark contacted/).disabled).toBe(true);
    await click(btn(rowOf('Sara Ali'), /WhatsApp to/));
    expect(rig.whatsapp.calls).toHaveLength(1);
    expect(await reminders(rig)).toHaveLength(0);
  });

  it('keys: W opens WhatsApp for the highlighted row, M marks', async () => {
    const rig = await gym();
    await open(rig);
    // Omar (no mobile) is first; the arrow moves to Sara.
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowDown', bubbles: true, cancelable: true }));
    });
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'w', bubbles: true, cancelable: true }));
    });
    await settle();
    await settle();
    expect(rig.whatsapp.calls).toHaveLength(1);
    expect(rig.whatsapp.calls[0]?.digits).toBe('201012345678');
    await act(() => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'm', bubbles: true, cancelable: true }));
    });
    await settle();
    await settle();
    expect(await reminders(rig)).toHaveLength(2);
  });

  it('the debt list and the empty states', async () => {
    const rig = await gym();
    await open(rig);
    await click(chip(/Owes/));
    expect(text()).toContain('Hady Fouad');
    await click(btn(rowOf('Hady Fouad'), /WhatsApp to/));
    expect(await reminders(rig)).toMatchObject([{ list: 'debt', channel: 'whatsapp', subscription_id: null }]);
    await click(chip(/Ended/));
    await click(btn(rowOf('Lina Samy'), /Mark contacted/));
    await settle();
    expect(root().querySelectorAll('tbody tr')).toHaveLength(0);
  });

  it('is in Arabic', async () => {
    const rig = await gym();
    await open(rig, { lang: 'ar' });
    expect(q('h1').textContent).toBe('المتابعة');
  });

  it('shows an empty desk', async () => {
    const rig = await makeRig();
    await open(rig);
    expect(text()).toContain('No one ends this week');
  });
});
