// R2: the "Restart to update" chip and its dialog, the Cash card, Settings > Updates and the
// pre-update copies in Backup. Driven through the whole desk (DeskApp) on the scripted Rust commands.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { openShift } from '../src/desksync/cash';
import type { WaitReason } from '../src/desksync/updates';
import { en } from '../src/i18n/en';
import { ar } from '../src/i18n/ar';
import { button, click, ctxFor, fill, makeRig, mount, OWNER, OWNER_PIN, ANA_PIN, press, q, root, settle, show, signIn, text, unmount, type Rig, type RigOptions } from './deskHarness';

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
const chip = (): HTMLElement | null => root().querySelector<HTMLElement>('[data-testid=dk-update]');
const waitText = (reason: WaitReason, lang: 'en' | 'ar' = 'en'): string => (lang === 'en' ? en : ar)[`dk.update.wait.${reason}`];

/** A rig whose update is downloaded and checked (the chip is on screen once the desk is open). */
async function readyRig(options: RigOptions = {}): Promise<Rig> {
  const rig = await makeRig(options);
  rig.updates.checkAnswer = { state: 'available', version: '1.2.0', rollback: false };
  await rig.updater.checkAndDownload();
  return rig;
}

async function boot(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn(as, as === 'Owner' ? OWNER_PIN : ANA_PIN);
}

describe('the Restart to update chip', () => {
  it('is not there without an update', async () => {
    const rig = await makeRig();
    await boot(rig);
    expect(chip()).toBeNull();
  });

  it('is enabled when nothing is going on, and says which version', async () => {
    const rig = await readyRig();
    await boot(rig);
    expect(chip()?.textContent).toBe('Restart to update');
    expect(chip()?.getAttribute('aria-disabled')).toBe('false');
    expect(chip()?.title).toBe('Version 1.2.0 is ready. Restart to install it.');
  });

  it('is in Arabic in the Arabic desk', async () => {
    const rig = await readyRig();
    await boot(rig, 'Owner', 'ar');
    expect(chip()?.textContent).toBe(ar['dk.update.chip']);
  });

  it('waits while a cash shift is open, with the reason as its tooltip, and goes on when it closes', async () => {
    const rig = await readyRig();
    await openShift(ctxFor(rig), { staff: owner }, 10_000);
    await boot(rig);
    expect(chip()?.getAttribute('aria-disabled')).toBe('true');
    expect(chip()?.title).toBe(waitText('shift'));
    expect(q('#dk-update-why').textContent).toBe(waitText('shift'));
    await click(chip() as HTMLElement);
    expect(root().querySelector('[data-testid=dk-update-dialog]')).toBeNull();
  });

  it('waits while a form with input is open (F3: a new member)', async () => {
    const rig = await readyRig();
    await boot(rig);
    await press('F3');
    await settle();
    expect(root().querySelector('[role=dialog]')).not.toBeNull();
    expect(chip()?.getAttribute('aria-disabled')).toBe('true');
    expect(chip()?.title).toBe(waitText('dialog'));
  });

  it('waits while printing', async () => {
    const rig = await readyRig();
    await boot(rig);
    const host = document.createElement('div');
    host.className = 'dk-print-host';
    document.body.appendChild(host);
    await settle();
    expect(chip()?.title).toBe(waitText('printing'));
    host.remove();
    await settle();
    expect(chip()?.getAttribute('aria-disabled')).toBe('false');
  });

  it.each(['backup', 'restore', 'import', 'pairing', 'upload'] as const)('waits while %s runs, and says so', async (reason) => {
    const rig = await readyRig();
    await boot(rig);
    let release = (): void => undefined;
    await act(() => {
      release = rig.updater.hold(reason);
    });
    expect(chip()?.getAttribute('aria-disabled')).toBe('true');
    expect(chip()?.title).toBe(waitText(reason));
    await act(() => {
      release();
    });
    expect(chip()?.getAttribute('aria-disabled')).toBe('false');
  });

  it('says every reason at once', async () => {
    const rig = await readyRig();
    await openShift(ctxFor(rig), { staff: owner }, 0);
    await boot(rig);
    await act(() => {
      rig.updater.hold('backup');
    });
    expect(chip()?.title).toBe(`${waitText('shift')} ${waitText('backup')}`);
  });

  it('opens the dialog, and Restart now installs (after the backup copy is made in Rust)', async () => {
    const rig = await readyRig();
    await boot(rig);
    await click(chip() as HTMLElement);
    expect(q('[role=dialog] h2').textContent).toBe('Restart to install version 1.2.0?');
    await click(q('[data-testid=dk-update-restart]'));
    expect(rig.updates.calls.install).toBe(1);
    expect(q('[data-testid=dk-update-dialog]').textContent).toContain(en['dk.update.dialog.installing']);
  });

  it('Not now closes the dialog and keeps the chip', async () => {
    const rig = await readyRig();
    await boot(rig);
    await click(chip() as HTMLElement);
    await click(button('Not now'));
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(chip()).not.toBeNull();
    expect(rig.updates.calls.install).toBe(0);
  });

  it('shows a failed start in the dialog and leaves the desk as it was', async () => {
    const rig = await readyRig();
    rig.updates.installError = 'backup';
    await boot(rig);
    await click(chip() as HTMLElement);
    await click(q('[data-testid=dk-update-restart]'));
    expect(q('[role=dialog] [role=alert]').textContent).toBe(en['dk.update.err.backup']);
    expect(q<HTMLButtonElement>('[data-testid=dk-update-restart]').disabled).toBe(false);
  });

  it('a rollback offer says so in the dialog', async () => {
    const rig = await makeRig();
    rig.updates.checkAnswer = { state: 'available', version: '1.1.0', rollback: true };
    await rig.updater.checkAndDownload();
    await boot(rig);
    await click(chip() as HTMLElement);
    expect(q('[data-testid=dk-update-dialog]').textContent).toContain('go back to version 1.1.0');
  });
});

