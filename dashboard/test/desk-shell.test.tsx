import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { ShellView } from '../src/desk/ShellView';
import { chipText } from '../src/desk/format';
import type { Banner, Chip } from '../src/desksync/deskState';
import { makeI18n } from '../src/i18n';
import { ANA, ANA_PIN, button, domDump, click, COPY, makeRig, mount, OWNER_PIN, press, q, root, show, signIn, text, typeDigits, unmount } from './deskHarness';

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


const advance = (ms: number) =>
  act(() => {
    vi.advanceTimersByTime(ms);
  });

describe('the lock screen and the staff switch', () => {
  it('starts at "who is at the desk" with the people and no PIN pad left to guess, in Arabic', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />, 'ar');
    expect(q('h1').textContent).toBe('مين على الريسبشن؟');
    const radios = root().querySelectorAll('input[type=radio][name=dk-staff]');
    expect(radios).toHaveLength(2);
    expect(q('.dk-pad').getAttribute('dir')).toBe('ltr');
    expect(q('.dk-dots').getAttribute('dir')).toBe('ltr');
    expect(root().querySelector('[style]')).toBeNull();
    expect(makeI18n('ar').dir).toBe('rtl');
    expect(text()).toContain('F12');
  });

  it('opens with the keyboard: digits, Backspace, Enter', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', '11111');
    // five digits: not enough, still locked
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('5 of 6 digits typed');
    await press('Backspace');
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('4 of 6 digits typed');
    await typeDigits('11');
    await press('Enter');
    expect(q('nav').getAttribute('aria-label')).toBe('Main menu');
    expect(rig.deps.staff.current?.id).toBe(ANA);
    // the digits are not left anywhere in the page
    expect(domDump()).not.toContain(ANA_PIN);
  });

  it('maps Arabic-Indic digits typed on the keyboard before the check', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />, 'ar');
    await signIn('Ana', '١١١١١١');
    expect(rig.deps.staff.current?.name).toBe('Ana');
  });

  it('works with the on-screen keys and the confirm key', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    for (const d of '111111') await click(button(d));
    await click(button('Confirm'));
    expect(rig.deps.staff.current?.name).toBe('Ana');
  });

  it('says how many tries are left after a wrong PIN and clears the dots', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', '222222');
    expect(q('[role=alert]').textContent).toBe('Wrong PIN. Tries left: 4.');
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('0 of 6 digits typed');
    expect(rig.deps.staff.current).toBeNull();
  });

  it('shows no PIN pad for someone without a PIN, with a clear message', async () => {
    const rig = await makeRig();
    rig.pin.pins.delete(ANA);
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', '111111');
    expect(q('[role=alert]').textContent).toBe('This person has no PIN yet. The owner sets it in Settings.');
  });

  it('locks after the fifth wrong try: a countdown timer, the owner is told, then the pad returns', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    for (let i = 0; i < 5; i += 1) await signIn('Ana', '222222');
    const timer = q('[role=timer]');
    expect(timer.textContent).toBe('1:00');
    expect(timer.getAttribute('dir')).toBe('ltr');
    expect(text()).toContain('5 wrong tries for Ana. The owner was told.');
    expect(root().querySelector('.dk-pad')).toBeNull();
    await advance(25_000);
    expect(q('[role=timer]').textContent).toBe('0:35');
    const events = await rig.store.read<{ kind: string }>("SELECT kind FROM staff_events WHERE kind = 'pin_lockout'");
    expect(events).toHaveLength(1);
    await advance(36_000);
    expect(root().querySelector('[role=timer]')).toBeNull();
    expect(root().querySelector('.dk-pad')).not.toBeNull();
  });

  it('"another person" leaves the lockout for someone else', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    for (let i = 0; i < 5; i += 1) await signIn('Ana', '222222');
    await click(button('Another person'));
    expect(root().querySelector('[role=timer]')).toBeNull();
    expect(q<HTMLInputElement>('input[type=radio]:checked').closest('label')?.textContent).toContain('Owner');
  });

  it('F12 opens the switch over the shell, Esc clears typed digits first and then closes', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await signIn('Ana', ANA_PIN);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    await press('F12');
    expect(q('[role=dialog]').getAttribute('aria-modal')).toBe('true');
    await typeDigits('12');
    await press('Escape');
    expect(q('[role=dialog]')).not.toBeNull();
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('0 of 6 digits typed');
    await press('Escape');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    // the avatar button opens it too
    await click(button('Switch staff: Ana'));
    expect(root().querySelector('[role=dialog]')).not.toBeNull();
    await signIn('Owner', OWNER_PIN);
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(q('.dk-who').textContent).toContain('Owner');
  });

  it('F12 does nothing on the lock screen', async () => {
    const rig = await makeRig();
    await show(<DeskApp deps={rig.deps} />);
    await press('F12');
    expect(root().querySelector('[role=dialog]')).toBeNull();
    expect(root().querySelector('.dk-lockscreen')).not.toBeNull();
  });
});

