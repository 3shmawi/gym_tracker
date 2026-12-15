// Google OAuth2 access token for Firebase Cloud Messaging (HTTP v1), from the
// service-account JSON in the secret FCM_SERVICE_ACCOUNT. The same flow as
// scripts/gcp_token.sh: an RS256 JWT (iss = client_email, scope
// https://www.googleapis.com/auth/firebase.messaging, aud = the token URL,
// iat / exp one hour apart) signed with WebCrypto, exchanged at the token URL.
//
// The key and the token are never logged and never returned to a caller; the
// token is kept in memory for at most 55 minutes.
import { sendRequest } from "../_shared/send_pool.ts";

export const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
/** Fixed: the key file's own `token_uri` is not trusted. */
export const TOKEN_URL = "https://oauth2.googleapis.com/token";
/** A cached token is used for at most this long. */
export const TOKEN_CACHE_MS = 55 * 60 * 1000;

export type ServiceAccount = {
  clientEmail: string;
  privateKeyPem: string;
  projectId: string;
};

const PROJECT_ID = /^[a-z0-9-]{4,63}$/;
const EMAIL = /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+$/;

/** The parts of the secret we need, or null when it is empty or not a service-account key. */
export function parseServiceAccount(
  text: string | undefined,
): ServiceAccount | null {
  if (text === undefined || text.trim() === "") return null;
  try {
    const json = JSON.parse(text) as Record<string, unknown>;
    if (json === null || typeof json !== "object") return null;
    const { client_email, private_key, project_id } = json;
    if (
      typeof client_email !== "string" || !EMAIL.test(client_email) ||
      typeof private_key !== "string" ||
      !private_key.includes("BEGIN " + "PRIVATE KEY") ||
      typeof project_id !== "string" || !PROJECT_ID.test(project_id)
    ) return null;
    return {
      clientEmail: client_email,
      privateKeyPem: private_key,
      projectId: project_id,
    };
  } catch {
    return null;
  }
}

function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(
    /=+$/,
    "",
  );
}

function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem.replace(/-----(BEGIN|END) PRIVATE\x20KEY-----/g, "").replace(
    /\s+/g,
    "",
  );
  const binary = atob(body);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

/** The signed JWT assertion for the token request (RS256). */
export async function signAssertion(
  account: ServiceAccount,
  nowSeconds: number,
): Promise<string> {
  const text = (value: unknown) =>
    base64UrlEncode(new TextEncoder().encode(JSON.stringify(value)));
  const header = text({ alg: "RS256", typ: "JWT" });
  const claims = text({
    iss: account.clientEmail,
    scope: FCM_SCOPE,
    aud: TOKEN_URL,
    iat: nowSeconds,
    exp: nowSeconds + 3600,
  });
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(account.privateKeyPem),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(`${header}.${claims}`),
  );
  return `${header}.${claims}.${base64UrlEncode(new Uint8Array(signature))}`;
}

export type TokenSource = {
  /** A valid access token (cached for at most 55 minutes). Throws a fixed-text error. */
  get(): Promise<string>;
  /** Forgets the cached token (after the API said 401 / 403). */
  reset(): void;
};

export function createTokenSource(
  account: ServiceAccount,
  doFetch: (url: string, init: RequestInit) => Promise<Response>,
  now: () => number,
): TokenSource {
  let cached: { token: string; until: number } | null = null;
  return {
    reset() {
      cached = null;
    },
    async get() {
      if (cached !== null && now() < cached.until) return cached.token;
      const assertion = await signAssertion(account, Math.floor(now() / 1000));
      const res = await sendRequest(doFetch, TOKEN_URL, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
          assertion,
        }).toString(),
      });
      if (res.status !== 200) {
        await res.body?.cancel().catch(() => {});
        throw new Error("fcm token request failed");
      }
      let body: unknown;
      try {
        body = await res.json();
      } catch {
        throw new Error("fcm token reply unreadable");
      }
      const record = body as Record<string, unknown> | null;
      const token = record?.access_token;
      if (typeof token !== "string" || token === "") {
        throw new Error("fcm token reply without a token");
      }
      const seconds = Number(record?.expires_in);
      const lifetime = Number.isFinite(seconds) && seconds > 120
        ? (seconds - 60) * 1000
        : TOKEN_CACHE_MS;
      cached = { token, until: now() + Math.min(TOKEN_CACHE_MS, lifetime) };
      return token;
    },
  };
}
