import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';
import { LOG_ACTIONS, LOG_RESULTS } from '../src/core/audit';
import { DICTIONARIES, logAction, logResult } from '../src/i18n';

const { ar, en } = DICTIONARIES;
const placeholders = (text: string) => (text.match(/\{\w+\}/g) ?? []).sort();

it('both languages have the same keys and placeholders', () => {
  expect(Object.keys(ar).sort()).toEqual(Object.keys(en).sort());
  for (const key of Object.keys(en) as (keyof typeof en)[]) {
    expect(ar[key], key).not.toBe('');
    expect(placeholders(ar[key]), key).toEqual(placeholders(en[key]));
  }
});

const sql = ['0072_owner_console.sql', '0073_owner_console_sign_in.sql', '0074_owner_console_audit.sql', '0075_owner_console_limits.sql', '0076_owner_console_gyms.sql', '0078_owner_console_add_gym.sql'].map((f) => readFileSync(`../supabase/migrations/${f}`, 'utf8')).join('\n');

it('has words for every action the database can log', () => {
  const found = new Set<string>();
  // A literal action, or one chosen by a CASE.
  for (const [, args] of sql.matchAll(/private\.owner_log\(([^;]*?)\);/g)) {
    const first = /^(case .*? end|'[a-z_]+')/s.exec(args!.trim())?.[1] ?? '';
    for (const [, word] of first.matchAll(/(?:then|else|^)\s*'([a-z_]+)'/g)) found.add(word!);
  }
  for (const [, word] of sql.matchAll(/private\.owner_refused\([^,]+,\s*'([a-z_]+)'/g)) found.add(word!);
  // owner_refused and owner_log also pass on the action of a confirmation.
  for (const [, word] of sql.matchAll(/private\.owner_confirmed\(p_token_hash,\s*'([a-z_]+)'/g)) found.add(word!);
  expect([...found].sort()).toEqual([...LOG_ACTIONS].sort());
  for (const action of found) for (const t of [ar, en]) expect(logAction(t, action).known, action).toBe(true);
});

it('has words for every result the table allows', () => {
  const allowed = /result text not null check \(result in \(([^)]*)\)\)/.exec(sql)![1]!;
  expect([...allowed.matchAll(/'(\w+)'/g)].map((m) => m[1]).sort()).toEqual([...LOG_RESULTS].sort());
  for (const result of LOG_RESULTS) expect(logResult(ar, result).known).toBe(true);
});

it('an unknown action or result gets a generic word', () => {
  expect(logAction(en, 'toString')).toEqual({ text: en.log_unknown, known: false });
  expect(logResult(en, '__proto__')).toEqual({ text: en.result_unknown, known: false });
});
