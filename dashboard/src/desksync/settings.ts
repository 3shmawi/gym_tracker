// The gym's settings row (`id = 'gym'`): time zone, discount limit, cash
// difference alert, receipt header and WhatsApp templates. Owner only.
import { requireOwner, storedRow, type Actor, type DeskCtx } from './ctx';
import { isTimeZone } from './days';
import { DeskError } from './errors';
import type { DeskStore } from './store';
import { cleanInt, cleanText, isRecord } from './text';
import { codePoints, hasBadControl, MAX_TEMPLATE_CODEPOINTS, MAX_TEMPLATE_LINES, stripInvisible, TEMPLATE_KEYS } from './whatsapp';

export interface GymSettings {
  time_zone: string;
  discount_limit_pct: number;
  /** Piastres. */
  cash_diff_alert: number;
  receipt_header: string;
  wa_templates: Record<string, string>;
  updated_at: number;
}

export const DEFAULT_SETTINGS: Omit<GymSettings, 'updated_at'> = {
  time_zone: 'Africa/Cairo',
  discount_limit_pct: 10,
  cash_diff_alert: 5000,
  receipt_header: '',
  wa_templates: {},
};

interface RawSettings {
  time_zone: string;
  discount_limit_pct: number;
  cash_diff_alert: number;
  receipt_header: string;
  wa_templates: string;
  updated_at: number;
}

function parseTemplates(raw: string): Record<string, string> {
  try {
    const value: unknown = JSON.parse(raw);
    if (!isRecord(value)) return {};
    return Object.fromEntries(Object.entries(value).filter((e): e is [string, string] => typeof e[1] === 'string'));
  } catch {
    return {};
  }
}

export async function loadSettings(store: DeskStore): Promise<GymSettings> {
  const rows = await store.read<RawSettings>(
    "SELECT time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at FROM settings WHERE id = 'gym'",
  );
  const raw = rows[0];
  if (raw === undefined) return { ...DEFAULT_SETTINGS, updated_at: 0 };
  return { ...raw, wa_templates: parseTemplates(raw.wa_templates) };
}

const MAX_TEMPLATES = 20;
const MAX_TEMPLATE = 1000;

/**
 * One of the three follow-up templates (design 6.6, desk side only): bidi and
 * zero-width marks are removed, control characters other than a newline are
 * refused, at most 500 code points and 15 lines. The server only checks "an object".
 */
export function cleanFollowupTemplate(value: string): string {
  const text = stripInvisible(value.replace(/\r\n?/g, '\n'));
  if (hasBadControl(text)) throw new DeskError('invalid', 'wa_templates');
  if (codePoints(text) > MAX_TEMPLATE_CODEPOINTS || text.split('\n').length > MAX_TEMPLATE_LINES) throw new DeskError('too_long', 'wa_templates');
  return text;
}

function cleanTemplates(input: unknown): Record<string, string> {
  if (!isRecord(input)) throw new DeskError('invalid', 'wa_templates');
  const entries = Object.entries(input);
  if (entries.length > MAX_TEMPLATES) throw new DeskError('too_long', 'wa_templates');
  const out: Record<string, string> = {};
  for (const [key, value] of entries) {
    if (typeof value !== 'string') throw new DeskError('invalid', 'wa_templates');
    if (Array.from(value).length > MAX_TEMPLATE) throw new DeskError('too_long', 'wa_templates');
    out[key] = (TEMPLATE_KEYS as readonly string[]).includes(key) ? cleanFollowupTemplate(value) : value;
  }
  return out;
}

export async function saveSettings(ctx: DeskCtx, actor: Actor, patch: Partial<Omit<GymSettings, 'updated_at'>>): Promise<void> {
  requireOwner(actor);
  const current = await loadSettings(ctx.store);
  const next = { ...current };
  if (patch.time_zone !== undefined) {
    if (typeof patch.time_zone !== 'string' || patch.time_zone.length > 64 || !isTimeZone(patch.time_zone)) throw new DeskError('invalid', 'time_zone');
    next.time_zone = patch.time_zone;
  }
  if (patch.discount_limit_pct !== undefined) next.discount_limit_pct = cleanInt(patch.discount_limit_pct, 0, 100, 'discount_limit_pct');
  if (patch.cash_diff_alert !== undefined) next.cash_diff_alert = cleanInt(patch.cash_diff_alert, 0, 1_000_000_000, 'cash_diff_alert');
  if (patch.receipt_header !== undefined) next.receipt_header = cleanText(patch.receipt_header, 200, 'receipt_header') ?? '';
  if (patch.wa_templates !== undefined) next.wa_templates = cleanTemplates(patch.wa_templates);

  const existing = await storedRow(ctx.store, 'settings', 'gym');
  await ctx.store.write([
    {
      table: 'settings',
      action: existing === null ? 'insert' : 'update',
      row: {
        ...(existing === null ? {} : { created_at: existing.created_at }),
        id: 'gym',
        staff_id: actor.staff.id,
        time_zone: next.time_zone,
        discount_limit_pct: next.discount_limit_pct,
        cash_diff_alert: next.cash_diff_alert,
        receipt_header: next.receipt_header,
        wa_templates: JSON.stringify(next.wa_templates),
        updated_at: ctx.clock(),
      },
    },
  ]);
}
