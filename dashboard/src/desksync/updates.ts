// Updates of Azm Desk (docs/designs/desk_releases.md 6.7, 6.11). Rust does all
// of it (src-tauri/src/update.rs): it asks the feed, decides, downloads and
// checks the signature, makes the pre-update copy and installs. The webview
// never sees a URL, a signature or the desk key. This module decides WHEN
// (a check 2 minutes after start, then hourly; a failed download is retried
// after 5 and 30 minutes) and WHETHER the install button may be pressed (never
// while something the cashier or the desk is doing could be cut short).
// Errors are short codes. Nothing here is logged.
import { invoke } from '@tauri-apps/api/core';

/** The state Rust reports (`update_status`). */
export interface UpdateStatus {
  version: string;
  /** False while the committed public key is the placeholder: updates are not set up. */
  set_up: boolean;
  last_check_at: number | null;
  phase: 'idle' | 'checking' | 'downloading' | 'ready';
  percent: number;
  available: { version: string; rollback: boolean } | null;
  paused: boolean;
  /** The stage of the last failure. */
  error: 'check' | 'download' | 'signature' | null;
}

export type CheckOutcome =
  | { state: 'not_set_up' | 'not_paired' | 'none' | 'paused' }
  | { state: 'available'; version: string; rollback: boolean }
  | { state: 'refused'; reason: string };

/** What happened to the update the last run began. */
export type UpdateOutcome = { kind: 'installed' | 'failed'; from: string; to: string };

/** The Rust commands. */
export interface UpdateCommands {
  status(): Promise<UpdateStatus>;
  check(): Promise<CheckOutcome>;
  download(): Promise<void>;
  install(): Promise<void>;
  takeOutcome(): Promise<UpdateOutcome | null>;
}

export function tauriUpdates(): UpdateCommands {
  return {
    status: () => invoke<UpdateStatus>('update_status'),
    check: () => invoke<CheckOutcome>('update_check'),
    download: () => invoke<undefined>('update_download'),
    install: () => invoke<undefined>('update_install'),
    takeOutcome: () => invoke<UpdateOutcome | null>('update_take_outcome'),
  };
}

/** Why the "Restart to update" button waits. Each has a text `dk.update.wait.<reason>`. */
export type WaitReason = 'shift' | 'dialog' | 'printing' | 'backup' | 'restore' | 'import' | 'pairing' | 'upload' | 'sync';

export const FIRST_CHECK_MS = 2 * 60_000;
export const CHECK_EVERY_MS = 3_600_000;
/** After a failed download: the next tries (then the next hourly check). */
export const DOWNLOAD_RETRY_MS: readonly number[] = [5 * 60_000, 30 * 60_000];
const POLL_MS = 1000;

export interface UpdateSnapshot {
  /** The last `update_status`, or null before the first answer. */
  status: UpdateStatus | null;
  checking: boolean;
  /** `check` failed (offline, server error): a short code. */
  checkError: string | null;
  installing: boolean;
  /** `update_install` came back with a code (the app is still the old version). */
  installError: string | null;
  /** The update is downloaded, checked and waits for the restart. */
  ready: { version: string; rollback: boolean } | null;
  /** The outcome of the last run's update, until it is dismissed. */
  outcome: UpdateOutcome | null;
  /** Activities that must not be cut short, held by the screens that run them. */
  holds: WaitReason[];
}

export interface UpdaterOptions {
  commands: UpdateCommands;
  /** Test hooks. */
  setTimer?: (run: () => void, ms: number) => unknown;
  clearTimer?: (id: unknown) => void;
}

/**
 * The scheduler and the state the screens read. Built once in `desk/main.tsx`
 * (the composition root); `start()` begins the 2-minute and hourly checks.
 */
export class Updater {
  private readonly commands: UpdateCommands;
  private readonly setTimer: (run: () => void, ms: number) => unknown;
  private readonly clearTimer: (id: unknown) => void;
  private readonly listeners = new Set<(snapshot: UpdateSnapshot) => void>();
  private readonly holdList: WaitReason[] = [];
  private state: UpdateSnapshot = { status: null, checking: false, checkError: null, installing: false, installError: null, ready: null, outcome: null, holds: [] };
  private timer: unknown = null;
  private poll: unknown = null;
  private retry = 0;
  private running = false;
  private started = false;

  constructor(options: UpdaterOptions) {
    this.commands = options.commands;
    this.setTimer = options.setTimer ?? ((run, ms) => setTimeout(run, ms));
    this.clearTimer = options.clearTimer ?? ((id) => { clearTimeout(id as ReturnType<typeof setTimeout>); });
  }

  getSnapshot = (): UpdateSnapshot => this.state;

  subscribe = (listener: (snapshot: UpdateSnapshot) => void): (() => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  private set(patch: Partial<UpdateSnapshot>): void {
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners) listener(this.state);
  }

  /** Reads what happened to the last update, then waits for the first check. */
  start(): void {
    if (this.started) return;
    this.started = true;
    void this.commands.takeOutcome().then(
      (outcome) => { if (outcome !== null) this.set({ outcome }); },
      () => undefined,
    );
    void this.refreshStatus();
    this.schedule(FIRST_CHECK_MS, () => void this.cycle());
  }

