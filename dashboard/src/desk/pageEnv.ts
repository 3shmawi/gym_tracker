import type { DeskCtx } from '../desksync/ctx';
import { uuidv7 } from '../desksync/ids';
import type { StaffRow } from '../desksync/staff';
import type { RequestOwner } from './BackupPage';
import type { DeskDeps } from './deps';
import type { UpdateUi } from './updateUi';

/** What every desk page gets from the shell. */
export interface PageEnv {
  deps: DeskDeps;
  ctx: DeskCtx;
  /** The person at the counter. */
  staff: StaffRow;
  /** Trial over or locked: lists and search work, writes are off. */
  readOnly: boolean;
  requestOwner: RequestOwner;
  /** Changes when data may have changed (a write here, a sync pull): pages read again. */
  refresh: string;
  /** A write happened: every page reads again. */
  changed: () => void;
  /** A short message in the status line under the top bar. */
  notify: (text: string, opts?: { error?: boolean; undo?: { label: string; run: () => void } }) => void;
  openMember: (customerId: string) => void;
  /** The sale screen (new subscription or renewal) of a member. */
  sell: (customerId: string) => void;
  /** The Settings page. */
  openSettings: () => void;
  newMember: () => void;
  editMember: (customerId: string) => void;
  /** The gym's name (the cards and sheets carry it). */
  gymName: string;
  /** The owner's PIN opened the Follow-up page for this person (they lack `remind`). */
  remindUnlocked: boolean;
  /** The owner's PIN opened the Requests page for this person (they lack `requests`). */
  requestsUnlocked?: boolean | undefined;
  /** An update is ready (the Cash page offers the restart once the shift is closed). */
  update?: UpdateUi | null | undefined;
}

export const ctxOf = (deps: Pick<DeskDeps, 'store'>): DeskCtx => ({ store: deps.store, clock: () => Date.now(), newId: uuidv7 });
