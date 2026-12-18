import type { SupabaseClient } from '@supabase/supabase-js';
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { DeskOwnerPage } from '../src/desk-owner/DeskOwnerPage';
import { PairingCodeCard, clock } from '../src/desk-owner/PairingCodeCard';
import { DeskOwnerRepository, toPairingCode } from '../src/desk-owner/api';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import type { ManagedGym } from '../src/gyms/gyms';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const DESK_ID = 'f0000000-0000-4000-8000-000000000001';
const NOW = new Date('2026-12-13T10:00:00Z');
const gym: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };

const deskRow = (over: Record<string, unknown> = {}) => ({
  id: DESK_ID,
  device_name: 'Reception PC',
  status: 'active',
  paired_at: '2026-12-01T09:00:00+00:00',
  retired_at: null,
  revoked_at: null,
  last_seen_at: new Date(NOW.getTime() - 2 * 60_000).toISOString().replace('Z', '+00:00'),
  chain_seq: 4,
  held: 0,
  rejected: 0,
  blocked: 0,
  ...over,
});

type Answer = { data?: unknown; error?: unknown };
/** A scripted server: each name has a queue of answers (the last one repeats). */
function server(script: Record<string, Answer[]>) {
  const queues = Object.fromEntries(Object.entries(script).map(([k, v]) => [k, [...v]]));
  const rpc = vi.fn((...[name]: [string, Record<string, unknown>]) => {
    const queue = queues[name] ?? [{ data: null }];
    const answer = queue.length > 1 ? (queue.shift() as Answer) : (queue[0] as Answer);
    return Promise.resolve({ data: answer.data ?? null, error: answer.error ?? null });
  });
  return { rpc, repo: new DeskOwnerRepository({ rpc } as unknown as SupabaseClient) };
}
const code = (c = 'K7QMR2XD') => ({ data: { code: c, expires_at: '2026-12-13T10:10:00+00:00' } });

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
});

const flush = () => act(async () => { await Promise.resolve(); });
async function settle() {
  for (let i = 0; i < 4; i++) await flush();
}
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await settle();
}
const q = (selector: string) => host.querySelector<HTMLElement>(selector);
function m(selector: string): HTMLElement {
  const el = host.querySelector<HTMLElement>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
const text = () => host.textContent;
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
const tick = (ms: number) => act(() => { vi.advanceTimersByTime(ms); });
const page = (repo: DeskOwnerRepository, online = true) => <DeskOwnerPage gym={gym} desk={repo} online={online} />;
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];