describe('after the shift is closed', () => {
  it('the Cash page offers the restart', async () => {
    const rig = await readyRig();
    await boot(rig);
    await click(button('Cash'));
    const card = q('[data-testid=dk-update-card]');
    expect(card.textContent).toContain('Version 1.2.0');
    await click(card.querySelector('button') as HTMLElement);
    expect(root().querySelector('[data-testid=dk-update-dialog]')).not.toBeNull();
  });

  it('is not on the Cash page without an update, nor while a shift is open', async () => {
    const rig = await makeRig();
    await boot(rig);
    await click(button('Cash'));
    expect(root().querySelector('[data-testid=dk-update-card]')).toBeNull();
    unmount();
    mount();
    const open = await readyRig();
    await openShift(ctxFor(open), { staff: owner }, 0);
    await boot(open);
    await click(button('Cash'));
    expect(root().querySelector('[data-testid=dk-update-card]')).toBeNull();
  });
});

describe('what happened to the last update', () => {
  it('says "now version X" once', async () => {
    const rig = await makeRig();
    rig.updates.outcome = { kind: 'installed', from: '1.0.0', to: '1.1.0' };
    rig.updater.start();
    await boot(rig);
    await settle();
    expect(text()).toContain('Azm Desk is now version 1.1.0.');
    rig.updater.stop();
  });

  it('says a failed update as an error', async () => {
    const rig = await makeRig();
    rig.updates.outcome = { kind: 'failed', from: '1.0.0', to: '1.1.0' };
    rig.updater.start();
    await boot(rig);
    await settle();
    expect(text()).toContain('did not install');
    rig.updater.stop();
  });
});

