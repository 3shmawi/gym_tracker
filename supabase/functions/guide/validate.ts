// Pure input checks for the `guide` function. Everything a caller sends is
// hostile until proven otherwise: types, sizes, control and bidi characters,
// unknown keys and unknown action ids.
import shared from "./actions.json" with { type: "json" };

export const MAX_BODY_BYTES = 8192;
export const MAX_QUESTION = 300;
export const MAX_ACTIONS = 18;

export const ACTION_IDS: readonly string[] = shared.actions.map((a) => a.id);
export const EXERCISE_IDS: readonly string[] = shared.exercises;

export type GuideRequest = {
  q: string;
  lang: "en" | "ar";
  screen: string;
  actions: string[];
};

export type ParseResult =
  | { ok: true; req: GuideRequest }
  | { ok: false };

// C0 and C1 control characters (U+0000–U+001F, U+007F–U+009F).
// deno-lint-ignore no-control-regex
const CONTROL = /[\u0000-\u001F\u007F-\u009F]/;
// Bidi controls: embeddings/overrides, isolates, LRM, RLM, ALM.
const BIDI = /[\u202A-\u202E\u2066-\u2069\u200E\u200F\u061C]/;

/** True when the text has a control or bidi control character. */
export function hasHiddenChars(text: string): boolean {
  return CONTROL.test(text) || BIDI.test(text);
}

/** Number of code points ("runes"), so an emoji counts once. */
export function runeLength(text: string): number {
  let n = 0;
  for (const _ of text) n++;
  return n;
}

const KEYS = ["q", "lang", "screen", "actions"];

/**
 * `{q, lang, screen, actions}`, nothing else.
 *
 * `summary` (the training summary, design §9 / G3) is refused on purpose: it
 * would send body and training numbers to Gemini's free tier, where human
 * reviewers may read them, so it needs a paid tier (owner decisions
 * 2026-12-21). A present `summary` is therefore an invalid request.
 */
export function parseRequest(value: unknown): ParseResult {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    return { ok: false };
  }
  const record = value as Record<string, unknown>;
  const keys = Object.keys(record);
  if (keys.length !== KEYS.length || !keys.every((k) => KEYS.includes(k))) {
    return { ok: false };
  }

  if (typeof record.q !== "string") return { ok: false };
  const q = record.q.trim();
  const length = runeLength(q);
  if (length < 1 || length > MAX_QUESTION || hasHiddenChars(q)) {
    return { ok: false };
  }

  if (record.lang !== "en" && record.lang !== "ar") return { ok: false };
  const lang: "en" | "ar" = record.lang;

  if (
    typeof record.screen !== "string" || !/^[a-z_]{1,40}$/.test(record.screen)
  ) {
    return { ok: false };
  }

  const actions = record.actions;
  if (
    !Array.isArray(actions) || actions.length < 1 ||
    actions.length > MAX_ACTIONS
  ) {
    return { ok: false };
  }
  const seen = new Set<string>();
  for (const a of actions) {
    if (typeof a !== "string" || !ACTION_IDS.includes(a) || seen.has(a)) {
      return { ok: false };
    }
    seen.add(a);
  }

  return {
    ok: true,
    req: { q, lang, screen: record.screen, actions: [...actions] },
  };
}
