import qrcode from 'qrcode-generator';
import { describe, expect, it } from 'vitest';
import { qrPath } from '../src/desk/qrSvg';

describe('qrPath', () => {
  it('has the library module count and a non-empty path of 1x1 squares', () => {
    const { size, d } = qrPath('A00000001');
    const qr = qrcode(0, 'M');
    qr.addData('A00000001', 'Byte');
    qr.make();
    expect(size).toBe(qr.getModuleCount());
    expect(d.length).toBeGreaterThan(0);
    expect(d).toMatch(/^(M\d+ \d+h1v1h-1z)+$/);
  });

  it('starts with the dark corner of the top-left finder pattern', () => {
    expect(qrPath('A00000001').d.startsWith('M0 0h1v1h-1z')).toBe(true);
  });

  it('grows with the data and stays valid for hostile text', () => {
    expect(qrPath('x'.repeat(200)).size).toBeGreaterThan(qrPath('x').size);
    expect(qrPath('<script>alert(1)</script>').d).not.toContain('<');
  });
});