  stop(): void {
    this.started = false;
    if (this.timer !== null) this.clearTimer(this.timer);
    this.timer = null;
    this.stopPoll();
  }

  private schedule(ms: number, run: () => void): void {
    if (this.timer !== null) this.clearTimer(this.timer);
    this.timer = this.setTimer(() => {
      this.timer = null;
      run();
    }, ms);
  }

  /** A screen is doing something an update must wait for. Call the result to let go. */
  hold(reason: WaitReason): () => void {
    this.holdList.push(reason);
    this.set({ holds: [...this.holdList] });
    let released = false;
    return () => {
      if (released) return;
      released = true;
      const at = this.holdList.indexOf(reason);
      if (at >= 0) this.holdList.splice(at, 1);
      this.set({ holds: [...this.holdList] });
    };
  }

  dismissOutcome(): void {
    this.set({ outcome: null });
  }

  /** Reads Rust's state again (Settings does when it opens). */
  async refresh(): Promise<void> {
    await this.refreshStatus();
  }

  private async refreshStatus(): Promise<void> {
    try {
      const status = await this.commands.status();
      this.set({ status, ready: status.phase === 'ready' && status.available !== null ? status.available : null });
    } catch {
      /* the old status stays */
    }
  }

  private startPoll(): void {
    if (this.poll !== null) return;
    const tick = (): void => {
      void this.refreshStatus().then(() => {
        if (this.poll !== null) this.poll = this.setTimer(tick, POLL_MS);
      });
    };
    this.poll = this.setTimer(tick, POLL_MS);
  }

  private stopPoll(): void {
    if (this.poll !== null) this.clearTimer(this.poll);
    this.poll = null;
  }

  /** "Check now" (Settings, owner only) and the scheduled check. Returns what the check found. */
  async checkNow(): Promise<CheckOutcome | null> {
    if (this.running || this.state.checking) return null;
    this.running = true;
    this.set({ checking: true, checkError: null });
    let outcome: CheckOutcome | null = null;
    try {
      outcome = await this.commands.check();
      this.set({ checking: false });
    } catch (error) {
      this.set({ checking: false, checkError: code(error) });
    }
    await this.refreshStatus();
    this.running = false;
    return outcome;
  }

  /** One scheduled round: check, then download what was offered, then wait an hour. */
  private async cycle(): Promise<void> {
    const outcome = await this.checkNow();
    if (outcome?.state === 'available') {
      await this.download();
    } else {
      this.retry = 0;
      this.schedule(CHECK_EVERY_MS, () => void this.cycle());
    }
  }

  /** Downloads the offer (also after "Check now"). A failure is retried after 5 min, then 30 min, then the hourly check. */
  async download(): Promise<void> {
    this.startPoll();
    try {
      await this.commands.download();
      this.retry = 0;
      this.stopPoll();
      await this.refreshStatus();
      this.schedule(CHECK_EVERY_MS, () => void this.cycle());
    } catch {
      this.stopPoll();
      await this.refreshStatus();
      const wait = DOWNLOAD_RETRY_MS[this.retry];
      if (wait === undefined) {
        this.retry = 0;
        this.schedule(CHECK_EVERY_MS, () => void this.cycle());
      } else {
        this.retry += 1;
        this.schedule(wait, () => void this.download());
      }
    }
  }

  /** Check now, then download (what the Settings button does). */
  async checkAndDownload(): Promise<CheckOutcome | null> {
    const outcome = await this.checkNow();
    if (outcome?.state === 'available') await this.download();
    return outcome;
  }

  /**
   * Restart to update. [waiting] are the reasons the screens know (an open shift, a dialog,
   * printing); the holds of the running work are added. Nothing happens while any is left.
   */
  async install(waiting: readonly WaitReason[]): Promise<boolean> {
    if (waiting.length > 0 || this.state.holds.length > 0 || this.state.ready === null || this.state.installing) return false;
    this.set({ installing: true, installError: null });
    try {
      await this.commands.install();
      // The app exits when the installer starts; returning at all is unusual.
      return true;
    } catch (error) {
      this.set({ installing: false, installError: code(error) });
      await this.refreshStatus();
      return false;
    }
  }

  dismissInstallError(): void {
    this.set({ installError: null });
  }
}

function code(error: unknown): string {
  return typeof error === 'string' && /^[a-z_]{1,32}$/.test(error) ? error : 'failed';
}

/** All the reasons the button must wait, in the order the tooltip names them. */
export function waitReasons(ui: readonly WaitReason[], holds: readonly WaitReason[], syncing: boolean): WaitReason[] {
  const all = new Set<WaitReason>([...ui, ...holds]);
  if (syncing) all.add('sync');
  const order: WaitReason[] = ['shift', 'dialog', 'printing', 'backup', 'restore', 'import', 'pairing', 'upload', 'sync'];
  return order.filter((reason) => all.has(reason));
}
