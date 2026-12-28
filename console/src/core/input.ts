// The same checks as owner_api/validate.ts, to answer without a request.

/** Spaces and dashes removed, lower case. Null unless it is 32 hex digits. */
export function normalizeCode(value: string): string | null {
  if (value.length > 100) return null;
  const code = value.replace(/[\s-]/g, '').toLowerCase();
  return /^[0-9a-f]{32}$/.test(code) ? code : null;
}

/** A passkey's name: 1 to 60 characters, nothing invisible. */
export function parseLabel(value: string): string | null {
  if (value.length > 240) return null;
  const label = value.trim();
  // Code points, as the server counts them.
  // eslint-disable-next-line @typescript-eslint/no-misused-spread
  const length = [...label].length;
  if (length < 1 || length > 60 || /[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/u.test(label)) return null;
  return label;
}

/** A gym's or coach's name: 1 to 60 characters once trimmed, no controls. */
export function parsePlaceName(value: string): string | null {
  const name = value.trim();
  // eslint-disable-next-line @typescript-eslint/no-misused-spread
  const length = [...name].length;
  return length < 1 || length > 60 || /\p{Cc}/u.test(name) ? null : name;
}

/** One address, trimmed and lower-cased as the server keeps it. */
export function parseEmail(value: string): string | null {
  const email = value.trim().toLowerCase();
  return email.length > 254 || /\p{Cc}/u.test(email) || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) ? null : email;
}
