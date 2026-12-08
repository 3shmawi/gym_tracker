// HTTP layer of review_sign_in, with its dependencies injected so it can be
// tested without a network or a database.
//
// Two actions (docs/designs/review_sign_in.md §3):
//   start  {email}        -> {ok:true, review:boolean}; the same answer shape
//                            and status for every email, so only "review:true"
//                            tells the app to skip the emailed code.
//   verify {email, code}  -> a real session (access + refresh token), only
//                            after the database function says the code matches.
//
// The tokens are minted only after that match; no other path reaches
// `mint`. The only thing ever logged is one result word.
import {
  clientIp,
  MAX_BODY_BYTES,
  parseReviewBody,
  readJsonBody,
} from "./validate.ts";

export type CheckResult = {
  result: string;
  userId: string | null;
};

export type Deps = {
  /** public.review_sign_in_start: true only for the review email with a code set. */
  start(email: string): Promise<boolean>;
  /** public.review_sign_in_check: throttle, HMAC compare, attempt row. */
  check(input: {
    email: string;
    code: string;
    ip: string;
  }): Promise<CheckResult>;
  /** Looks the user up by id and mints a session; null when Auth did not
   * return what we need (for example no hashed_token). */
  mint(
    userId: string,
  ): Promise<{ accessToken: string; refreshToken: string } | null>;
};

export type ResultWord =
  | "ok"
  | "wrong"
  | "off"
  | "throttled"
  | "invalid"
  | "error";

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

function json(
  body: unknown,
  status: number,
  extra: Record<string, string> = {},
) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...HEADERS, ...extra },
  });
}

/** Writes the one result word, nothing else, and answers. */
function failure(
  word: Exclude<ResultWord, "ok">,
  status: number,
  extra: Record<string, string> = {},
) {
  console.log(word);
  return json({ ok: false, error: word }, status, extra);
}

export async function handleReview(
  req: Request,
  deps: Deps,
): Promise<Response> {
  if (req.method !== "POST") {
    return json({ ok: false, error: "method_not_allowed" }, 405, {
      allow: "POST",
    });
  }
  if (
    !(req.headers.get("content-type") ?? "").toLowerCase().startsWith(
      "application/json",
    )
  ) {
    return json({ ok: false, error: "unsupported_media_type" }, 415);
  }

  // Size caps first, before any database work.
  const body = await readJsonBody(req, MAX_BODY_BYTES);
  if (!body.ok) return failure("invalid", 400);
  const parsed = parseReviewBody(body.value);
  if (!parsed.ok) return failure("invalid", 400);
  const input = parsed.value;

  if (input.action === "start") {
    let review = false;
    try {
      review = (await deps.start(input.email)) === true;
    } catch {
      // The app falls back to the normal email code when this is not true.
      review = false;
    }
    return json({ ok: true, review }, 200);
  }

  let checked: CheckResult;
  try {
    checked = await deps.check({
      email: input.email,
      code: input.code,
      ip: clientIp(req.headers),
    });
  } catch {
    return failure("error", 500);
  }

  switch (checked.result) {
    case "wrong":
      return failure("wrong", 401);
    case "off":
      return failure("off", 401);
    case "throttled":
      return failure("throttled", 429, { "retry-after": "600" });
    case "ok":
      break;
    default:
      return failure("error", 500);
  }
  if (typeof checked.userId !== "string" || checked.userId === "") {
    return failure("error", 500);
  }

  try {
    const session = await deps.mint(checked.userId);
    if (session === null) return failure("error", 500);
    console.log("ok");
    return json({
      ok: true,
      access_token: session.accessToken,
      refresh_token: session.refreshToken,
    }, 200);
  } catch {
    return failure("error", 500);
  }
}
