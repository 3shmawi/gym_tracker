import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { DEFAULT_SETTINGS, loadSettings, saveSettings } from '../../src/desksync/settings';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, expectValidChain, makeDesk, NOW, outboxCount, setReadOnly, staffWith } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return error.code;
    throw error;
  }
  return 'none';
};

describe('settings', () => {
  it('returns the defaults before any save', async () => {
    const desk = await makeDesk();
    expect(await loadSettings(desk.store)).toMatchObject(DEFAULT_SETTINGS);
    expect(DEFAULT_SETTINGS).toMatchObject({ time_zone: 'Africa/Cairo', discount_limit_pct: 10, cash_diff_alert: 5000 });
  });

  it('inserts then updates the one row, keeping what the patch does not name', async () => {
    const desk = await makeDesk();
    await saveSettings(desk.ctx, desk.owner, { discount_limit_pct: 20 });
    desk.clock.now = NOW + 1000;
    await saveSettings(desk.ctx, desk.owner, { receipt_header: '  Azm   Gym ', wa_templates: { renew: 'Hi {name}' } });
    const s = await loadSettings(desk.store);
    expect(s).toMatchObject({ discount_limit_pct: 20, receipt_header: 'Azm Gym', wa_templates: { renew: 'Hi {name}' }, updated_at: NOW + 1000, time_zone: 'Africa/Cairo' });
    expect((await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM settings'))[0]?.n).toBe(1);
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('is owner only', async () => {
    const desk = await makeDesk();
    expect(await codeOf(saveSettings(desk.ctx, actorOf(staffWith('reports')), { discount_limit_pct: 50 }))).toBe('owner_needed');
    await saveSettings(desk.ctx, actorOf(staffWith(), true), { discount_limit_pct: 50 });
    expect((await loadSettings(desk.store)).discount_limit_pct).toBe(50);
  });

  it('refuses bad values and writes nothing', async () => {
    const desk = await makeDesk();
    const bad: Parameters<typeof saveSettings>[2][] = [
      { time_zone: 'Mars/Base' },
      { time_zone: '' },
      { discount_limit_pct: 101 },
      { discount_limit_pct: -1 },
      { discount_limit_pct: 1.5 },
      { discount_limit_pct: '10' as unknown as number },
      { cash_diff_alert: 1_000_000_001 },
      { cash_diff_alert: Number.NaN },
      { receipt_header: 'x'.repeat(201) },
      { receipt_header: 5 as unknown as string },
      { wa_templates: [] as unknown as Record<string, string> },
      { wa_templates: { a: 5 } as unknown as Record<string, string> },
      { wa_templates: { a: 'x'.repeat(1001) } },
      { wa_templates: Object.fromEntries(Array.from({ length: 21 }, (_, i) => [`k${i}`, 'x'])) },
    ];
    for (const patch of bad) expect(['invalid', 'out_of_range', 'too_long']).toContain(await codeOf(saveSettings(desk.ctx, desk.owner, patch)));
    expect(await outboxCount(desk)).toBe(1); // only the owner row
  });

  it('strips control characters from the header', async () => {
    const desk = await makeDesk();
    await saveSettings(desk.ctx, desk.owner, { receipt_header: 'A\u202EB\u0000C' });
    expect((await loadSettings(desk.store)).receipt_header).toBe('ABC');
  });

  it('a read-only desk refuses the write', async () => {
    const desk = await makeDesk();
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { discount_limit_pct: 5 }))).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('follow-up templates', () => {
  it('strips bidi and zero-width marks, keeps newlines, refuses control characters', async () => {
    const desk = await makeDesk();
    await saveSettings(desk.ctx, desk.owner, { wa_templates: { debt: 'Hi\u202E {name}\u200B\r\nbye' } });
    expect((await loadSettings(desk.store)).wa_templates).toEqual({ debt: 'Hi {name}\nbye' });
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { wa_templates: { debt: 'a\tb' } }))).toBe('invalid');
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { wa_templates: { debt: 'a\u0000b' } }))).toBe('invalid');
  });

  it('allows 500 code points and 15 lines, no more', async () => {
    const desk = await makeDesk();
    await saveSettings(desk.ctx, desk.owner, { wa_templates: { expiring: 'x'.repeat(500), expired: Array.from({ length: 15 }, () => 'a').join('\n') } });
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { wa_templates: { expiring: 'x'.repeat(501) } }))).toBe('too_long');
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { wa_templates: { expired: Array.from({ length: 16 }, () => 'a').join('\n') } }))).toBe('too_long');
    expect(await codeOf(saveSettings(desk.ctx, desk.owner, { wa_templates: { debt: '\u{1F600}'.repeat(500) } }))).toBe('none');
  });
});
