// The send loop shared by the push senders (desk_api/push.ts for the owner's
// Web Push alerts, notify_members for the members' FCM notifications): a small
// worker pool and one guarded request. (`_shared` is not deployed as a function
// of its own.)

/** Requests in flight at once. */
export const PARALLEL = 8;
/** One request may take this long. */
export const TIMEOUT_MS = 10_000;

/**
 * Runs [worker] on every item with at most [parallel] in flight. The worker
 * handles its own errors; items are taken in order.
 */
export async function runPool<T>(
  items: readonly T[],
  worker: (item: T) => Promise<void>,
  parallel: number = PARALLEL,
): Promise<void> {
  let next = 0;
  const loop = async () => {
    for (;;) {
      const index = next++;
      if (index >= items.length) return;
      await worker(items[index]);
    }
  };
  await Promise.all(
    Array.from({ length: Math.min(parallel, items.length) }, loop),
  );
}

/**
 * One request to a push service: a redirect is never followed (the answer is the
 * redirect itself, so a push service cannot send us elsewhere) and it is
 * aborted after [timeoutMs]. The caller reads or cancels the body.
 */
export function sendRequest(
  doFetch: (url: string, init: RequestInit) => Promise<Response>,
  url: string,
  init: RequestInit,
  timeoutMs: number = TIMEOUT_MS,
): Promise<Response> {
  return doFetch(url, {
    ...init,
    redirect: "manual",
    signal: AbortSignal.timeout(timeoutMs),
  });
}