describe('the shell', () => {
  const unlocked = async (options: Parameters<typeof makeRig>[0] = {}, lang: 'en' | 'ar' = 'en') => {
    const rig = await makeRig(options);
    await show(<DeskApp deps={rig.deps} />, lang);
    await signIn('Ana', ANA_PIN);
    return rig;
  };

  it('has the rail with the screens that exist, the gym, the clock and the chip', async () => {
    await unlocked();
    const nav = q('nav');
    expect(Array.from(nav.querySelectorAll('button')).map((b) => b.getAttribute('aria-label'))).toEqual(['Today', 'Check-in', 'Sales', 'Members', 'Cash', 'Expenses', 'Reports', 'Backup', 'Settings', 'Help', 'Switch staff: Ana']);
    expect(q('.dk-gym').textContent).toBe('Iron Gym');
    expect(q('[role=status] .dk-chip').textContent).toContain('Synced');
    expect(q('.dk-who').textContent).toContain('Reception');
    expect(q('h1').textContent).toBe('Today');
    expect(root().querySelector('[style]')).toBeNull();
  });

  it('marks the open page and moves between pages; the chip opens Backup', async () => {
    await unlocked();
    expect(button('Today').getAttribute('aria-current')).toBe('page');
    await click(button('Settings'));
    expect(q('h1').textContent).toBe('Settings');
    await click(q('.dk-chip'));
    expect(q('h1').textContent).toBe('Your data is safe');
    expect(button('Backup').getAttribute('aria-current')).toBe('page');
  });

  it('shows the trial banner (info) with the days left', async () => {
    await unlocked({ license: 'none', pairedAt: Date.now() - 9 * 86_400_000 });
    const banner = q('.dk-banner');
    expect(banner.className).toContain('info');
    expect(banner.getAttribute('role')).toBe('status');
    expect(banner.textContent).toContain('Trial period · days left: 5');
  });

  it('read-only: the trial-over banner is an alert and the restore is off', async () => {
    const rig = await unlocked({ license: 'none', pairedAt: Date.now() - 30 * 86_400_000, copies: [COPY] });
    expect(q('.dk-banner.err').getAttribute('role')).toBe('alert');
    expect(text()).toContain('The trial is over · read only');
    await click(button('Backup'));
    expect(button(/Restore this copy/).disabled).toBe(true);
    expect(text()).toContain('Read-only: this action is off.');
    expect(rig.backup.restored).toEqual([]);
  });

  it('a locked (revoked) PC shows the banner and the explanation instead of Today', async () => {
    await unlocked({ meta: { desk_state: 'revoked' } });
    expect(q('.dk-banner.err').textContent).toContain('This PC was locked');
    expect(q('main.dk-page h2').textContent).toBe('This PC was locked');
  });

  it('offline: an info banner and the offline chip with what is waiting', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    await unlocked();
    expect(q('.dk-banner.info').textContent).toContain('No internet');
    expect(q('.dk-chip').className).toContain('offline');
  });

  it('works in Arabic with Western digits and logical layout', async () => {
    await unlocked({ license: 'none', pairedAt: Date.now() - 9 * 86_400_000 }, 'ar');
    expect(q('nav').getAttribute('aria-label')).toBe('القائمة الرئيسية');
    expect(q('.dk-banner').textContent).toContain('فاضل 5 أيام');
    const css = readFileSync('src/styles/desk.css', 'utf8');
    expect(css).not.toMatch(/(margin|padding)-(left|right)|(^|[^-])(left|right)\s*:|text-align:\s*(left|right)|border-(left|right)/m);
  });
});

