import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { failed, ok } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import type { GymSettingsRepository, ReviewSignInStatus } from '../src/gyms/settings';
import { I18nContext, makeI18n, translate, type MessageKey } from '../src/i18n';
import { ReviewSignInPanel } from '../src/ui/ReviewSignInPanel';

const gym: ManagedGym = { id: 'b0000000-0000-4000-8000-000000000001', name: 'Azm Demo Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const en = (key: MessageKey) => translate('en', key);
// Not a real code: the shape only.
const CODE = 'TESTCODE1234';
const status: ReviewSignInStatus = { email: 'review@example.com', rotatedAt: new Date('2026-12-01T10:00:00Z'), enabled: true };

function fake(over: Partial<Record<'status' | 'rotate' | 'disable', unknown>> = {}) {
  return {
    reviewSignInStatus: vi.fn(() => Promise.resolve(over.status ?? ok(status))),
    rotateReviewCode: vi.fn(() => Promise.resolve(over.rotate ?? ok(CODE))),
    disableReviewCode: vi.fn(() => Promise.resolve(over.disable ?? ok(undefined))),
  };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});

const flush = () => act(async () => { for (let i = 0; i < 6; i++) await Promise.resolve(); });
async function mount(repo: ReturnType<typeof fake>, online = true) {
  await act(() => { render(<I18nContext.Provider value={makeI18n('en')}><ReviewSignInPanel gym={gym} settings={repo as unknown as GymSettingsRepository} online={online} /></I18nContext.Provider>, host); });
  await flush();
}
function button(label: string): HTMLButtonElement {
  const found = [...host.querySelectorAll('button')].find((b) => b.textContent.trim() === label);
  if (!found) throw new Error(`no button ${label}`);
  return found;
}
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await flush();
}
async function confirmWith(label: string) {
  const dialog = host.querySelector('[role="dialog"]');
  const found = [...(dialog?.querySelectorAll('button') ?? [])].find((b) => b.textContent.trim() === label);
  if (!found) throw new Error(`no dialog button ${label}`);
  await click(found);
}
const codeBox = () => host.querySelector<HTMLInputElement>('#review-code');

describe('ReviewSignInPanel', () => {
  it('is hidden when the server says no (null) or can not be reached', async () => {
    await mount(fake({ status: ok(null) }));
    expect(host.textContent).toBe('');
    await mount(fake({ status: failed({ kind: 'forbidden' }) }));
    expect(host.textContent).toBe('');
  });

  it('shows the email and the date, never a code', async () => {
    await mount(fake());
    expect(host.textContent).toContain('review@example.com');
    expect(host.textContent).toContain('2026');
    expect(codeBox()).toBeNull();
  });

  it('shows Off when the path is off, and no Turn off button', async () => {
    await mount(fake({ status: ok({ ...status, enabled: false }) }));
    expect(host.textContent).toContain(en('rev.off'));
    expect(() => button(en('rev.turnOff'))).toThrow();
  });

  it('New code asks first, then shows the code once with Copy', async () => {
    const repo = fake();
    const writeText = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true });
    await mount(repo);
    await click(button(en('rev.newCode')));
    expect(host.textContent).toContain(en('rev.rotateBody'));
    expect(repo.rotateReviewCode).not.toHaveBeenCalled();
    await confirmWith(en('rev.newCode'));
    expect(repo.rotateReviewCode).toHaveBeenCalledWith(gym.id);
    expect(codeBox()?.value).toBe(CODE);
    expect(codeBox()?.readOnly).toBe(true);
    expect(host.textContent).toContain(en('rev.once'));
    await click(button(en('rev.copy')));
    expect(writeText).toHaveBeenCalledWith(CODE);
    expect(host.textContent).toContain(en('rev.copied'));
    // Nothing keeps the code: not the URL, not the page's storage.
    expect(window.location.href).not.toContain(CODE);
    expect(JSON.stringify([Object.entries(localStorage), Object.entries(sessionStorage)])).not.toContain(CODE);
    // Hide drops it for good.
    await click(button(en('rev.hide')));
    expect(codeBox()).toBeNull();
    expect(host.textContent).not.toContain(CODE);
  });

  it('cancelling the confirm changes nothing', async () => {
    const repo = fake();
    await mount(repo);
    await click(button(en('rev.newCode')));
    await click(button('Cancel'));
    expect(repo.rotateReviewCode).not.toHaveBeenCalled();
    expect(host.querySelector('[role="dialog"]')).toBeNull();
  });

  it('a failed rotate says so and shows no code', async () => {
    await mount(fake({ rotate: failed({ kind: 'forbidden' }) }));
    await click(button(en('rev.newCode')));
    await confirmWith(en('rev.newCode'));
    expect(codeBox()).toBeNull();
    expect(host.querySelector('[role="alert"]')?.textContent).toContain(en('set.errForbidden'));
  });

  it('Turn off asks first, then disables and shows Off', async () => {
    const repo = fake();
    await mount(repo);
    await click(button(en('rev.turnOff')));
    expect(host.textContent).toContain(en('rev.disableBody'));
    expect(repo.disableReviewCode).not.toHaveBeenCalled();
    await confirmWith(en('rev.turnOff'));
    expect(repo.disableReviewCode).toHaveBeenCalledWith(gym.id);
    expect(host.textContent).toContain(en('rev.disabled'));
    expect(host.textContent).toContain(en('rev.off'));
  });

  it('offline: the buttons are off', async () => {
    await mount(fake(), false);
    expect(button(en('rev.newCode')).disabled).toBe(true);
    expect(button(en('rev.turnOff')).disabled).toBe(true);
  });

  it('is written in Arabic too', () => {
    for (const key of ['rev.title', 'rev.rotateBody', 'rev.once'] as const) expect(translate('ar', key)).not.toBe(translate('en', key));
  });
});
