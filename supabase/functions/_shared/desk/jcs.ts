// RFC 8785 JSON Canonicalization Scheme (JCS), for the Azm Desk op chain
// (docs/designs/gym_desk.md §6.5). Pure TypeScript, no Deno or Node APIs, so
// the desk and the Edge Function `desk_api` hash exactly the same bytes.
//
//   * object keys are sorted by UTF-16 code units (the default string order)
//   * strings are written the way JSON.stringify writes them
//   * numbers use the ECMAScript number-to-string form (what RFC 8785 asks
//     for); NaN, Infinity and -Infinity are errors
//   * undefined, functions, symbols and bigints are errors (no silent drops)

/** Thrown for a value JSON cannot hold (undefined, NaN, a function...). */
export class JcsError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "JcsError";
  }
}

/** Canonical JSON text of [value]. Throws [JcsError] for unsupported values. */
export function jcs(value: unknown): string {
  if (value === null) return "null";
  switch (typeof value) {
    case "boolean":
      return value ? "true" : "false";
    case "string":
      return JSON.stringify(value);
    case "number":
      if (!Number.isFinite(value)) throw new JcsError("non-finite number");
      // JSON.stringify(-0) is "0", as RFC 8785 requires.
      return JSON.stringify(value);
    case "object":
      break;
    default:
      throw new JcsError(`unsupported type: ${typeof value}`);
  }

  if (Array.isArray(value)) {
    return `[${value.map((item) => jcs(item)).join(",")}]`;
  }
  const record = value as Record<string, unknown>;
  const keys = Object.keys(record).sort();
  const parts: string[] = [];
  for (const key of keys) {
    parts.push(`${JSON.stringify(key)}:${jcs(record[key])}`);
  }
  return `{${parts.join(",")}}`;
}
