// The text rules of an announcement (docs/designs/gym_announcements.md A4). One
// definition, two copies: this file and private.announce_clean (migration 0044),
// both tested on supabase/tests/fixtures/announce_text_cases.json.
//
//   * removed: U+0000-0008, U+000B-001F (so \r too), U+007F-009F, U+061C,
//     U+200B-200F, U+202A-202E, U+2060, U+2066-2069, U+FEFF;
//   * a tab becomes a space;
//   * title: a newline becomes a space; trimmed (spaces only);
//   * body: trailing spaces of each line removed, 3 or more newlines become 2,
//     trimmed (spaces and newlines);
//   * lengths in code points: title 1-60, body 1-500.

export const TITLE_MAX = 60;
export const BODY_MAX = 500;
/** The preview of the message: its first line, cut to this many code points. */
export const PREVIEW_MAX = 80;

// eslint-disable-next-line no-control-regex
const STRIP = /[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/g;

/** The length in code points (an emoji is one, not two). */
export function codePoints(text: string): number {
  return Array.from(text).length;
}

/** The first `max` code points. */
function head(text: string, max: number): string {
  return Array.from(text).slice(0, max).join('');
}

/** The text as the server will store it, or null when it is not valid (empty, or too long once clean). */
export function cleanAnnounce(text: string, isTitle: boolean): string | null {
  if (typeof text !== 'string') return null;
  let v = text.replace(/\t/g, ' ').replace(STRIP, '');
  if (isTitle) v = v.replace(/\n/g, ' ').replace(/^ +| +$/g, '');
  else v = v.replace(/ +(?=\n|$)/g, '').replace(/\n{3,}/g, '\n\n').replace(/^[ \n]+|[ \n]+$/g, '');
  const n = codePoints(v);
  return n >= 1 && n <= (isTitle ? TITLE_MAX : BODY_MAX) ? v : null;
}

/** The message in the preview card: up to its first line break, cut to 80 code points with an ellipsis. */
export function previewBody(body: string): string {
  const first = body.split('\n', 1)[0] ?? '';
  const cut = codePoints(first) > PREVIEW_MAX;
  const more = cut || first.length < body.length;
  const line = cut ? head(first, PREVIEW_MAX) : first;
  return more ? `${line}…` : line;
}
