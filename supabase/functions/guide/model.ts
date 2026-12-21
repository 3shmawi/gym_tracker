// The model behind the guide. The handler only knows `ModelClient`, so a later
// provider change touches this file alone.
//
// Gemini Interactions API (read 2026-12-21, aistudio.google.com docs):
// POST /v1beta/interactions, key in the `x-goog-api-key` header (never in the
// URL, so it cannot land in a log), `store: false` always. Nothing here logs
// the key, the request or the reply.

export type ModelResult =
  | { kind: "ok"; json: unknown }
  | { kind: "busy" }
  // `reason` is a short code for the eval and tests (never the key, the
  // request or the reply text); the handler ignores it.
  | { kind: "failed"; reason: string };

export interface ModelClient {
  answer(
    input: { system: string; user: string; schema: object },
    signal: AbortSignal,
  ): Promise<ModelResult>;
}

export const DEFAULT_MODEL = "gemini-3.5-flash-lite";
const MODEL_PATTERN = /^gemini-[a-z0-9.\-]{1,40}$/;

/** `GUIDE_MODEL` (not a secret) if it looks like a Gemini model id. */
export function pickModel(env: string | undefined): string {
  return env !== undefined && MODEL_PATTERN.test(env) ? env : DEFAULT_MODEL;
}

const ENDPOINT =
  "https://generativelanguage.googleapis.com/v1beta/interactions";
const MAX_OUTPUT_TOKENS = 400;

type Fetch = typeof fetch;

export class GeminiClient implements ModelClient {
  constructor(
    private readonly apiKey: string,
    private readonly model: string,
    private readonly fetchFn: Fetch = fetch,
  ) {}

  async answer(
    input: { system: string; user: string; schema: object },
    signal: AbortSignal,
  ): Promise<ModelResult> {
    const body = JSON.stringify({
      model: this.model,
      input: input.user,
      system_instruction: input.system,
      response_format: {
        type: "text",
        mime_type: "application/json",
        schema: input.schema,
      },
      generation_config: {
        max_output_tokens: MAX_OUTPUT_TOKENS,
        thinking_level: "minimal",
      },
      store: false,
    });

    // At most one retry, only on a network error or HTTP >= 500; never on 429.
    let reason = "network";
    for (let attempt = 0; attempt < 2; attempt++) {
      if (signal.aborted) return { kind: "failed", reason: "timeout" };
      let res: Response;
      try {
        res = await this.fetchFn(ENDPOINT, {
          method: "POST",
          headers: {
            "x-goog-api-key": this.apiKey,
            "content-type": "application/json",
          },
          body,
          signal,
        });
      } catch {
        reason = signal.aborted ? "timeout" : "network";
        continue;
      }
      if (res.status === 429) {
        await res.body?.cancel();
        return { kind: "busy" };
      }
      if (res.status >= 500) {
        await res.body?.cancel();
        reason = `http ${res.status}`;
        continue;
      }
      if (!res.ok) {
        await res.body?.cancel();
        return { kind: "failed", reason: `http ${res.status}` };
      }
      return await parse(res);
    }
    return { kind: "failed", reason };
  }
}

async function parse(res: Response): Promise<ModelResult> {
  try {
    const data = await res.json();
    if (data === null || typeof data !== "object") {
      return { kind: "failed", reason: "not an object" };
    }
    const record = data as Record<string, unknown>;
    if (record.status !== "completed" || !Array.isArray(record.steps)) {
      // Only a short, known-shape status word, never free text.
      const status = typeof record.status === "string" &&
          /^[a-z_]{1,30}$/.test(record.status)
        ? record.status
        : "unknown";
      return { kind: "failed", reason: `status ${status}` };
    }
    for (const step of record.steps) {
      if (step === null || typeof step !== "object") continue;
      const s = step as Record<string, unknown>;
      if (s.type !== "model_output" || !Array.isArray(s.content)) continue;
      for (const part of s.content) {
        if (part === null || typeof part !== "object") continue;
        const p = part as Record<string, unknown>;
        if (p.type === "text" && typeof p.text === "string") {
          return { kind: "ok", json: JSON.parse(p.text) };
        }
      }
    }
    return { kind: "failed", reason: "no text" };
  } catch {
    return { kind: "failed", reason: "bad json" };
  }
}