describe('Desk page: status', () => {
  it('shows the PC, that it works, the last sync as relative time and when it was connected', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }] });
    await mount(page(s.repo));
    expect(s.rpc).toHaveBeenCalledWith('gym_desk_status', { p_gym_id: GYM_ID });
    expect(m('h1').textContent).toBe('Front desk');
    expect(m('[data-testid=desk-state]').textContent).toContain('Working');
    expect(m('[data-testid=desk-sync]').textContent).toBe('Last sync 2 minutes ago');
    expect(m('[data-testid=desk-device-name]').textContent).toBe('Reception PC');
    expect(text()).toContain('1 Dec 2026');
    expect(q('[data-testid=desk-held]')).toBeNull();
    expect(m('[data-testid=desk-move]').textContent).toBe('Move to a new PC');
    expect(m('[data-testid=desk-lock]').textContent).toBe('Lock this PC (stolen or lost)');
  });
  it('says so when the PC never synced, and shows the held records', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow({ last_seen_at: null, held: 3 })] }] });
    await mount(page(s.repo));
    expect(m('[data-testid=desk-sync]').textContent).toBe('Not synced yet');
    expect(m('[data-testid=desk-held]').textContent).toBe('3');
  });
  it('keeps the relative time fresh while the page stays open', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }] });
    await mount(page(s.repo));
    await tick(180_000);
    expect(m('[data-testid=desk-sync]').textContent).toBe('Last sync 5 minutes ago');
  });
  it('has no desk: says so and offers to set it up', async () => {
    const s = server({ gym_desk_status: [{ data: [] }] });
    await mount(page(s.repo));
    expect(m('[data-testid=desk-none]').textContent).toContain(en('owd.noneTitle'));
    expect(m('[data-testid=desk-setup]').textContent).toBe('Set up the desk');
    expect(q('[data-testid=desk-lock]')).toBeNull();
  });
  it('a locked or moved PC is not a desk in use', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow({ status: 'revoked' }), deskRow({ id: 'f0000000-0000-4000-8000-000000000002', status: 'retired' })] }] });
    await mount(page(s.repo));
    expect(q('[data-testid=desk-none]')).not.toBeNull();
  });
  it('loading, then an error with a retry that loads again', async () => {
    const s = server({ gym_desk_status: [{ error: { code: 'XX000', message: 'boom' } }, { data: [deskRow()] }] });
    await mount(page(s.repo));
    expect(text()).toContain(en('state.errorTitle'));
    await click(m('button.btn.pri'));
    expect(q('[data-testid=desk-status]')).not.toBeNull();
    expect(s.rpc.mock.calls.filter(([n]) => n === 'gym_desk_status')).toHaveLength(2);
  });
  it('shows the loading state first', async () => {
    const never = vi.fn(() => new Promise<never>(() => undefined));
    await mount(page(new DeskOwnerRepository({ rpc: never } as unknown as SupabaseClient)));
    expect(q('[aria-busy=true]')).not.toBeNull();
  });
  it('offline: the buttons are disabled', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }] });
    await mount(page(s.repo, false));
    expect((m('[data-testid=desk-move]') as HTMLButtonElement).disabled).toBe(true);
    expect((m('[data-testid=desk-lock]') as HTMLButtonElement).disabled).toBe(true);
    await mount(<DeskOwnerPage gym={gym} desk={server({ gym_desk_status: [{ data: [] }] }).repo} online={false} />);
    expect((m('[data-testid=desk-setup]') as HTMLButtonElement).disabled).toBe(true);
  });
  it('writes it in Arabic', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }] });
    await mount(page(s.repo), 'ar');
    expect(m('h1').textContent).toBe('الريسبشن');
    expect(m('[data-testid=desk-state]').textContent).toContain('شغال');
    expect(m('[data-testid=desk-move]').textContent).toBe('نقل لجهاز جديد');
    expect(m('[data-testid=desk-lock]').textContent).toBe('اقفل الجهاز ده (اتسرق / ضاع)');
  });
});

