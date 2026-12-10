// The text the owner sends to support when txs are rejected or blocked
// (docs/features/desk.md, W1b). It carries counts, short codes, the app
// version and the desk's state. Never rows, names, amounts, ids or keys:
// the builder takes numbers and code lists only, and codes that do not look
// like a code are replaced.
import type { Mode, ChipKind } from './deskState';

export interface DiagnosticsInput {
  appVersion: string;
  deskState: string | null;
  license: string | null;
  mode: Mode;
  chip: ChipKind;
  pending: number;
  /** Refused txs by status and server code. */
  refused: { status: string; code: string | null; count: number }[];
  lastPushAt: number | null;
  lastPullAt: number | null;
  lastSnapshotAt: number | null;
  lastLocalCopyAt: number | null;
  /** Short codes of the last sync / snapshot / local copy errors. */
  errorCodes: (string | null)[];
}

const CODE = /^[a-z0-9_]{1,40}$/;
const VERSION = /^[0-9A-Za-z.+-]{1,32}$/;
const STATUS = new Set(['rejected', 'blocked']);
const safe = (value: string | null | undefined): string => (value !== null && value !== undefined && CODE.test(value) ? value : value === null || value === undefined ? 'none' : 'other');
const when = (ms: number | null): string => (ms === null ? 'never' : new Date(ms).toISOString());

export function buildDiagnostics(input: DiagnosticsInput): string {
  const lines = [
    'Azm Desk report (counts and codes only: no names, no amounts, no keys)',
    `app version: ${VERSION.test(input.appVersion) ? input.appVersion : 'unknown'}`,
    `desk state: ${safe(input.deskState)}`,
    `license: ${safe(input.license)}`,
    `mode: ${input.mode}`,
    `sync chip: ${input.chip}`,
    `operations waiting: ${Math.max(0, Math.trunc(input.pending))}`,
  ];
  for (const row of input.refused) {
    lines.push(`${STATUS.has(row.status) ? row.status : 'other'}: ${Math.max(0, Math.trunc(row.count))} x ${safe(row.code)}`);
  }
  lines.push(`last push: ${when(input.lastPushAt)}`);
  lines.push(`last pull: ${when(input.lastPullAt)}`);
  lines.push(`last cloud copy: ${when(input.lastSnapshotAt)}`);
  lines.push(`last local copy: ${when(input.lastLocalCopyAt)}`);
  lines.push(`last errors: ${input.errorCodes.filter((c): c is string => c !== null).map((c) => safe(c)).join(', ') || 'none'}`);
  return `${lines.join('\n')}\n`;
}
