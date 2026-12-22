// The server's rule for text one person writes for another (private.plain_text_ok,
// migration 0060): 1..max characters, no control characters but a new line, no
// direction controls. U+2028 and U+2029 are refused too, as the app does.
// Trimming is the caller's business.

// Direction controls reorder text on screen.
export const BIDI = /[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g;
// eslint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u2028\u2029]/;

export type PlainTextProblem = 'empty' | 'too_long' | 'bad_chars';

export function plainTextProblem(value: string, max: number): PlainTextProblem | null {
  if (value === '') return 'empty';
  // Characters, not UTF-16 units: an emoji counts once, as on the server.
  if (Array.from(value).length > max) return 'too_long';
  if (CONTROL.test(value) || new RegExp(BIDI.source).test(value)) return 'bad_chars';
  return null;
}
