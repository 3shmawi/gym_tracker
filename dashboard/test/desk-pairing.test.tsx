import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { PairingError, type CompletePairingInput, type PairingCode } from '../src/desksync/pairing';
import { button, click, domDump, fill, makeRig, mount, press, q, root, settle, show, text, typeDigits, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
});
afterEach(() => {
  unmount();
  vi.restoreAllMocks();
});

const boxes = () => Array.from(root().querySelectorAll<HTMLInputElement>('.dk-code input'));

async function typeInBox(index: number, value: string): Promise<void> {
  await fill(boxes()[index] ?? q<HTMLInputElement>('.dk-box'), value);
}

async function paste(index: number, value: string): Promise<void> {
  await act(() => {
    const event = new Event('paste', { bubbles: true, cancelable: true });
    Object.assign(event, { clipboardData: { getData: () => value } });
    boxes()[index]?.dispatchEvent(event);
  });
  await settle();
}

const codeValue = () => boxes().map((b) => b.value).join('');

async function startFresh(lang: 'en' | 'ar' = 'en'): Promise<Rig> {
  const rig = await makeRig({ paired: false });
  await show(<DeskApp deps={rig.deps} />, lang);
  return rig;
}

async function enterPin(pin: string): Promise<void> {
  await typeDigits(pin);
  await press('Enter');
}

describe('pairing step 1: the code', () => {
  it('shows eight boxes left to right and the device name, with Continue off', async () => {
    await startFresh('ar');
    expect(q('h1').textContent).toBe('اكتب الكود اللي ظهرلك في الداشبورد');
    expect(boxes()).toHaveLength(8);
    expect(q('.dk-code').getAttribute('dir')).toBe('ltr');
    expect(q('.dk-code').getAttribute('aria-label')).toBe('كود من 8 حروف');
    expect(q<HTMLInputElement>('#dk-device').value).toBe('كمبيوتر الريسبشن');
    expect(button('كمّل').disabled).toBe(true);
    expect(text()).toContain('الخطوة 1 من 3');
  });

  it('auto-advances while typing and turns letters into capitals', async () => {
    await startFresh();
    await typeInBox(0, 'k');
    expect(boxes()[0]?.value).toBe('K');
    expect(document.activeElement).toBe(boxes()[1]);
    await typeInBox(1, '7');
    await typeInBox(2, 'q');
    expect(codeValue()).toBe('K7Q');
    expect(document.activeElement).toBe(boxes()[3]);
  });

  it('keeps only the invite alphabet (no 0, 1, I, L, O)', async () => {
    await startFresh();
    await typeInBox(0, '0');
    await typeInBox(0, 'o');
    await typeInBox(0, '-');
    expect(codeValue()).toBe('');
    await typeInBox(0, 'a');
    expect(codeValue()).toBe('A');
  });

  it('a pasted code fills all eight boxes, spaces and dashes removed', async () => {
    await startFresh();
    await paste(3, ' k7q-mr x2z9 ');
    expect(codeValue()).toBe('K7QMRX2Z');
    expect(button('Continue').disabled).toBe(false);
    expect(document.activeElement).toBe(boxes()[7]);
  });

  it('Backspace in an empty box goes back one box and clears it', async () => {
    await startFresh();
    await paste(0, 'K7QM');
    expect(codeValue()).toBe('K7QM');
    boxes()[4]?.focus();
    await press('Backspace', boxes()[4] ?? document.body);
    expect(codeValue()).toBe('K7Q');
    expect(document.activeElement).toBe(boxes()[3]);
  });

  it('needs the device name too', async () => {
    await startFresh();
    await paste(0, 'K7QMR2X9');
    await fill(q<HTMLInputElement>('#dk-device'), '   ');
    expect(button('Continue').disabled).toBe(true);
  });
});

