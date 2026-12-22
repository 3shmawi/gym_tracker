import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { SignalsContext } from '../src/core/signals';
import { useAutoRefresh } from '../src/desk-owner/useAutoRefresh';

let host: HTMLElement;
let visibility: 'visible' | 'hidden' = 'visible';
let onLine = true;

function Probe({ reload, every }: { reload: () => void | Promise<void>; every?: number }) {
  if (every === undefined) useAutoRefresh(reload);
  else useAutoRefresh(reload, every);
  return null;
}

beforeEach(() => {
  vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval', 'setTimeout', 'clearTimeout', 'Date'] });
  vi.setSystemTime(new Date('2026-12-13T10:00:00Z'));
  visibility = 'visible';
  onLine = true;
  Object.defineProperty(document, 'visibilityState', { get: () => visibility, configurable: true });
  Object.defineProperty(navigator, 'onLine', { get: () => onLine, configurable: true });
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => {
    render(null, host);
  });
  host.remove();
  vi.useRealTimers();
});

const mount = (reload: () => void | Promise<void>, every?: number) =>
  act(() => {
    render(<Probe reload={reload} {...(every === undefined ? {} : { every })} />, host);
  });
const advance = (ms: number) =>
  act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
const setVisibility = (value: 'visible' | 'hidden') =>
  act(() => {
    visibility = value;
    document.dispatchEvent(new Event('visibilitychange'));
  });

