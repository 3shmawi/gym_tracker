import type { DoorCodeCheckResult, DoorCodeRotateResult, LinkCodeResult, RequestDecideInput } from '../desksync/api';
import type { BackupCommands, RestoreStep } from '../desksync/backup';
import type { CompletePairingInput } from '../desksync/pairing';
import type { OpenWhatsapp } from '../desksync/openWhatsapp';
import type { SaveCardImage } from '../desksync/saveCardImage';
import type { PhotoCommands } from '../desksync/photos';
import type { PinApi } from '../desksync/pin';
import type { StaffSession } from '../desksync/staff';
import type { DeskStore } from '../desksync/store';
import type { Syncer } from '../desksync/sync';
import type { Updater } from '../desksync/updates';
import type { CameraApi } from './photoCapture';

/** Everything the desk screens use, built once in `desk/main.tsx` (the composition root). */
export interface DeskDeps {
  store: DeskStore;
  syncer: Syncer;
  backup: BackupCommands;
  /** Updates: the scheduler and its state (Rust does the work, `desksync/updates.ts`). */
  updates: Updater;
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
  /** Asks the server for a link code for a customer (`desk_api` `link_code`). */
  linkCode: (customerId: string) => Promise<LinkCodeResult>;
  /** Is this the gym's current door check-in code (`desk_api` `door_code_check`)? */
  doorCodeCheck: (code: string) => Promise<DoorCodeCheckResult>;
  /** Makes a new door check-in code (`desk_api` `door_code_rotate`). */
  doorCodeRotate: () => Promise<DoorCodeRotateResult>;
  /** Decides a member request online (`desk_api` `request_decide`). */
  requestDecide: (input: RequestDecideInput) => Promise<{ ok: true }>;
  /** The camera (`getUserMedia`), behind an interface so tests can fake it. */
  camera: CameraApi;
  /** Opens WhatsApp for a number and a message (the Rust command `open_whatsapp`). */
  openWhatsapp: OpenWhatsapp;
  /** Saves a member card PNG to Downloads, answers the file name (the Rust command `save_card_image`). */
  saveCardImage: SaveCardImage;
}