describe('pairing step 2: the owner PIN', () => {
  async function toPinStep(rig?: Rig): Promise<Rig> {
    const r = rig ?? (await startFresh());
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    return r;
  }

  it('asks for the PIN twice, with the pad, keyboard digits, Backspace and Enter', async () => {
    await toPinStep();
    expect(q('h1').textContent).toBe('Create the owner PIN');
    expect(q('.dk-pad').getAttribute('dir')).toBe('ltr');
    await typeDigits('12345');
    await press('Backspace');
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('4 of 6 digits typed');
    await typeDigits('56');
    await press('Enter');
    expect(q('h1').textContent).toBe('Type the PIN again');
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('0 of 6 digits typed');
  });

  it('refuses two different PINs and starts again; nothing is sent', async () => {
    const rig = await toPinStep();
    const spy = vi.spyOn(rig.deps, 'completePairing');
    await enterPin('123456');
    await enterPin('123457');
    expect(q('[role=alert]').textContent).toBe('The two PINs are not the same. Start again.');
    expect(q('h1').textContent).toBe('Create the owner PIN');
    expect(spy).not.toHaveBeenCalled();
  });

  it('accepts Arabic digits and hands Rust-ready ASCII to the flow', async () => {
    const rig = await toPinStep();
    const inputs: CompletePairingInput[] = [];
    rig.deps.completePairing = (input) => {
      inputs.push(input);
      return Promise.resolve();
    };
    await enterPin('١٢٣٤٥٦');
    await enterPin('١٢٣٤٥٦');
    expect(inputs).toHaveLength(1);
    expect(inputs[0]?.ownerPin).toBe('123456');
    expect(inputs[0]?.code).toBe('K7QMR2X9');
    expect(inputs[0]?.deviceName).toBe('Reception PC');
    expect(inputs[0]?.ownerName).toBe('Owner');
  });

  it('Esc clears the digits, then the first PIN, then goes back to the code', async () => {
    await toPinStep();
    await typeDigits('123456');
    await press('Enter');
    await typeDigits('12');
    await press('Escape');
    expect(q('.dk-dots').getAttribute('aria-label')).toBe('0 of 6 digits typed');
    expect(q('h1').textContent).toBe('Type the PIN again');
    await press('Escape');
    expect(q('h1').textContent).toBe('Create the owner PIN');
    await press('Escape');
    expect(q('h1').textContent).toBe('Type the code shown in the dashboard');
    expect(codeValue()).toBe('K7QMR2X9');
  });
});

