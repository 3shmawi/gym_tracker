import { describe, expect, it } from 'vitest';
import { CHECK_EVERY_MS, DOWNLOAD_RETRY_MS, FIRST_CHECK_MS, Updater, waitReasons } from '../../src/desksync/updates';
import { fakeUpdateCommands } from './fakeUpdates';

/** A manual clock: timers run when the test says so. */
function clock() {
  let next = 1;
  const timers = new Map<number, { at: number; run: () => void }>();
  let now = 0;
  return {
    setTimer: (run: () => void, ms: number): unknown => {
      const id = next++;
      timers.set(id, { at: now + ms, run });
      return id;
    },
    clearTimer: (id: unknown): void => {
      timers.delete(id as number);
    },
    /** The wait of the earliest timer that is not the 1 s progress poll. */
    pending: (): number[] => [...timers.values()].map((t) => t.at - now).sort((a, b) => a - b),
    /** Runs the first timer that waits at least [ms] (so the 1 s poll is skipped). */
    fire: async (ms: number): Promise<void> => {
      const hit = [...timers.entries()].find(([, t]) => t.at - now >= ms);
      if (hit === undefined) throw new Error('no timer');
      timers.delete(hit[0]);
      now = hit[1].at;
      hit[1].run();
      for (let i = 0; i < 20; i += 1) await Promise.resolve();
    },
  };
}

const flush = async (): Promise<void> => {
  for (let i = 0; i < 30; i += 1) await Promise.resolve();
};

function make(initial = {}) {
  const commands = fakeUpdateCommands(initial);
  const time = clock();
  const updater = new Updater({ commands, setTimer: time.setTimer, clearTimer: time.clearTimer });
  return { commands, time, updater };
}

describe('Updater scheduling', () => {
  it('checks 2 minutes after the start, then every hour', async () => {
    const { commands, time, updater } = make();
    updater.start();
    await flush();
    expect(commands.calls.check).toBe(0);
    expect(time.pending()).toEqual([FIRST_CHECK_MS]);
    await time.fire(FIRST_CHECK_MS);
    expect(commands.calls.check).toBe(1);
    expect(time.pending()).toEqual([CHECK_EVERY_MS]);
    await time.fire(CHECK_EVERY_MS);
    expect(commands.calls.check).toBe(2);
  });

  it('downloads an offer and is ready for the restart', async () => {
    const { commands, time, updater } = make();
    commands.checkAnswer = { state: 'available', version: '1.2.0', rollback: false };
    updater.start();
    await time.fire(FIRST_CHECK_MS);
    expect(commands.calls.download).toBe(1);
    expect(updater.getSnapshot().ready).toEqual({ version: '1.2.0', rollback: false });
    expect(updater.getSnapshot().status?.phase).toBe('ready');
  });

  it('retries a failed download after 5 minutes and 30 minutes, then waits for the hourly check', async () => {
    const { commands, time, updater } = make();
    commands.checkAnswer = { state: 'available', version: '1.2.0', rollback: false };
    commands.downloadError = 'download';
    updater.start();
    await time.fire(FIRST_CHECK_MS);
    expect(commands.calls.download).toBe(1);
    expect(time.pending()).toEqual([DOWNLOAD_RETRY_MS[0]]);
    await time.fire(DOWNLOAD_RETRY_MS[0] ?? 0);
    expect(commands.calls.download).toBe(2);
    expect(time.pending()).toEqual([DOWNLOAD_RETRY_MS[1]]);
    await time.fire(DOWNLOAD_RETRY_MS[1] ?? 0);
    expect(commands.calls.download).toBe(3);
    expect(time.pending()).toEqual([CHECK_EVERY_MS]);
    expect(updater.getSnapshot().ready).toBeNull();
    // The next hourly check starts the cycle again.
    commands.downloadError = null;
    await time.fire(CHECK_EVERY_MS);
    expect(updater.getSnapshot().ready?.version).toBe('1.2.0');
  });

  it('keeps going after a failed check and shows the code', async () => {
    const { commands, time, updater } = make();
    commands.checkAnswer = { error: 'offline' };
    updater.start();
    await time.fire(FIRST_CHECK_MS);
    expect(updater.getSnapshot().checkError).toBe('offline');
    expect(time.pending()).toEqual([CHECK_EVERY_MS]);
  });

  it('turns an odd error into a plain code (never the text of an error)', async () => {
    const { commands, updater } = make();
    commands.checkAnswer = { error: 'Some long message with spaces' };
    await updater.checkNow();
    expect(updater.getSnapshot().checkError).toBe('failed');
  });

  it('reports what happened to the last update once', async () => {
    const { commands, updater } = make();
    commands.outcome = { kind: 'installed', from: '1.0.0', to: '1.1.0' };
    updater.start();
    await flush();
    expect(updater.getSnapshot().outcome).toEqual({ kind: 'installed', from: '1.0.0', to: '1.1.0' });
    updater.dismissOutcome();
    expect(updater.getSnapshot().outcome).toBeNull();
    expect(await commands.takeOutcome()).toBeNull();
  });

  it('paused and none leave nothing ready', async () => {
    const { commands, updater } = make();
    commands.checkAnswer = { state: 'paused' };
    await updater.checkNow();
    expect(updater.getSnapshot().status?.paused).toBe(true);
    expect(updater.getSnapshot().ready).toBeNull();
  });
});

describe('Updater install', () => {
  async function ready() {
    const made = make();
    made.commands.checkAnswer = { state: 'available', version: '1.2.0', rollback: false };
    await made.updater.checkAndDownload();
    return made;
  }

  it('installs only when nothing waits', async () => {
    const { commands, updater } = await ready();
    expect(await updater.install(['shift'])).toBe(false);
    expect(commands.calls.install).toBe(0);
    const release = updater.hold('backup');
    expect(await updater.install([])).toBe(false);
    expect(commands.calls.install).toBe(0);
    release();
    release();
    expect(updater.getSnapshot().holds).toEqual([]);
    expect(await updater.install([])).toBe(true);
    expect(commands.calls.install).toBe(1);
    expect(updater.getSnapshot().installing).toBe(true);
  });

  it('does nothing when no update is ready', async () => {
    const { commands, updater } = make();
    expect(await updater.install([])).toBe(false);
    expect(commands.calls.install).toBe(0);
  });

  it('keeps the error code of a failed start and goes back to the old state', async () => {
    const { commands, updater } = await ready();
    commands.installError = 'backup';
    expect(await updater.install([])).toBe(false);
    const snapshot = updater.getSnapshot();
    expect(snapshot.installing).toBe(false);
    expect(snapshot.installError).toBe('backup');
    updater.dismissInstallError();
    expect(updater.getSnapshot().installError).toBeNull();
  });

  it('a withdrawn update (not_available) is no longer ready', async () => {
    const { commands, updater } = await ready();
    commands.installError = 'not_available';
    commands.status_.phase = 'idle';
    commands.status_.available = null;
    await updater.install([]);
    expect(updater.getSnapshot().ready).toBeNull();
  });
});

describe('waitReasons', () => {
  it('merges the screen, the holds and a sync in one stable order, once each', () => {
    expect(waitReasons(['dialog', 'shift'], ['backup', 'shift'], true)).toEqual(['shift', 'dialog', 'backup', 'sync']);
    expect(waitReasons([], [], false)).toEqual([]);
  });
});
