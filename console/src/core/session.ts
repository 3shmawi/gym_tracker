// The session token lives here and nowhere else: not in storage, the URL, the
// DOM or a log. A reload signs out.
import { remaining, type Times } from './clock.ts';

let token: string | null = null;
const NONE: Times = { enrol: false, signedInAt: 0, lastCallAt: 0 };
let times = NONE;
/** Changes with every sign-in and sign-out: an answer from before is dropped. */
let epoch = 0;

export function startSession(value: string, now = Date.now(), enrol = false): void {
  token = value;
  times = { enrol, signedInAt: now, lastCallAt: now };
  epoch++;
}

export function endSession(): void {
  token = null;
  times = NONE;
  epoch++;
}

export function touchSession(sentAt: number): void {
  if (token !== null) times = { ...times, lastCallAt: Math.max(times.lastCallAt, sentAt) };
}

export const sessionToken = (): string | null => token;
export const sessionEpoch = (): number => epoch;
export const sessionTimes = (): Times => times;
export const sessionLeft = (now = Date.now()): number => (token === null ? 0 : remaining(times, now));
