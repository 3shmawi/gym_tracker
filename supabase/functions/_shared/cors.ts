// CORS for the Edge Functions the owner web calls from the browser (supabase-js
// `functions.invoke` / `fetch`). Shared by `notify_members` and
// `gym_pictures`. (`_shared` is not deployed as a function of its own.)

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

function forbiddenOrigin(): Response {
  return new Response(
    JSON.stringify({ ok: false, error: "forbidden_origin" }),
    { status: 403, headers: HEADERS },
  );
}

/**
 * The owner web calls this function from the browser (supabase-js
 * `functions.invoke`), so it needs CORS: without it the browser blocks the
 * call and the news waits for the slow `admin_push` sweep. Only the owner
 * web's own origin is allowed.
 */
export const ALLOWED_ORIGINS: readonly string[] = [
  "https://azmm-dash.pages.dev",
];

/** The headers supabase-js sends with `functions.invoke`. */
const ALLOWED_HEADERS =
  "authorization, apikey, x-client-info, content-type, x-region";

function corsFor(origin: string | null): Record<string, string> {
  if (origin === null || !ALLOWED_ORIGINS.includes(origin)) return {};
  return { "access-control-allow-origin": origin, vary: "origin" };
}

/** The answer to a CORS preflight: 204 for the owner web, 403 otherwise. */
export function preflight(origin: string | null): Response {
  const cors = corsFor(origin);
  if (cors["access-control-allow-origin"] === undefined) {
    return forbiddenOrigin();
  }
  return new Response(null, {
    status: 204,
    headers: {
      ...cors,
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": ALLOWED_HEADERS,
      "access-control-max-age": "600",
    },
  });
}

/** [res] with the CORS headers for [origin] (none for another origin). */
export function withCors(res: Response, origin: string | null): Response {
  const cors = corsFor(origin);
  if (cors["access-control-allow-origin"] === undefined) return res;
  const headers = new Headers(res.headers);
  for (const [key, value] of Object.entries(cors)) headers.set(key, value);
  return new Response(res.body, { status: res.status, headers });
}
