// Shared by the Edge Functions: read a request body of bounded size without
// trusting what the client declares. (`_shared` is not deployed as a function
// of its own.)

export type BytesResult =
  | { ok: true; bytes: Uint8Array }
  | { ok: false; reason: "too_large" | "no_body" | "read_failed" };

/**
 * Reads at most [maxBytes] of the body. A declared `content-length` over the
 * limit is refused unread; otherwise the stream is counted as it arrives and
 * cancelled the moment it passes the limit.
 */
export async function readBodyBytes(
  req: Request,
  maxBytes: number,
): Promise<BytesResult> {
  const declared = req.headers.get("content-length");
  if (declared !== null && Number(declared) > maxBytes) {
    return { ok: false, reason: "too_large" };
  }
  if (req.body === null) return { ok: false, reason: "no_body" };

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel();
        return { ok: false, reason: "too_large" };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, reason: "read_failed" };
  }

  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, bytes };
}