describe('Desk page: the code for a new PC', () => {
  it('shows the code as XXXX-XXXX with a countdown from 10:00', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [code()] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-move]'));
    expect(s.rpc).toHaveBeenCalledWith('desk_pairing_create', { p_gym_id: GYM_ID });
    expect(m('[data-testid=pairing-code-text]').textContent).toBe('K7QM-R2XD');
    expect(m('[data-testid=pairing-code-hint]').textContent).toBe('Type it in the program on the new PC · 10:00 left');
    await tick(19_000);
    expect(m('[data-testid=pairing-code-hint]').textContent).toContain('9:41 left');
    await tick(60_000);
    expect(m('[data-testid=pairing-code-hint]').textContent).toContain('8:41 left');
  });
  it('writes the hint in Arabic as the board says', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [code()] });
    await mount(page(s.repo), 'ar');
    await click(m('[data-testid=desk-move]'));
    await tick(19_000);
    expect(m('[data-testid=pairing-code-hint]').textContent).toBe('اكتبه في البرنامج على الكمبيوتر الجديد · باقي 9:41');
  });
  it('at 0 the code is gone and a new one is offered', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [code(), code('AAAA2222')] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-move]'));
    await tick(599_000);
    expect(q('[data-testid=pairing-code]')).not.toBeNull();
    await tick(1_000);
    expect(q('[data-testid=pairing-code]')).toBeNull();
    expect(m('[data-testid=pairing-expired]').textContent).toContain(en('owd.codeExpiredTitle'));
    expect(text()).not.toContain('K7QM');
    await click(m('[data-testid=pairing-expired] button'));
    expect(m('[data-testid=pairing-code-text]').textContent).toBe('AAAA-2222');
    expect(m('[data-testid=pairing-code-hint]').textContent).toContain('10:00 left');
  });
  it('a clock that is wrong does not change the 10 minutes', async () => {
    const wrong = { data: { code: 'K7QMR2XD', expires_at: '2020-01-01T00:00:00+00:00' } };
    const s = server({ gym_desk_status: [{ data: [] }], desk_pairing_create: [wrong] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-setup]'));
    expect(m('[data-testid=pairing-code-hint]').textContent).toContain('10:00 left');
  });
  it('copies the code, and says when it could not', async () => {
    const writeText = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true });
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [code()] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-move]'));
    const copy = [...host.querySelectorAll('button')].find((b) => b.textContent === en('owd.codeCopy')) as HTMLElement;
    await click(copy);
    expect(writeText).toHaveBeenCalledWith('K7QM-R2XD');
    expect(text()).toContain(en('owd.codeCopied'));
    writeText.mockImplementationOnce(() => Promise.reject(new Error('denied')));
    await click(copy);
    expect(text()).toContain(en('owd.codeCopyFailed'));
  });
  it('a failed code shows an error and no code', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [{ error: { code: '42501', message: 'not allowed' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-move]'));
    expect(q('[data-testid=pairing-code]')).toBeNull();
    expect(q('[role=alert]')?.textContent).toContain(en('owd.errForbidden'));
  });
  it('a code of the wrong length is refused: nothing is shown', async () => {
    for (const bad of ['SHORT', 'K7QMR2XDK7QM', 'k7qmr2xd', 'K7QM-R2X', '<script>']) {
      const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_pairing_create: [{ data: { code: bad, expires_at: '2026-12-13T10:10:00+00:00' } }] });
      await mount(page(s.repo));
      await click(m('[data-testid=desk-move]'));
      expect(q('[data-testid=pairing-code]'), bad).toBeNull();
      expect(q('[role=alert]')?.textContent, bad).toContain(en('owd.errServer'));
    }
    expect(() => toPairingCode({ code: 'SHORT', expires_at: '2026-12-13T10:10:00+00:00' })).toThrow();
  });
  it('the countdown clock reads m:ss and never goes below 0:00', () => {
    expect(clock(600_000)).toBe('10:00');
    expect(clock(581_000)).toBe('9:41');
    expect(clock(1)).toBe('0:01');
    expect(clock(0)).toBe('0:00');
    expect(clock(-5000)).toBe('0:00');
  });
  it('the card stops its timer when it goes away', async () => {
    const clear = vi.spyOn(globalThis, 'clearInterval');
    await mount(<PairingCodeCard code={toPairingCode({ code: 'K7QMR2XD', expires_at: '2026-12-13T10:10:00+00:00' })} startedAt={Date.now()} online busy={false} onNew={() => undefined} />);
    await act(() => { render(null, host); });
    expect(clear).toHaveBeenCalled();
  });
});

describe('Desk page: lock the PC (stolen or lost)', () => {
  const ready = () => server({ gym_desk_status: [{ data: [deskRow()] }, { data: [deskRow({ status: 'revoked' })] }], desk_revoke: [{ data: null }] });

  it('asks first, with a clear warning; Cancel changes nothing', async () => {
    const s = ready();
    await mount(page(s.repo));
    await click(m('[data-testid=desk-lock]'));
    const dialog = m('[role=dialog]');
    expect(dialog.textContent).toContain(en('owd.lockTitle'));
    expect(dialog.textContent).toContain(en('owd.lockBody'));
    expect(m('[data-testid=lock-device]').textContent).toBe('Reception PC');
    expect(s.rpc.mock.calls.some(([n]) => n === 'desk_revoke')).toBe(false);
    await click([...dialog.querySelectorAll('button')].find((b) => b.textContent === en('owd.lockCancel')) as HTMLElement);
    expect(q('[role=dialog]')).toBeNull();
    expect(s.rpc.mock.calls.some(([n]) => n === 'desk_revoke')).toBe(false);
  });
  it('Escape closes the dialog without locking', async () => {
    const s = ready();
    await mount(page(s.repo));
    await click(m('[data-testid=desk-lock]'));
    await act(() => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); });
    expect(q('[role=dialog]')).toBeNull();
    expect(s.rpc.mock.calls.some(([n]) => n === 'desk_revoke')).toBe(false);
  });
  it('confirming locks that PC, reloads the status and says so', async () => {
    const s = ready();
    await mount(page(s.repo));
    await click(m('[data-testid=desk-lock]'));
    await click(m('[data-testid=lock-confirm]'));
    expect(s.rpc).toHaveBeenCalledWith('desk_revoke', { p_gym_id: GYM_ID, p_desk_id: DESK_ID });
    expect(q('[role=dialog]')).toBeNull();
    expect(s.rpc.mock.calls.filter(([n]) => n === 'gym_desk_status')).toHaveLength(2);
    expect(q('[data-testid=desk-none]')).not.toBeNull();
    expect(text()).toContain(en('owd.locked'));
  });
  it('locking drops a code that was waiting', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }, { data: [] }], desk_pairing_create: [code()], desk_revoke: [{ data: null }] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-move]'));
    expect(q('[data-testid=pairing-code]')).not.toBeNull();
    await click(m('[data-testid=desk-lock]'));
    await click(m('[data-testid=lock-confirm]'));
    expect(q('[data-testid=pairing-code]')).toBeNull();
  });
  it('a refused lock keeps the dialog open with the reason, and nothing changes', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_revoke: [{ error: { code: '42501', message: 'not allowed' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-lock]'));
    await click(m('[data-testid=lock-confirm]'));
    expect(q('[role=dialog] [role=alert]')?.textContent).toContain(en('owd.errForbidden'));
    expect(q('[data-testid=desk-status]')).not.toBeNull();
    expect(s.rpc.mock.calls.filter(([n]) => n === 'gym_desk_status')).toHaveLength(1);
  });
  it('a server error on lock says nothing was changed', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow()] }], desk_revoke: [{ error: { code: 'P0002', message: 'unknown desk' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=desk-lock]'));
    await click(m('[data-testid=lock-confirm]'));
    expect(q('[role=dialog] [role=alert]')?.textContent).toContain(en('owd.errServer'));
  });
});

