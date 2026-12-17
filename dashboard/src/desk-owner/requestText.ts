import { codePoints } from './announceText';

/** The longest decline reason, checking note or closing note (the server's limit). */
export const REQUEST_NOTE_MAX = 200;
// eslint-disable-next-line no-control-regex
const HIDDEN = /[\u0000-\u001F\u007F-\u009F\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/g;

/**
 * Plain text for a decline reason or a note: control and direction characters go, runs of
 * white space become one space, the ends are trimmed. `null` when nothing is left, it is not
 * a string, or it is longer than 200 characters. The server checks it again.
 */
export function cleanRequestText(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const text = value.replace(/\s+/g, ' ').replace(HIDDEN, '').replace(/ +/g, ' ').trim();
  if (text === '' || codePoints(text) > REQUEST_NOTE_MAX) return null;
  return text;
}
