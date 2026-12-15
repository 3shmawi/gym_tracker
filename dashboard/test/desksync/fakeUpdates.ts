import type { CheckOutcome, UpdateCommands, UpdateOutcome, UpdateStatus } from '../../src/desksync/updates';

/** The Rust update commands as a script: set what the next calls answer, read what was called. */
export interface FakeUpdates extends UpdateCommands {
  status_: UpdateStatus;
  /** What `check` answers next (or the error code it rejects with). */
  checkAnswer: CheckOutcome | { error: string };
  downloadError: string | null;
  installError: string | null;
  outcome: UpdateOutcome | null;
  calls: { check: number; download: number; install: number };
}

const BASE: UpdateStatus = { version: '1.0.0', set_up: true, last_check_at: null, phase: 'idle', percent: 0, available: null, paused: false, error: null };

export function fakeUpdateCommands(initial: Partial<UpdateStatus> = {}): FakeUpdates {
  const fake: FakeUpdates = {
    status_: { ...BASE, ...initial },
    checkAnswer: { state: 'none' },
    downloadError: null,
    installError: null,
    outcome: null,
    calls: { check: 0, download: 0, install: 0 },
    status() {
      return Promise.resolve({ ...fake.status_ });
    },
    check() {
      fake.calls.check += 1;
      const answer = fake.checkAnswer;
      fake.status_ = { ...fake.status_, last_check_at: 1_765_300_000_000 };
      if ('error' in answer) {
        fake.status_.error = 'check';
        // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
        return Promise.reject(answer.error);
      }
      fake.status_.error = null;
      fake.status_.paused = answer.state === 'paused';
      fake.status_.available = answer.state === 'available' ? { version: answer.version, rollback: answer.rollback } : null;
      return Promise.resolve(answer);
    },
    download() {
      fake.calls.download += 1;
      if (fake.downloadError !== null) {
        fake.status_ = { ...fake.status_, phase: 'idle', error: 'download' };
        // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
        return Promise.reject(fake.downloadError);
      }
      fake.status_ = { ...fake.status_, phase: 'ready', percent: 100, error: null };
      return Promise.resolve();
    },
    install() {
      fake.calls.install += 1;
      // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
      return fake.installError === null ? Promise.resolve() : Promise.reject(fake.installError);
    },
    takeOutcome() {
      const outcome = fake.outcome;
      fake.outcome = null;
      return Promise.resolve(outcome);
    },
  };
  return fake;
}
