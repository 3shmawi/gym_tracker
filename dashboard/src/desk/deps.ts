import type { BackupCommands, RestoreStep } from '../desksync/backup';
import type { CompletePairingInput } from '../desksync/pairing';
import type { PhotoCommands } from '../desksync/photos';
import type { PinApi } from '../desksync/pin';
import type { StaffSession } from '../desksync/staff';
import type { DeskStore } from '../desksync/store';
import type { Syncer } from '../desksync/sync';
import type { CameraApi } from './photoCapture';

/** Everything the desk screens use, built once in `desk/main.tsx` (the composition root). */
export interface DeskDeps {
  store: DeskStore;
  syncer: Syncer;
  backup: BackupCommands;
  /** Member photos on this PC. */
  photos: PhotoCommands;
  pin: PinApi;
  staff: StaffSession;
  /** The whole first-run flow (`completePairing`), resumable. */
  completePairing: (input: CompletePairingInput) => Promise<void>;
  /** Dev debug screen only. */
  pair: (code: string, deviceName: string) => Promise<void>;
  /** Dev debug screen only: the Cloud restore of a new PC. */
  restoreCloud: (onProgress: (step: RestoreStep) => void) => Promise<void>;
  appVersion: () => Promise<string>;
  /** Puts text on the clipboard (the support report). */
  copyText: (text: string) => Promise<void>;
  /** Opens the print window (the member cards). */
  print: () => void;
  /** The camera (`getUserMedia`), behind an interface so tests can fake it. */
  camera: CameraApi;
}
