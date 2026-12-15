import type { FollowupList } from '../desksync/followup';
import { waNumber } from '../desksync/whatsapp';
import type { MessageKey } from '../i18n';
import type { FollowupItem } from './api';
import { amount, joinCsv, safeText, type Cell } from './reportCsv';

// CSV export of the follow-up list (owner only; docs/designs/renewals_followup.md 6.5).
// Same rules as the Money CSV (reportCsv.ts): UTF-8 with a BOM, CRLF, every text cell
// made safe against formulas with a leading `'`, money as plain numbers in EGP with
// 2 decimals, ISO dates. The WhatsApp link is `https://wa.me/<digits>` without text: a
// link is text to Excel, so the number is not turned into 2.01E+11. Made in the
// browser from the rows on screen; nothing is stored on the server.

type T = (key: MessageKey, params?: Record<string, string | number>) => string;

/** The rows (header first); a `# First n of m rows` line leads when the list was cut. */
export function followupCsvRows(rows: readonly FollowupItem[], cut: { readonly shown: number; readonly total: number } | null, t: T): Cell[][] {
  const out: Cell[][] = [];
  if (cut) out.push([safeText(t('fw.csvTruncated', { shown: String(cut.shown), total: String(cut.total) }))]);
  out.push([t('fw.col.name'), t('fw.col.link'), t('dk.fu.col.package'), t('fw.col.endDate'), t('fw.col.days'), t('fw.col.debt'), t('dk.fu.col.visit'), t('fw.col.contactedAt'), t('fw.col.contactedBy')]);
  for (const r of rows) {
    const digits = r.deleted ? null : waNumber(r.phone);
    out.push([
      safeText(r.deleted ? t('fw.deleted') : r.name),
      digits === null ? '' : `https://wa.me/${digits}`,
      safeText(r.packageName ?? ''),
      r.endDate ?? '',
      r.days === null ? '' : r.days,
      amount(r.debt),
      r.lastVisit ?? '',
      r.contacted ? r.contacted.at.toISOString() : '',
      safeText(r.contacted?.staffName ?? ''),
    ]);
  }
  return out;
}

export const followupCsv = (rows: readonly FollowupItem[], cut: { readonly shown: number; readonly total: number } | null, t: T): string => joinCsv(followupCsvRows(rows, cut, t));

export const followupCsvName = (list: FollowupList, date: string): string => `azm-followup-${list}-${date}.csv`;
