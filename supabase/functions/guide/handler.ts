// HTTP layer of the `guide` function, with its dependencies injected so it can
// be tested without a network, a model or a database.
//
// Order of checks (docs/designs/in_app_guide.md §7.2): method -> body ->
// validation -> region -> key present -> quota -> model -> re-check -> answer.
// Nothing about the question or the answer is stored or logged: the only log
// line is one outcome word.
import { readJsonBody } from "../_shared/read_json_body.ts";
import type { ModelClient, ModelResult } from "./model.ts";
import { buildUser, SCHEMA, SYSTEM } from "./prompt.ts";
import {
  EXERCISE_IDS,
  hasHiddenChars,
  MAX_BODY_BYTES,
  parseRequest,
  runeLength,
} from "./validate.ts";

export type Deps = {
  apiKey: string | undefined;
  model: ModelClient | null;
  takeQuota(): Promise<"ok" | "limit" | "no_user">;
  giveBack(): Promise<void>;
  now?: () => number;
};

export const MAX_ANSWER = 400;
export const DEADLINE_MS = 12_000;

// EEA + Switzerland + UK: Gemini's unpaid services may not be offered there
// (terms effective 2026-03-23, read 2026-12-21).
const BLOCKED_REGIONS = new Set(
  ("AT BE BG HR CY CZ DK EE FI FR DE GR HU IE IT LV LT LU MT NL PL PT RO SK " +
    "SI ES SE IS LI NO CH GB").split(" "),
);

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), { status, headers: HEADERS });
}

/** Logs one outcome word, nothing else, and answers with `{error}`. */
function fail(code: string, status: number): Response {
  console.log(JSON.stringify({ event: "guide", outcome: code }));
  return json({ error: code }, status);
}

function cleanAnswer(raw: unknown): string {
  if (typeof raw !== "string") return "";
  // Drop control and bidi characters one code point at a time.
  let out = "";
  for (const ch of raw) if (!hasHiddenChars(ch)) out += ch;
  return [...out.trim()].slice(0, MAX_ANSWER).join("").trim();
}

export async function handleGuide(
  req: Request,
  deps: Deps,
): Promise<Response> {
  if (req.method !== "POST") return fail("method_not_allowed", 405);

  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (!body.ok) {
    return body.reason === "too_large"
      ? fail("too_large", 413)
      : fail("invalid_request", 400);
  }
  const parsed = parseRequest(body.value);
  if (!parsed.ok) return fail("invalid_request", 400);
  const request = parsed.req;

  // The header is present only if the platform adds it; the app checks the
  // region too (PR 3).
  const country = (req.headers.get("cf-ipcountry") ?? "").toUpperCase();
  if (BLOCKED_REGIONS.has(country)) return fail("region", 451);

  if (!deps.apiKey || deps.model === null) return fail("not_configured", 503);

  const quota = await deps.takeQuota();
  if (quota === "limit") return fail("quota", 429);
  if (quota === "no_user") return fail("unauthorized", 401);

  // From here on a question is counted; give it back unless we answer.
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), DEADLINE_MS);
  let result: ModelResult;
  try {
    result = await deps.model.answer(
      { system: SYSTEM, user: buildUser(request), schema: SCHEMA },
      controller.signal,
    );
  } catch {
    result = { kind: "failed" as const, reason: "threw" };
  } finally {
    clearTimeout(timer);
  }

  if (result.kind === "busy") {
    await deps.giveBack();
    return fail("busy", 429);
  }
  if (result.kind === "failed") {
    await deps.giveBack();
    return controller.signal.aborted
      ? fail("timeout", 504)
      : fail("model_failed", 502);
  }

  const reply = result.json;
  const record = reply !== null && typeof reply === "object"
    ? reply as Record<string, unknown>
    : {};
  const answer = cleanAnswer(record.answer);
  if (answer === "" || runeLength(answer) > MAX_ANSWER) {
    await deps.giveBack();
    return fail("model_failed", 502);
  }

  const action = typeof record.action === "string" &&
      request.actions.includes(record.action)
    ? record.action
    : null;
  const exerciseId = action === "howToExercise" &&
      typeof record.exercise_id === "string" &&
      EXERCISE_IDS.includes(record.exercise_id)
    ? record.exercise_id
    : null;

  console.log(JSON.stringify({ event: "guide", outcome: "ok" }));
  return json({ answer, action, exercise_id: exerciseId }, 200);
}