describe('useAutoRefresh', () => {
  it('reloads every 30 s while visible', async () => {
    const reload = vi.fn();
    await mount(reload);
    await advance(29_000);
    expect(reload).not.toHaveBeenCalled();
    await advance(1_000);
    expect(reload).toHaveBeenCalledTimes(1);
    await advance(60_000);
    expect(reload).toHaveBeenCalledTimes(3);
  });

  it('pauses when hidden or offline', async () => {
    const reload = vi.fn();
    await mount(reload);
    await setVisibility('hidden');
    await advance(120_000);
    expect(reload).not.toHaveBeenCalled();
    await setVisibility('visible');
    expect(reload).toHaveBeenCalledTimes(1); // caught up at once
    onLine = false;
    await act(() => {
      globalThis.dispatchEvent(new Event('offline'));
    });
    await advance(120_000);
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('catches up on becoming visible only when the last call is old enough', async () => {
    const reload = vi.fn();
    await mount(reload);
    await advance(30_000);
    expect(reload).toHaveBeenCalledTimes(1);
    await setVisibility('hidden');
    await advance(5_000);
    await setVisibility('visible');
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('never overlaps a running reload', async () => {
    let release: () => void = () => undefined;
    const reload = vi.fn(() => new Promise<void>((resolve) => (release = resolve)));
    await mount(reload);
    await advance(30_000);
    await advance(60_000);
    expect(reload).toHaveBeenCalledTimes(1);
    await act(async () => {
      release();
      await Promise.resolve();
    });
    await advance(30_000);
    expect(reload).toHaveBeenCalledTimes(2);
  });

  it('stops on unmount', async () => {
    const reload = vi.fn();
    await mount(reload);
    await act(() => {
      render(null, host);
    });
    await advance(120_000);
    expect(reload).not.toHaveBeenCalled();
  });
});

describe('useAutoRefresh with real-time signals', () => {
  let emit: (kind: string) => void = () => undefined;
  const unsubscribe = vi.fn();
  const subscribe = vi.fn((_gym: string, on: (kind: string) => void) => {
    emit = on;
    return unsubscribe;
  });
  function SignalProbe({ reload }: { reload: () => void | Promise<void> }) {
    useAutoRefresh(reload, { gymId: 'gym-1', kinds: ['desk', 'alerts'] });
    return null;
  }
  const mountSignals = (reload: () => void | Promise<void>) =>
    act(() => {
      render(
        <SignalsContext.Provider value={subscribe}>
          <SignalProbe reload={reload} />
        </SignalsContext.Provider>,
        host,
      );
    });
  const signal = (kind: string) =>
    act(() => {
      emit(kind);
    });

  beforeEach(() => {
    subscribe.mockClear();
    unsubscribe.mockClear();
  });

  it('three quick matching signals reload once, after 1 s', async () => {
    const reload = vi.fn();
    await mountSignals(reload);
    expect(subscribe).toHaveBeenCalledWith('gym-1', expect.any(Function));
    await signal('desk');
    await advance(300);
    await signal('alerts');
    await advance(300);
    await signal('desk');
    await advance(900);
    expect(reload).not.toHaveBeenCalled();
    await advance(200);
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('a kind the page did not ask for does nothing', async () => {
    const reload = vi.fn();
    await mountSignals(reload);
    await signal('members');
    await signal('bogus');
    await advance(5_000);
    expect(reload).not.toHaveBeenCalled();
  });

  it('a signal while hidden reloads once when the tab becomes visible', async () => {
    const reload = vi.fn();
    await mountSignals(reload);
    await setVisibility('hidden');
    await signal('desk');
    await advance(5_000);
    expect(reload).not.toHaveBeenCalled();
    await setVisibility('visible');
    expect(reload).toHaveBeenCalledTimes(1);
    await setVisibility('hidden');
    await setVisibility('visible');
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('signals while a reload is running make exactly one more after it', async () => {
    let release: () => void = () => undefined;
    const reload = vi.fn(() => new Promise<void>((resolve) => (release = resolve)));
    await mountSignals(reload);
    await signal('desk');
    await advance(1_000);
    expect(reload).toHaveBeenCalledTimes(1);
    await signal('desk');
    await advance(1_000);
    await signal('alerts');
    await advance(1_000);
    expect(reload).toHaveBeenCalledTimes(1);
    const finish = () =>
      act(async () => {
        release();
        await vi.advanceTimersByTimeAsync(0);
      });
    await finish();
    expect(reload).toHaveBeenCalledTimes(2);
    await finish();
    await advance(5_000);
    expect(reload).toHaveBeenCalledTimes(2);
  });

  it('a queued reload waits for the tab to be visible again', async () => {
    let release: () => void = () => undefined;
    const reload = vi.fn(() => new Promise<void>((resolve) => (release = resolve)));
    await mountSignals(reload);
    await signal('desk');
    await advance(1_000);
    await signal('desk');
    await advance(1_000);
    await setVisibility('hidden');
    await act(async () => {
      release();
      await vi.advanceTimersByTimeAsync(0);
    });
    expect(reload).toHaveBeenCalledTimes(1);
    await setVisibility('visible');
    expect(reload).toHaveBeenCalledTimes(2);
  });

  it('a queued reload is dropped on unmount', async () => {
    let release: () => void = () => undefined;
    const reload = vi.fn(() => new Promise<void>((resolve) => (release = resolve)));
    await mountSignals(reload);
    await signal('desk');
    await advance(1_000);
    await signal('desk');
    await advance(1_000);
    await act(() => {
      render(null, host);
    });
    await act(async () => {
      release();
      await vi.advanceTimersByTimeAsync(0);
    });
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('honours its own signal debounce', async () => {
    function Quick({ reload }: { reload: () => void }) {
      useAutoRefresh(reload, { gymId: 'gym-1', kinds: ['messages'], signalDebounceMs: 100 });
      return null;
    }
    const reload = vi.fn();
    await act(() => {
      render(
        <SignalsContext.Provider value={subscribe}>
          <Quick reload={reload} />
        </SignalsContext.Provider>,
        host,
      );
    });
    await signal('messages');
    await advance(99);
    expect(reload).not.toHaveBeenCalled();
    await advance(1);
    expect(reload).toHaveBeenCalledTimes(1);
  });

  it('unsubscribes and drops a pending signal on unmount', async () => {
    const reload = vi.fn();
    await mountSignals(reload);
    await signal('desk');
    await act(() => {
      render(null, host);
    });
    expect(unsubscribe).toHaveBeenCalledTimes(1);
    await advance(5_000);
    expect(reload).not.toHaveBeenCalled();
  });

  it('without a signals provider only the timer runs', async () => {
    const reload = vi.fn();
    await act(() => {
      render(<SignalProbe reload={reload} />, host);
    });
    await advance(30_000);
    expect(reload).toHaveBeenCalledTimes(1);
  });
});
