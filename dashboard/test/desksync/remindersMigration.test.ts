import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// Migration 0009 (D2a) rebuilds `reminders` with a wider list CHECK. It runs on a database
// that already has marks, so the test applies 0001-0008, writes marks, then applies 0009.
const { DatabaseSync } = process.getBuiltinModule('node:sqlite');
const DIR = join(process.cwd(), 'src-tauri', 'migrations');
const apply = (db: InstanceType<typeof DatabaseSync>, file: string): void => {
  db.exec(readFileSync(join(DIR, file), 'utf8'));
};
const FILES = ['0001_desk_meta.sql', '0002_desk_tables.sql', '0003_staff_pins_lock.sql', '0004_desk_indexes.sql', '0005_photo_queue.sql', '0006_checkin_source.sql', '0007_reminders.sql', '0008_report_indexes.sql'];

function before() {
  const db = new DatabaseSync(':memory:');
  db.exec('PRAGMA foreign_keys = ON');
  for (const f of FILES) apply(db, f);
  db.exec("INSERT INTO customers (id, created_at, tx_id, name, barcode, source, updated_at) VALUES ('c1', 1, 'tx0', 'C', 'B1', 'desk', 1)");
  db.exec("INSERT INTO reminders (id, created_at, tx_id, customer_id, list, subscription_id, channel, business_date) VALUES ('r1', 1, 'tx1', 'c1', 'debt', NULL, 'other', '2026-12-01')");
  return db;
}
const insert = (db: InstanceType<typeof DatabaseSync>, id: string, list: string): void => {
  db.exec(`INSERT INTO reminders (id, created_at, tx_id, customer_id, list, subscription_id, channel, business_date) VALUES ('${id}', 2, 'tx-${id}', 'c1', '${list}', NULL, 'whatsapp', '2026-12-02')`);
};

describe('0009_reminders_inactive', () => {
  it('refuses an inactive mark before the migration and accepts it after', () => {
    const db = before();
    expect(() => { insert(db, 'r2', 'inactive'); }).toThrow(/CHECK/);
    apply(db, '0009_reminders_inactive.sql');
    insert(db, 'r2', 'inactive');
    expect(db.prepare('SELECT count(*) AS n FROM reminders').get()).toEqual({ n: 2 });
  });

  it('keeps the rows, the other CHECKs and the lookup index', () => {
    const db = before();
    apply(db, '0009_reminders_inactive.sql');
    expect(db.prepare('SELECT id, list, channel, business_date FROM reminders').all()).toEqual([{ id: 'r1', list: 'debt', channel: 'other', business_date: '2026-12-01' }]);
    expect(() => { insert(db, 'r3', 'bogus'); }).toThrow(/CHECK/);
    expect(() => { db.exec("INSERT INTO reminders (id, created_at, tx_id, customer_id, list, channel, business_date) VALUES ('r4', 1, 'tx4', 'c1', 'debt', 'sms', '2026-12-02')"); }).toThrow(/CHECK/);
    expect(() => { db.exec("INSERT INTO reminders (id, created_at, tx_id, customer_id, list, channel, business_date) VALUES ('r5', 1, 'tx5', 'c1', 'debt', 'other', '2026-02-30')"); }).toThrow(/CHECK/);
    expect(() => { db.exec("INSERT INTO reminders (id, created_at, tx_id, customer_id, list, channel, business_date) VALUES ('r6', 1, 'tx6', 'nobody', 'debt', 'other', '2026-12-02')"); }).toThrow();
    const index = db.prepare("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'reminders' AND name = 'reminders_customer_list_idx'").all();
    expect(index).toHaveLength(1);
    expect(db.prepare("SELECT name FROM sqlite_master WHERE name = 'reminders_new'").all()).toHaveLength(0);
  });
});
