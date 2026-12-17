import qrcode from 'qrcode-generator';

/** A QR as one SVG path of 1×1 squares (error correction M, smallest version that fits). */
export function qrPath(value: string): { size: number; d: string } {
  const qr = qrcode(0, 'M');
  qr.addData(value, 'Byte');
  qr.make();
  const size = qr.getModuleCount();
  let d = '';
  for (let r = 0; r < size; r += 1) {
    for (let c = 0; c < size; c += 1) {
      if (qr.isDark(r, c)) d += `M${c} ${r}h1v1h-1z`;
    }
  }
  return { size, d };
}

/** What the door check-in QR says (docs/designs/gym_desk.md §6.14); the Azm app reads this prefix. Not a link. */
export const checkinPayload = (code: string): string => `azm-checkin:${code}`;