describe('Desk page: hostile replies', () => {
  it('a malformed status is an error with a retry, not a crash', async () => {
    for (const data of [{ nope: 1 }, 'x', [{ id: 'not-a-uuid', device_name: 'x', status: 'active' }], [null], 42]) {
      const s = server({ gym_desk_status: [{ data }] });
      await mount(page(s.repo));
      expect(text(), JSON.stringify(data)).toContain(en('state.errorTitle'));
      expect(q('[data-testid=desk-status]')).toBeNull();
    }
  });
  it('a huge device name is cut and markup in it stays text', async () => {
    const name = '<img src=x onerror=alert(1)>' + 'A'.repeat(5000);
    const s = server({ gym_desk_status: [{ data: [deskRow({ device_name: name })] }] });
    await mount(page(s.repo));
    const shown = m('[data-testid=desk-device-name]');
    expect(shown.textContent).toHaveLength(80);
    expect(host.querySelector('img')).toBeNull();
    expect(shown.textContent.startsWith('<img')).toBe(true);
  });
  it('a bidi or control character in the name is shown as text, in one piece', async () => {
    const s = server({ gym_desk_status: [{ data: [deskRow({ device_name: 'PC \u202e\u0000 1' })] }] });
    await mount(page(s.repo));
    expect(m('[data-testid=desk-device-name]').textContent).toContain('PC');
  });
});

