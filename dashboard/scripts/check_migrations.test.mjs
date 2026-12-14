// dashboard/scripts/check_migrations.mjs. Run: node --test scripts/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { checkShrink, lint, statements, migrationsOf } from './check_migrations.mjs';

const cli = join(dirname(fileURLToPath(import.meta.url)), 'check_migrations.mjs');
const rules = (sql) => lint(sql).map((f) => f.rule);

test('allowed without raising MIN_BINARY', () => {
  assert.deepEqual(rules('CREATE TABLE a (id TEXT PRIMARY KEY NOT NULL, n TEXT UNIQUE) STRICT;'), []);
  assert.deepEqual(rules('ALTER TABLE products ADD COLUMN note TEXT;'), []);
  assert.deepEqual(rules("ALTER TABLE products ADD COLUMN kind TEXT NOT NULL DEFAULT 'x';"), []);
  assert.deepEqual(rules('CREATE INDEX idx_a ON products (name);'), []);
  assert.deepEqual(rules('INSERT INTO desk_meta (key, value) VALUES (\'a\', \'b\');'), []);
});

test('objects created by the same migration are free', () => {
  const sql = `CREATE TABLE a (id TEXT);
    CREATE UNIQUE INDEX a_u ON a (id);
    CREATE TRIGGER a_t AFTER INSERT ON a BEGIN SELECT 1; END;
    ALTER TABLE a ADD COLUMN b TEXT NOT NULL;`;
  assert.deepEqual(rules(sql), []);
});

test('each forbidden shape is found', () => {
  assert.deepEqual(rules('CREATE UNIQUE INDEX u ON customers (phone);'), ['unique']);
  assert.deepEqual(rules('ALTER TABLE customers ADD COLUMN x TEXT UNIQUE;'), ['unique']);
  assert.deepEqual(rules('ALTER TABLE customers ADD COLUMN x TEXT NOT NULL;'), ['not-null']);
  assert.deepEqual(rules('ALTER TABLE customers ADD COLUMN x INTEGER DEFAULT 0 CHECK (x >= 0);'), ['check']);
  assert.deepEqual(rules('ALTER TABLE customers ADD COLUMN x TEXT PRIMARY KEY;'), ['primary-key']);
  assert.deepEqual(rules('CREATE TRIGGER t BEFORE INSERT ON customers BEGIN SELECT 1; END;'), ['trigger']);
  assert.deepEqual(rules('DROP TABLE customers;'), ['drop']);
  assert.deepEqual(rules('DROP INDEX idx;'), ['drop']);
  assert.deepEqual(rules('ALTER TABLE customers DROP COLUMN phone;'), ['drop']);
  assert.deepEqual(rules('ALTER TABLE customers RENAME TO clients;'), ['rename']);
  assert.deepEqual(rules('ALTER TABLE customers RENAME COLUMN a TO b;'), ['rename']);
});

test('case, quotes and comments do not hide a statement', () => {
  assert.deepEqual(rules('create unique index u on "customers" (phone);'), ['unique']);
  assert.deepEqual(rules('-- harmless\nDrop\n  Table customers; /* x */'), ['drop']);
  assert.deepEqual(rules("INSERT INTO desk_meta VALUES ('a;DROP TABLE x', 'b');"), []);
  assert.equal(statements('CREATE TRIGGER t AFTER INSERT ON a BEGIN SELECT 1; SELECT 2; END; SELECT 3;').length, 2);
});

test('an allow comment with a reason covers its own statement only', () => {
  const sql = `-- migration-lint: allow unique the old binary never inserts duplicate phones
    CREATE UNIQUE INDEX u ON customers (phone);
    CREATE UNIQUE INDEX u2 ON customers (barcode);`;
  assert.deepEqual(lint(sql).map((f) => f.statement.slice(0, 32)), ['CREATE UNIQUE INDEX u2 ON custom']);
  // Wrong rule or no reason: not allowed.
  assert.deepEqual(rules('-- migration-lint: allow drop because\nCREATE UNIQUE INDEX u ON customers (phone);'), ['unique']);
  assert.deepEqual(rules('-- migration-lint: allow unique\nCREATE UNIQUE INDEX u ON customers (phone);'), ['unique']);
});

test('no shrink: a missing or edited migration is found', () => {
  const prev = [{ version: 1, sha256: 'a' }, { version: 2, sha256: 'b' }];
  assert.deepEqual(checkShrink(prev, [{ version: 1, sha256: 'a' }, { version: 2, sha256: 'b' }, { version: 3, sha256: 'c' }]), []);
  assert.match(checkShrink(prev, [{ version: 1, sha256: 'a' }])[0], /2 .*gone/);
  assert.match(checkShrink(prev, [{ version: 1, sha256: 'x' }, { version: 2, sha256: 'b' }])[0], /1 was changed/);
});

test('the command line lints only new migrations and compares hashes', () => {
  const dir = mkdtempSync(join(tmpdir(), 'check-migrations-'));
  try {
    mkdirSync(join(dir, 'm'));
    writeFileSync(join(dir, 'm', '0001_a.sql'), 'CREATE TABLE a (id TEXT);\n');
    writeFileSync(join(dir, 'm', '0002_b.sql'), 'DROP TABLE a;\n');
    const files = migrationsOf(join(dir, 'm'));
    const info = (list) => JSON.stringify({ migrations: list.map(({ version, sha256 }) => ({ version, sha256 })) });
    writeFileSync(join(dir, 'current.json'), info(files));
    writeFileSync(join(dir, 'prev-both.json'), info(files));
    writeFileSync(join(dir, 'prev-one.json'), info(files.slice(0, 1)));
    const run = (...args) => {
      try {
        return { code: 0, out: execFileSync('node', [cli, ...args], { encoding: 'utf8', stdio: 'pipe' }) };
      } catch (error) {
        return { code: error.status, out: `${error.stdout}${error.stderr}` };
      }
    };
    const base = ['--current', join(dir, 'current.json'), '--dir', join(dir, 'm')];
    assert.equal(run(...base).code, 0); // first release
    assert.equal(run(...base, '--previous', join(dir, 'prev-both.json')).code, 0); // 0002 already shipped
    const bad = run(...base, '--previous', join(dir, 'prev-one.json')); // 0002 is new
    assert.equal(bad.code, 1);
    assert.match(bad.out, /0002_b\.sql.*"drop"/);
    writeFileSync(join(dir, 'm', '0002_b.sql'), '-- migration-lint: allow drop table a is never used by the old binary\nDROP TABLE a;\n');
    writeFileSync(join(dir, 'current.json'), info(migrationsOf(join(dir, 'm'))));
    assert.equal(run(...base, '--previous', join(dir, 'prev-one.json')).code, 0);
    writeFileSync(join(dir, 'm', '0001_a.sql'), 'CREATE TABLE a (id TEXT, x TEXT);\n'); // edited after shipping
    writeFileSync(join(dir, 'current.json'), info(migrationsOf(join(dir, 'm'))));
    assert.equal(run(...base, '--previous', join(dir, 'prev-one.json')).code, 1);
    assert.equal(run().code, 2);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
