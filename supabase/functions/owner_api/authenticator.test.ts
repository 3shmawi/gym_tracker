// A software passkey for the tests: real P-256 keys and real signatures, so
// the library's own verification runs. Test helper only, no tests of its own.
import { toBase64url } from "./validate.ts";
import { ORIGIN, RP_ID } from "./handler.ts";

type Bytes = Uint8Array<ArrayBuffer>;
const text = new TextEncoder();

export function concat(...parts: Uint8Array[]): Bytes {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

async function sha256(data: Bytes): Promise<Bytes> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", data));
}

// Just enough CBOR for an attestation object and a COSE key.
function head(major: number, n: number): Bytes {
  if (n < 24) return new Uint8Array([major << 5 | n]);
  if (n < 256) return new Uint8Array([major << 5 | 24, n]);
  return new Uint8Array([major << 5 | 25, n >> 8, n & 255]);
}

type Cbor = number | string | Uint8Array | Map<number | string, Cbor>;

function cbor(value: Cbor): Bytes {
  if (typeof value === "number") {
    return value >= 0 ? head(0, value) : head(1, -1 - value);
  }
  if (typeof value === "string") {
    const bytes = text.encode(value);
    return concat(head(3, bytes.length), bytes);
  }
  if (value instanceof Uint8Array) {
    return concat(head(2, value.length), value);
  }
  return concat(
    head(5, value.size),
    ...[...value].flatMap(([k, v]) => [cbor(k), cbor(v)]),
  );
}

/** WebCrypto signs as r||s; WebAuthn sends ASN.1 DER. */
function der(raw: Bytes): Bytes {
  const integer = (part: Uint8Array) => {
    let at = 0;
    while (at < part.length - 1 && part[at] === 0) at++;
    const trimmed = part.slice(at);
    const value = trimmed[0] & 0x80
      ? concat(new Uint8Array([0]), trimmed)
      : trimmed;
    return concat(new Uint8Array([2, value.length]), value);
  };
  const body = concat(integer(raw.slice(0, 32)), integer(raw.slice(32)));
  return concat(new Uint8Array([0x30, body.length]), body);
}

export const FLAGS = { up: 0x01, uv: 0x04, at: 0x40 };

export type Tweaks = {
  origin?: string;
  rpId?: string;
  type?: string;
  crossOrigin?: boolean;
  flags?: number;
  counter?: number;
  /** Changes the signed data after signing. */
  tamper?: boolean;
  /** Signs with another key. */
  wrongKey?: boolean;
};

export class Authenticator {
  private constructor(
    readonly id: Bytes,
    private readonly keys: CryptoKeyPair,
    /** The COSE public key, as the database stores it. */
    readonly publicKey: Bytes,
  ) {}

  static async create(idLength = 32): Promise<Authenticator> {
    const keys = await crypto.subtle.generateKey(
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["sign", "verify"],
    );
    const point = new Uint8Array(
      await crypto.subtle.exportKey("raw", keys.publicKey),
    );
    const cose = cbor(
      new Map<number, Cbor>([
        [1, 2],
        [3, -7],
        [-1, 1],
        [-2, point.slice(1, 33)],
        [-3, point.slice(33)],
      ]),
    );
    const id = crypto.getRandomValues(new Uint8Array(idLength));
    return new Authenticator(id, keys, cose);
  }

  private clientData(type: string, challenge: string, tweaks: Tweaks): Bytes {
    return text.encode(JSON.stringify({
      type: tweaks.type ?? type,
      challenge,
      origin: tweaks.origin ?? ORIGIN,
      crossOrigin: tweaks.crossOrigin ?? false,
    }));
  }

  private async authData(
    flags: number,
    tweaks: Tweaks,
    attested = false,
  ): Promise<Bytes> {
    const counter = new Uint8Array(4);
    new DataView(counter.buffer).setUint32(0, tweaks.counter ?? 0);
    const parts = [
      await sha256(text.encode(tweaks.rpId ?? RP_ID)),
      new Uint8Array([tweaks.flags ?? flags]),
      counter,
    ];
    if (attested) {
      parts.push(
        new Uint8Array(16),
        new Uint8Array([this.id.length >> 8, this.id.length & 255]),
        this.id,
        this.publicKey,
      );
    }
    return concat(...parts);
  }

  /** What `navigator.credentials.get` would hand to the page. */
  async get(challenge: string, tweaks: Tweaks = {}) {
    const client = this.clientData("webauthn.get", challenge, tweaks);
    const data = await this.authData(FLAGS.up | FLAGS.uv, tweaks);
    const key = tweaks.wrongKey
      ? (await crypto.subtle.generateKey(
        { name: "ECDSA", namedCurve: "P-256" },
        false,
        ["sign", "verify"],
      )).privateKey
      : this.keys.privateKey;
    const signature = new Uint8Array(
      await crypto.subtle.sign(
        { name: "ECDSA", hash: "SHA-256" },
        key,
        concat(data, await sha256(client)),
      ),
    );
    if (tweaks.tamper) data[data.length - 1] ^= 1;
    return {
      id: toBase64url(this.id),
      rawId: toBase64url(this.id),
      type: "public-key",
      authenticatorAttachment: "platform",
      clientExtensionResults: {},
      response: {
        clientDataJSON: toBase64url(client),
        authenticatorData: toBase64url(data),
        signature: toBase64url(der(signature)),
      },
    };
  }

  /** What `navigator.credentials.create` would hand to the page. */
  async register(
    challenge: string,
    tweaks: Tweaks = {},
    transports: unknown = ["internal", "hybrid"],
  ) {
    const client = this.clientData("webauthn.create", challenge, tweaks);
    const data = await this.authData(
      FLAGS.up | FLAGS.uv | FLAGS.at,
      tweaks,
      true,
    );
    const attestation = cbor(
      new Map<string, Cbor>([
        ["fmt", "none"],
        ["attStmt", new Map()],
        ["authData", data],
      ]),
    );
    return {
      id: toBase64url(this.id),
      rawId: toBase64url(this.id),
      type: "public-key",
      clientExtensionResults: {},
      response: {
        clientDataJSON: toBase64url(client),
        attestationObject: toBase64url(attestation),
        transports,
      },
    };
  }
}