describe('boot states', () => {
  it('shows "opening the data" first', async () => {
    const rig = await makeRig();
    await act(() => {
      show(<DeskApp deps={rig.deps} />).catch(() => undefined);
    });
    expect(root().querySelector('[role=progressbar]')).not.toBeNull();
    expect(text()).toContain('Opening the data…');
  });

  it('offers a retry when the data cannot be read', async () => {
    const rig = await makeRig();
    const has = vi.spyOn(rig.pin, 'has').mockRejectedValueOnce(new Error('disk'));
    await show(<DeskApp deps={rig.deps} />);
    expect(text()).toContain('The desk could not open');
    await click(button('Try again'));
    expect(has).toHaveBeenCalled();
    expect(root().querySelector('.dk-lockscreen')).not.toBeNull();
  });

  it('repair mode: the owner PIN, then the newest copy goes back and the desk opens', async () => {
    const rig = await makeRig({ copies: [{ ...COPY, name: 'old.azmbak', at: 1 }, COPY] });
    rig.pin.integrityResult = 'corrupt';
    await show(<DeskApp deps={rig.deps} />);
    expect(q('h2').textContent).toBe('The data file has a problem');
    rig.pin.integrityResult = 'ok';
    await click(button('Repair from a copy'));
    expect(q('[role=dialog]').textContent).toContain('Owner PIN needed');
    await act(() => {
      q('[role=dialog] input').focus();
    });
    await typeDigits('');
    const input = q<HTMLInputElement>('#dk-owner-pin');
    await act(() => {
      input.value = OWNER_PIN;
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
    await click(button('Open'));
    expect(rig.backup.restored).toEqual([COPY.name]);
    expect(root().querySelector('.dk-lockscreen')).not.toBeNull();
  });

  it('repair mode without any copy says so and offers no button', async () => {
    const rig = await makeRig();
    rig.pin.integrityResult = 'corrupt';
    await show(<DeskApp deps={rig.deps} />);
    expect(text()).toContain('There is no copy on this PC');
    expect(root().querySelector('button')).toBeNull();
  });

  it('the debug screen is reachable only through #debug in dev builds', async () => {
    const rig = await makeRig();
    window.location.hash = '#debug';
    await show(<DeskApp deps={rig.deps} />);
    expect(text()).toContain('Sync now');
  });
});

describe('banners and chip', () => {
  const staff = { id: ANA, name: 'Ana', role: 'staff' as const, permissions: [], active: true };
  const all: Banner[] = [
    { kind: 'retired' },
    { kind: 'revoked' },
    { kind: 'clock_wrong', hours: 3, minutes: 0, ahead: false },
    { kind: 'no_backup', days: 8 },
    { kind: 'not_synced', hours: 36, pending: 214 },
    { kind: 'cloud_ended' },
    { kind: 'offline', pending: 2 },
    { kind: 'trial', daysLeft: 5 },
    { kind: 'trial_over' },
  ];

  it('renders the banners in the order given, errors as alerts and the rest as status', async () => {
    const actions: string[] = [];
    await show(
      <ShellView gymName="Iron Gym" now={Date.now()} staff={staff} chip={{ kind: 'synced', pending: 0 }} lastSyncAt={null} banners={all} page="today" busy={false} onNavigate={() => undefined} onSwitch={() => undefined} onBannerAction={(k) => actions.push(k)}>
        <p>page</p>
      </ShellView>,
      'ar',
    );
    const rendered = Array.from(root().querySelectorAll('.dk-banner'));
    expect(rendered.map((b) => b.className.replace('dk-banner ', ''))).toEqual(['err', 'err', 'err', 'warn', 'warn', 'warn', 'info', 'info', 'err']);
    expect(rendered.map((b) => b.getAttribute('role'))).toEqual(['alert', 'alert', 'alert', 'status', 'status', 'status', 'status', 'status', 'alert']);
    expect(rendered[2]?.textContent).toContain('ساعة الجهاز غلط (متأخرة 3 ساعة)');
    expect(rendered[3]?.textContent).toContain('مفيش نسخة احتياطية من 8 أيام');
    await click(button('اعمل نسخة دلوقتي'));
    expect(actions).toEqual(['no_backup']);
  });

  it('writes every chip state', () => {
    const i18n = makeI18n('en');
    const text = (chip: Chip, last: number | null = null) => chipText(chip, last, 10 * 60_000, i18n);
    expect(text({ kind: 'synced', pending: 0 }, 10 * 60_000 - 120_000)).toBe('Synced · 2 min ago');
    expect(text({ kind: 'sending', pending: 12 })).toBe('Uploading 12 operations');
    expect(text({ kind: 'offline', pending: 30 })).toBe('Offline · 30 waiting');
    expect(text({ kind: 'error', pending: 1 })).toBe('Upload stopped · open details');
  });
});
