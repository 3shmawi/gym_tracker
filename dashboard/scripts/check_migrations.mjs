#!/usr/bin/env node
// Desk migration checks for a release (docs/designs/desk_releases.md 6.3, 6.9).
//
//   node scripts/check_migrations.mjs --current <release-info.json> [--previous <desk-release.json>] [--dir src-tauri/migrations]
//
// 1. No shrink: every migration listed by the previous release is still there
//    with the same SHA-256 (a shipped migration is never edited or removed).
// 2. Lint of the migrations that are NEW since the previous release: the
//    PREVIOUS desk binary must still be able to read and write the migrated
//    database (the downgrade and a half-updated fleet need it). Allowed
//    without raising MIN_BINARY: CREATE TABLE, ALTER TABLE ... ADD COLUMN that
//    is nullable or has a constant DEFAULT, non-unique CREATE INDEX. Anything
//    else needs MIN_BINARY raised in the same PR, or an allow-list comment on
//    the line(s) right before the statement:
//        -- migration-lint: allow <rule> <why the old binary still works>
//    Rules: unique, primary-key, trigger, not-null, check, drop, rename.
//    Objects created by the same migration are free (the old binary does not
//    know them).
// 3. MIN_BINARY raised (R2, 6.8): when `min_binary` of this build is above the
//    previous release's, the findings of step 2 are accepted (that is what the
//    raise is for) with a warning that prints the wait of 6.8: every active desk
//    must already run a build with the downgrade checks (at or above
//    MIN_ROLLBACK of src-tauri/src/update.rs) before this release goes out.
// Without --previous (the first release) nothing is compared or linted.
// Exit 0 ok, 1 findings, 2 bad usage.
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { basename, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const RULES = ['unique', 'primary-key', 'trigger', 'not-null', 'check', 'drop', 'rename'];
const ALLOW = /^\s*--\s*migration-lint:\s*allow\s+([a-z-]+)\s+(\S.*)$/;

/** Splits SQL into statements; comments removed, allow comments attached. */
export function statements(sql) {
  const out = [];
  let current = '';
  let allows = [];
  let quote = null;
  let i = 0;
  const flush = () => {
    const text = current.replace(/\s+/g, ' ').trim();
    if (text !== '') out.push({ text, allows });
    current = '';
    allows = [];
  };
  const isTrigger = () => /^create\s+(temp\s+|temporary\s+)?trigger\b/i.test(current.trim());
  while (i < sql.length) {
    const c = sql[i];
    if (quote) {
      current += c;
      if (c === quote) quote = null;
      i++;
      continue;
    }
    if (c === '-' && sql[i + 1] === '-') {
      const end = sql.indexOf('\n', i);
      const comment = sql.slice(i, end === -1 ? sql.length : end);
      const match = ALLOW.exec(comment);
      if (match) allows.push({ rule: match[1], reason: match[2].trim() });
      i = end === -1 ? sql.length : end;
      continue;
    }
    if (c === '/' && sql[i + 1] === '*') {
      const end = sql.indexOf('*/', i + 2);
      i = end === -1 ? sql.length : end + 2;
      current += ' ';
      continue;
    }
    if (c === "'" || c === '"' || c === '`') quote = c;
    if (c === '[') quote = ']';
    if (c === ';' && (!isTrigger() || /\bend\s*$/i.test(current))) {
      flush();
      i++;
      continue;
    }
    current += c;
    i++;
  }
  flush();
  return out;
}

const ident = String.raw`(?:"[^"]+"|` + '`[^`]+`' + String.raw`|\[[^\]]+\]|[\w$]+)`;
const clean = (name) => name.replace(/^["`[]|["`\]]$/g, '').toLowerCase();

/** Findings for one migration's SQL: [{ rule, statement }] not covered by an allow comment. */
export function lint(sql) {
  const parsed = statements(sql);
  const created = new Set();
  for (const { text } of parsed) {
    const match = new RegExp(String.raw`^create\s+(?:temp\s+|temporary\s+)?table\s+(?:if\s+not\s+exists\s+)?(?:\w+\.)?(${ident})`, 'i').exec(text);
    if (match) created.add(clean(match[1]));
  }
  const findings = [];
  for (const { text, allows } of parsed) {
    const hits = new Set();
    const lower = text.toLowerCase();
    let match;
    if ((match = new RegExp(String.raw`^create\s+unique\s+index\s+.*?\son\s+(?:\w+\.)?(${ident})`, 'i').exec(text))) {
      if (!created.has(clean(match[1]))) hits.add('unique');
    } else if ((match = new RegExp(String.raw`^create\s+(?:temp\s+|temporary\s+)?trigger\s+.*?\son\s+(?:\w+\.)?(${ident})`, 'i').exec(text))) {
      if (!created.has(clean(match[1]))) hits.add('trigger');
    } else if (/^drop\s/i.test(text)) {
      hits.add('drop');
    } else if ((match = new RegExp(String.raw`^alter\s+table\s+(?:\w+\.)?(${ident})\s+(.*)$`, 'i').exec(text))) {
      const rest = match[2];
      if (created.has(clean(match[1]))) continue;
      if (/^rename\b/i.test(rest)) hits.add('rename');
      else if (/^drop\b/i.test(rest)) hits.add('drop');
      else if (/^add\b/i.test(rest)) {
        const column = rest.toLowerCase();
        if (/\bnot\s+null\b/.test(column) && !/\bdefault\b/.test(column)) hits.add('not-null');
        if (/\bunique\b/.test(column)) hits.add('unique');
        if (/\bprimary\s+key\b/.test(column)) hits.add('primary-key');
        if (/\bcheck\s*\(/.test(column)) hits.add('check');
      } else hits.add('rename');
    } else if (lower.startsWith('alter ')) {
      hits.add('rename');
    }
    for (const rule of hits) {
      const allowed = allows.some((a) => a.rule === rule && a.reason.length >= 3);
      if (!allowed) findings.push({ rule, statement: text.length > 120 ? `${text.slice(0, 117)}...` : text });
    }
  }
  return findings;
}

/** `[{ version, sha256 }]` of every NNNN_name.sql in `dir`, as the binary reports them. */
export function migrationsOf(dir) {
  return readdirSync(dir)
    .filter((f) => /^\d{4}_.+\.sql$/.test(f))
    .sort()
    .map((f) => ({ version: Number(f.slice(0, 4)), file: f, sha256: createHash('sha256').update(readFileSync(join(dir, f), 'utf8').replace(/\r\n/g, '\n')).digest('hex') }));
}

/** Problems comparing the previous release's migrations with this build's. */
export function checkShrink(previous, current) {
  const now = new Map(current.map((m) => [m.version, m.sha256]));
  const problems = [];
  for (const { version, sha256 } of previous) {
    if (!now.has(version)) problems.push(`migration ${version} of the previous release is gone`);
    else if (now.get(version) !== sha256) problems.push(`migration ${version} was changed after it shipped`);
  }
  return problems;
}

const numbers = (version) => String(version).split('.').map((n) => Number.parseInt(n, 10));

/** True when `current` is a higher MIN_BINARY than `previous` (both missing or equal: no). */
export function minBinaryRaised(previous, current) {
  if (typeof previous !== 'string' || typeof current !== 'string' || previous === current) return false;
  const a = numbers(previous);
  const b = numbers(current);
  for (let i = 0; i < Math.max(a.length, b.length); i += 1) {
    const x = a[i] ?? 0;
    const y = b[i] ?? 0;
    if (Number.isNaN(x) || Number.isNaN(y)) return true;
    if (x !== y) return y > x;
  }
  return false;
}

/** The SQL of 6.8: must answer 0 before a release that raises MIN_BINARY goes out. */
export function waitSql(minRollback) {
  return (
    "select count(*) from gym_desks where status = 'active' and (app_version is null or " +
    `string_to_array(app_version, '.')::int[] < string_to_array('${minRollback}', '.')::int[]);`
  );
}

/** MIN_ROLLBACK as compiled into the desk (the constant in update.rs). */
export function minRollbackOf(source) {
  const match = /pub const MIN_ROLLBACK: &str = "(\d+\.\d+\.\d+)";/.exec(source);
  return match ? match[1] : null;
}

function main(argv) {
  const arg = (name) => {
    const index = argv.indexOf(name);
    return index === -1 ? undefined : argv[index + 1];
  };
  const currentPath = arg('--current');
  if (!currentPath) {
    console.error('usage: check_migrations.mjs --current <release-info.json> [--previous <desk-release.json>] [--dir <migrations>]');
    return 2;
  }
  const dir = arg('--dir') ?? fileURLToPath(new URL('../src-tauri/migrations', import.meta.url));
  const previousPath = arg('--previous');
  if (!previousPath || !existsSync(previousPath)) {
    console.log('no previous release: nothing to compare or lint');
    return 0;
  }
  const currentInfo = JSON.parse(readFileSync(currentPath, 'utf8'));
  const previousInfo = JSON.parse(readFileSync(previousPath, 'utf8'));
  const current = currentInfo.migrations ?? [];
  const previous = previousInfo.migrations ?? [];
  const raised = minBinaryRaised(previousInfo.min_binary, currentInfo.min_binary);
  const problems = checkShrink(previous, current);
  const accepted = [];
  const known = new Set(previous.map((m) => m.version));
  const files = migrationsOf(dir);
  for (const m of files.filter((f) => !known.has(f.version))) {
    for (const finding of lint(readFileSync(join(dir, m.file), 'utf8'))) {
      if (raised) {
        accepted.push(`${basename(m.file)}: "${finding.rule}" (accepted: MIN_BINARY was raised): ${finding.statement}`);
        continue;
      }
      problems.push(
        `${basename(m.file)}: "${finding.rule}" breaks the previous desk binary: ${finding.statement}\n` +
          `  Raise MIN_BINARY in src-tauri/src/migrations.rs (and wait, docs/designs/desk_releases.md 6.8), or add\n` +
          `  "-- migration-lint: allow ${finding.rule} <why the old binary still works>" before the statement.`,
      );
    }
  }
  if (raised) {
    const updatePath = arg('--update-rs') ?? fileURLToPath(new URL('../src-tauri/src/update.rs', import.meta.url));
    const floor = existsSync(updatePath) ? minRollbackOf(readFileSync(updatePath, 'utf8')) : null;
    console.log(
      `::warning title=MIN_BINARY raised::MIN_BINARY ${previousInfo.min_binary} -> ${currentInfo.min_binary}. ` +
        `Before this release goes out, every active desk must run a build with the downgrade checks. ` +
        `This query must answer 0 (docs/designs/desk_releases.md 6.8): ${waitSql(floor ?? '<MIN_ROLLBACK>')}`,
    );
    for (const line of accepted) console.log(`::warning::${line}`);
  }
  for (const problem of problems) console.error(`::error::${problem}`);
  if (problems.length === 0) console.log(`migrations ok (${files.filter((f) => !known.has(f.version)).length} new)`);
  return problems.length === 0 ? 0 : 1;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) process.exitCode = main(process.argv.slice(2));