describe('pairing step 3: the restore', () => {
  it('shows the progressbar and the steps, then opens the lock screen when it is done', async () => {
    const rig = await startFresh();
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    let release: () => void = () => undefined;
    rig.deps.completePairing = (input) =>
      new Promise<void>((resolve) => {
        input.onProgress?.('download');
        input.onProgress?.('renumber');
        release = resolve;
      });
    await typeDigits('123456');
    await press('Enter');
    await typeDigits('123456');
    await press('Enter');
    const bar = q<HTMLProgressElement>('progress');
    expect(bar.getAttribute('aria-label')).toBe('Progress');
    expect(bar.value).toBe(60);
    const items = Array.from(root().querySelectorAll('.dk-steps li'));
    expect(items.map((li) => li.className)).toEqual(['done', 'active', 'todo']);
    expect(items[0]?.textContent).toContain('done');
    expect(text()).toContain('If the internet drops we continue from the same place');
    expect(q('section').getAttribute('aria-busy')).toBe('true');
    // The pairing is finished (the fake flow stores nothing, so the next boot is the lock screen of a ready desk).
    const ready = await makeRig();
    Object.assign(rig.deps, { store: ready.store, pin: ready.pin, staff: ready.deps.staff });
    release();
    await settle();
    expect(root().querySelector('.dk-lockscreen')).not.toBeNull();
  });

  const messages: Record<PairingCode, string> = {
    code_unknown: 'The code is not right. Check it and try again.',
    code_expired: 'The code has expired. Make a new code in the dashboard.',
    code_used: 'This code was already used. Make a new code in the dashboard.',
    throttled: 'Too many tries. Wait a little and try again.',
    offline: 'No internet. Connect and try again.',
    bad_pin: 'The PIN must be exactly 6 digits.',
    error: 'Something went wrong. Try again.',
  };

  it.each(Object.entries(messages) as [PairingCode, string][])('shows the %s error with the right words', async (code, message) => {
    const rig = await startFresh();
    rig.deps.completePairing = () => Promise.reject(new PairingError(code));
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    await enterPin('123456');
    await enterPin('123456');
    expect(q('[role=alert]').textContent).toBe(message);
    if (code === 'code_unknown' || code === 'code_expired' || code === 'code_used') {
      // The code is wrong: back to step 1 with the boxes marked.
      expect(q('h1').textContent).toBe('Type the code shown in the dashboard');
      expect(boxes().every((b) => b.className.includes('bad'))).toBe(true);
      await typeInBox(7, '3');
      expect(root().querySelector('[role=alert]')).toBeNull();
    } else if (code === 'bad_pin') {
      expect(q('h1').textContent).toBe('Create the owner PIN');
    } else {
      expect(q('h1').textContent).toBe('Restoring your data');
      expect(button('Try again')).toBeDefined();
    }
  });

  it('a used code empties the boxes; the new code starts again at "Create the owner PIN"', async () => {
    const rig = await startFresh();
    const calls: CompletePairingInput[] = [];
    rig.deps.completePairing = (input) => {
      calls.push(input);
      return calls.length === 1 ? Promise.reject(new PairingError('code_used')) : Promise.resolve();
    };
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    await enterPin('123456');
    await enterPin('123456');
    expect(q('[role=alert]').textContent).toBe('This code was already used. Make a new code in the dashboard.');
    expect(codeValue()).toBe('');
    expect(button('Continue').disabled).toBe(true);
    await paste(0, 'VT9GSCXD');
    await click(button('Continue'));
    expect(q('h1').textContent).toBe('Create the owner PIN');
    await enterPin('123456');
    expect(q('h1').textContent).toBe('Type the PIN again');
    await enterPin('123456');
    expect(calls.map((c) => [c.code, c.ownerPin])).toEqual([
      ['K7QMR2X9', '123456'],
      ['VT9GSCXD', '123456'],
    ]);
  });

  it('an unknown code stays in the boxes to fix a typo', async () => {
    const rig = await startFresh();
    rig.deps.completePairing = () => Promise.reject(new PairingError('code_unknown'));
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    await enterPin('123456');
    await enterPin('123456');
    expect(codeValue()).toBe('K7QMR2X9');
  });

  it('a retry after a network failure continues the same flow with the same values', async () => {
    const rig = await startFresh();
    const calls: CompletePairingInput[] = [];
    let attempt = 0;
    rig.deps.completePairing = (input) => {
      calls.push(input);
      attempt += 1;
      return attempt === 1 ? Promise.reject(new PairingError('offline')) : Promise.resolve();
    };
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    await enterPin('654321');
    await enterPin('654321');
    expect(text()).toContain('No internet. Connect and try again.');
    await click(button('Try again'));
    expect(calls.map((c) => [c.code, c.ownerPin])).toEqual([
      ['K7QMR2X9', '654321'],
      ['K7QMR2X9', '654321'],
    ]);
  });

  it('a restart in the middle of the restore resumes by itself, without asking for the code again', async () => {
    const rig = await makeRig({ paired: false });
    await rig.store.setMetaMany({ desk_id: 'desk', gym_name: 'Iron Gym', paired_at: String(Date.now()), restore_step: 'pull' });
    await rig.pin.set('owner', '123456');
    const calls: CompletePairingInput[] = [];
    rig.deps.completePairing = (input) => {
      calls.push(input);
      input.onProgress?.('pull');
      return new Promise<void>(() => undefined);
    };
    await show(<DeskApp deps={rig.deps} />);
    expect(calls).toHaveLength(1);
    expect(calls[0]?.code).toBe('');
    expect(calls[0]?.ownerPin).toBe('');
    expect(q('h1').textContent).toBe('Restoring the data of Iron Gym');
    expect(q<HTMLProgressElement>('progress').value).toBe(80);
  });

  it('a restart after pairing but before the PIN resumes at step 2 (no way back to the code)', async () => {
    const rig = await makeRig({ paired: false });
    await rig.store.setMetaMany({ desk_id: 'desk', gym_name: 'Iron Gym', paired_at: String(Date.now()) });
    await show(<DeskApp deps={rig.deps} />);
    expect(q('h1').textContent).toBe('Create the owner PIN');
    expect(text()).toContain('Step 2 of 3');
    expect(root().querySelector('button.ghost')).toBeNull();
  });

  it('keeps the code and the PIN out of the page after the flow ends', async () => {
    const rig = await startFresh();
    await paste(0, 'K7QMR2X9');
    await click(button('Continue'));
    await enterPin('135790');
    await enterPin('135790');
    expect(domDump()).not.toContain('135790');
    expect(domDump()).not.toContain('K7QMR2X9');
    expect(codeValue()).toBe('');
    expect(rig.deps).toBeDefined();
  });
});
