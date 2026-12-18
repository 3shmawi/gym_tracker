import { waNumber } from '../desksync/whatsapp';

/**
 * `https://wa.me/<international digits>` for a client's saved phone (the same rule as the
 * follow-up links: Egyptian mobile numbers and `+` numbers), with no text. Null when the
 * phone is missing or not a mobile number we can message. Never log the result.
 */
export function clientWaLink(phone: string | null): string | null {
  const digits = waNumber(phone);
  return digits === null ? null : `https://wa.me/${digits}`;
}

/** `https://wa.me/?text=<message>`: the coach picks who to send it to. */
export function shareWaLink(message: string): string {
  return `https://wa.me/?text=${encodeURIComponent(message)}`;
}
