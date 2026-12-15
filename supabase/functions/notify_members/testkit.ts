// Helpers for the tests only: a service-account key made at test time (no key is
// committed) and a recording fetch.
import type { ServiceAccount } from "./fcm.ts";

export const PROJECT = "azm-test-project";
export const EMAIL = "sender@azm-test-project.iam.gserviceaccount.com";

function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary);
}

export type TestKey = {
  pair: CryptoKeyPair;
  pem: string;
  /** The text of the secret FCM_SERVICE_ACCOUNT. */
  secret: string;
  account: ServiceAccount;
};

/** A fresh RSA key (never written anywhere) wrapped like a Google key file. */
export async function makeKey(): Promise<TestKey> {
  const pair = await crypto.subtle.generateKey(
    {
      name: "RSASSA-PKCS1-v1_5",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  const label = "PRIVATE " + "KEY";
  const lines = toBase64(der).match(/.{1,64}/g)!.join("\n");
  const pem = `-----BEGIN ${label}-----\n${lines}\n-----END ${label}-----\n`;
  const secret = JSON.stringify({
    type: "service_account",
    project_id: PROJECT,
    client_email: EMAIL,
    private_key: pem,
  });
  return {
    pair,
    pem,
    secret,
    account: { clientEmail: EMAIL, privateKeyPem: pem, projectId: PROJECT },
  };
}

export type Call = { url: string; init: RequestInit };

/** A fetch that records the calls and answers with [answer]. */
export function recordingFetch(
  answer: (call: Call) => Response | Promise<Response>,
) {
  const calls: Call[] = [];
  const fn = (url: string, init: RequestInit) => {
    const call = { url, init };
    calls.push(call);
    return Promise.resolve(answer(call));
  };
  return { fn, calls };
}
