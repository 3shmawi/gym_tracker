// Runs before every test file (vitest.config.ts → setupFiles).
//
// Preact runs `useEffect` after the next frame: a `requestAnimationFrame` with a
// 35 ms `setTimeout` fallback whose callback calls `cancelAnimationFrame`. A
// render outside `act` (a promise that resolves after the last `settle`) leaves
// that timer pending when a file ends. jsdom is torn down before the worker
// exits, so on a busy runner the timer fires with `cancelAnimationFrame` gone:
// "ReferenceError: cancelAnimationFrame is not defined" after every test passed.
//
// So Preact schedules its frames here instead. Each one is tracked; after each
// test the pending ones run inside `act` (their effects and unmount cleanups
// happen, as they would have a frame later), and a timer that still fires later
// finds nothing to do and touches no browser global.
import { options } from 'preact';
import { act } from 'preact/test-utils';
import { afterAll, afterEach } from 'vitest';

/** Preact's own fallback when no frame comes. */
const FRAME_TIMEOUT_MS = 35;

interface Frame {
  flush: () => void;
  cancel: () => void;
}

const pending = new Set<Frame>();

options.requestAnimationFrame = (flush: () => void): void => {
  // The timer functions in use now (real or vitest's fake ones), to cancel on the same clock.
  const clear = globalThis.clearTimeout;
  const cancelFrame = globalThis.cancelAnimationFrame;
  const frame: Frame = { flush, cancel: () => undefined };
  const run = (): void => {
    if (!pending.delete(frame)) return;
    frame.cancel();
    flush();
  };
  const timer = setTimeout(run, FRAME_TIMEOUT_MS);
  const raf = requestAnimationFrame(run);
  frame.cancel = () => {
    clear(timer);
    cancelFrame(raf);
  };
  pending.add(frame);
};

/** Runs every pending frame now, inside `act`, until none is left. */
async function drainFrames(): Promise<void> {
  // An effect can schedule another frame; `act` flushes those itself. The cap
  // only stops a component that re-renders forever from hanging the run.
  for (let round = 0; pending.size > 0 && round < 10; round += 1) {
    await act(() => {
      const frames = [...pending];
      pending.clear();
      for (const frame of frames) {
        frame.cancel();
        frame.flush();
      }
    });
  }
  if (pending.size > 0) throw new Error('Preact effects keep scheduling frames after the test ended');
}

afterEach(drainFrames);
afterAll(drainFrames);
