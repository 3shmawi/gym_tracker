import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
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
