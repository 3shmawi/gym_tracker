// Shared by the Edge Functions: read a small JSON body without trusting its
// size. (`_shared` is not deployed as a function of its own.)

import { readBodyBytes } from "./read_body_bytes.ts";

/** A request body is a tiny JSON object; anything bigger is refused unread. */
export const MAX_BODY_BYTES = 1024;

export type BodyResult =
  | { ok: true; value: unknown }
  | { ok: false; reason: "too_large" | "invalid_json" };

/** Reads at most [maxBytes] of the body, then parses it as JSON. */
export async function readJsonBody(
  req: Request,
  maxBytes: number = MAX_BODY_BYTES,
): Promise<BodyResult> {
  const read = await readBodyBytes(req, maxBytes);
  if (!read.ok) {
    return {
      ok: false,
      reason: read.reason === "too_large" ? "too_large" : "invalid_json",
    };
  }
  const bytes = read.bytes;
  try {
    const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    return { ok: true, value: JSON.parse(text) };
  } catch {
    return { ok: false, reason: "invalid_json" };
  }
}