describe('Desk page: self check-in QR', () => {
  const info = (over: Record<string, unknown> = {}) => ({ data: { exists: true, rotated_at: '2026-12-10T09:00:00+00:00', far_alert: true, ...over } });
  const rotated = { data: { code: 'ABCDEFGHJKMNPQRS', rotated_at: '2026-12-13T10:00:00+00:00' } };
  const base = { gym_desk_status: [{ data: [deskRow()] }] };

  it('shows the last print date and the far-alert switch', async () => {
    const s = server({ ...base, checkin_code_print: [info()] });
    await mount(page(s.repo));
    expect(s.rpc).toHaveBeenCalledWith('checkin_code_print', { p_gym_id: GYM_ID });
    expect(m('[data-testid=qr-state]').textContent).toContain('10 Dec 2026');
    expect((m('[data-testid=far-alert]') as HTMLInputElement).checked).toBe(true);
    expect(m('[data-testid=qr-print]').textContent).toBe('Print a new QR');
  });

  it('asks first; confirming rotates the code and shows the QR once, with no code text on screen', async () => {
    const s = server({ ...base, checkin_code_print: [info()], checkin_code_rotate: [rotated] });
    await mount(page(s.repo));
    await click(m('[data-testid=qr-print]'));
    expect(s.rpc).not.toHaveBeenCalledWith('checkin_code_rotate', expect.anything());
    expect(m('[role=dialog]').textContent).toContain('stops working');
    await click(m('[data-testid=qr-confirm]'));
    expect(s.rpc).toHaveBeenCalledWith('checkin_code_rotate', { p_gym_id: GYM_ID });
    expect(m('[data-testid=qr-sheet] svg')).toBeTruthy();
    expect(m('[data-testid=qr-sheet] svg').getAttribute('aria-label')).toContain('Power Gym');
    expect(host.textContent).not.toContain('ABCDEFGHJKMNPQRS');
    expect(new XMLSerializer().serializeToString(host)).not.toContain('ABCDEFGHJKMNPQRS');
    await click(m('[role=dialog] .btn:not(.pri)'));
    expect(q('[data-testid=qr-sheet]')).toBeNull();
  });

  it('print asks the browser to print and puts the sheet in both languages', async () => {
    const printSpy = vi.fn();
    window.print = printSpy;
    const s = server({ ...base, checkin_code_print: [info({ exists: false, rotated_at: null })], checkin_code_rotate: [rotated] });
    await mount(page(s.repo));
    expect(m('[data-testid=qr-state]').textContent).toBe('No QR printed yet.');
    await click(m('[data-testid=qr-print]'));
    await click(m('[data-testid=qr-confirm]'));
    await click(m('[data-testid=qr-do-print]'));
    expect(printSpy).toHaveBeenCalledTimes(1);
    const sheet = m('.print-sheet');
    expect(sheet.textContent).toContain('Power Gym');
    expect(sheet.querySelector('[lang=ar]')?.textContent).toContain('امسح');
    expect(sheet.textContent).not.toContain('ABCDEFGHJKMNPQRS');
  });

  it('a failed rotation shows the error and no QR', async () => {
    const s = server({ ...base, checkin_code_print: [info()], checkin_code_rotate: [{ error: { code: '42501', message: 'forbidden' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=qr-print]'));
    await click(m('[data-testid=qr-confirm]'));
    expect(m('[role=dialog] [role=alert]').textContent).toContain(en('owd.errForbidden'));
    expect(q('[data-testid=qr-sheet]')).toBeNull();
  });

  it('a code of the wrong shape is refused: nothing is drawn', async () => {
    const s = server({ ...base, checkin_code_print: [info()], checkin_code_rotate: [{ data: { code: '<img src=x onerror=1>', rotated_at: '2026-12-13T10:00:00+00:00' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=qr-print]'));
    await click(m('[data-testid=qr-confirm]'));
    expect(q('[data-testid=qr-sheet]')).toBeNull();
    expect(q('[role=dialog] [role=alert]')).not.toBeNull();
  });

  it('the far-alert switch saves, and goes back when the server refuses', async () => {
    const s = server({ ...base, checkin_code_print: [info()], checkin_far_alert_set: [{ data: false }, { error: { code: 'XX000', message: 'x' } }] });
    await mount(page(s.repo));
    await click(m('[data-testid=far-alert]'));
    expect(s.rpc).toHaveBeenCalledWith('checkin_far_alert_set', { p_gym_id: GYM_ID, p_on: false });
    expect((m('[data-testid=far-alert]') as HTMLInputElement).checked).toBe(false);
    await click(m('[data-testid=far-alert]'));
    expect((m('[data-testid=far-alert]') as HTMLInputElement).checked).toBe(false);
  });

  it('offline: print and the switch are off; Arabic labels exist', async () => {
    const s = server({ ...base, checkin_code_print: [info()] });
    await mount(page(s.repo, false), 'ar');
    expect((m('[data-testid=qr-print]') as HTMLButtonElement).disabled).toBe(true);
    expect((m('[data-testid=far-alert]') as HTMLInputElement).disabled).toBe(true);
    expect(m('[data-testid=checkin-qr]').textContent).toContain('QR');
  });
});

describe('check-in code replies', () => {
  it('parse the info and the code, and refuse the rest', async () => {
    const { toCheckinCode, toCheckinInfo } = await import('../src/desk-owner/api');
    expect(toCheckinInfo({ exists: false, rotated_at: null, far_alert: true })).toEqual({ exists: false, rotatedAt: null, farAlert: true });
    expect(() => toCheckinInfo({ exists: 'yes', far_alert: true })).toThrow();
    expect(() => toCheckinCode({ code: 'ABCDEFGH', rotated_at: '2026-12-13T10:00:00+00:00' })).toThrow();
    expect(toCheckinCode({ code: 'ABCDEFGHJKMNPQRS', rotated_at: '2026-12-13T10:00:00+00:00' }).code).toHaveLength(16);
  });
});