describe('Settings, Updates', () => {
  const openUpdates = async (rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> => {
    await boot(rig, as, lang);
    await click(button(lang === 'ar' ? ar['dk.nav.settings'] : 'Settings'));
  };

  it('shows the version, never checked, and the state', async () => {
    const rig = await makeRig({ update: { version: '1.0.3' } });
    await openUpdates(rig);
    expect(q('[data-testid=dk-update-version]').textContent).toBe('1.0.3');
    expect(q('[data-testid=dk-update-last]').textContent).toBe('Not checked yet');
    expect(q('[data-testid=dk-update-state]').textContent).toBe('Azm Desk is up to date.');
  });

  it('Check now (owner) checks and shows the last check time', async () => {
    const rig = await makeRig();
    await openUpdates(rig);
    await click(q('[data-testid=dk-update-check]'));
    expect(rig.updates.calls.check).toBe(1);
    expect(q('[data-testid=dk-update-last]').textContent).not.toBe('Not checked yet');
  });

  it('Check now finds an update, downloads it and the chip appears', async () => {
    const rig = await makeRig();
    rig.updates.checkAnswer = { state: 'available', version: '1.4.0', rollback: false };
    await openUpdates(rig);
    await click(q('[data-testid=dk-update-check]'));
    expect(rig.updates.calls.download).toBe(1);
    expect(q('[data-testid=dk-update-state]').textContent).toContain('Version 1.4.0 is ready');
    expect(chip()).not.toBeNull();
  });

  it('says "paused by Azm"', async () => {
    const rig = await makeRig();
    rig.updates.checkAnswer = { state: 'paused' };
    await openUpdates(rig);
    await click(q('[data-testid=dk-update-check]'));
    expect(q('[data-testid=dk-update-state]').textContent).toBe('Updates are paused by Azm.');
  });

  it('shows a failed check with a plain message', async () => {
    const rig = await makeRig();
    rig.updates.checkAnswer = { error: 'offline' };
    await openUpdates(rig);
    await click(q('[data-testid=dk-update-check]'));
    expect(q('[data-testid=dk-update-state]').textContent).toBe(en['dk.update.state.checkFailed']);
    expect(text()).not.toContain('offline');
  });

  it('is owner only: staff see the button off and why', async () => {
    const rig = await makeRig();
    await openUpdates(rig, 'Ana');
    expect(q<HTMLButtonElement>('[data-testid=dk-update-check]').disabled).toBe(true);
    expect(q('#dk-update-owner').textContent).toBe(en['dk.update.set.ownerOnly']);
    expect(rig.updates.calls.check).toBe(0);
  });

  it('says it when updates are not set up in this build, and the button is off', async () => {
    const rig = await makeRig({ update: { set_up: false } });
    await openUpdates(rig);
    expect(q('[data-testid=dk-update-state]').textContent).toBe(en['dk.update.state.notSetUp']);
    expect(q<HTMLButtonElement>('[data-testid=dk-update-check]').disabled).toBe(true);
  });

  it('works in Arabic', async () => {
    const rig = await makeRig();
    await openUpdates(rig, 'Owner', 'ar');
    expect(q('#dk-set-updates h2').textContent).toBe(ar['dk.update.set.title']);
    expect(q('[data-testid=dk-update-state]').textContent).toBe(ar['dk.update.state.none']);
  });
});

describe('Backup lists the copies made before an update', () => {
  it('as "Before update X", next to the daily ones, and restores the right kind', async () => {
    const day = { name: '1765300000000.azmbak', at: 1_765_300_000_000, bytes: 1234 };
    const pre = { name: '1765400000000.azmbak', at: 1_765_400_000_000, bytes: 2345, update_to: '1.1.0' };
    const rig = await makeRig({ copies: [day], preUpdate: [pre] });
    await boot(rig);
    await click(button('Backup'));
    const row = q('[data-testid=dk-pre-update-copy]');
    expect(row.textContent).toContain('Before update 1.1.0');
    expect(root().querySelectorAll('input[name=dk-copy]')).toHaveLength(2);
    await click(row.querySelector('input') as HTMLElement);
    await click(button(en['dk.bk.restore.action']));
    await fill(q<HTMLInputElement>('#dk-owner-pin'), OWNER_PIN);
    await click(button('Open'));
    expect(rig.backup.restored).toEqual(['1765400000000.azmbak']);
    expect(rig.backup.restoredKinds).toEqual(['pre_update']);
  });
});
