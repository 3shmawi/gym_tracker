import { assertEquals } from "@std/assert";
import { MAX_OPS, TABLES, validateTx, type Verdict } from "./rules.ts";

const TX = "0194a1b2-0000-7000-8000-000000000001";
const U = (n: number) =>
  `0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, "0")}`;

type Row = Record<string, unknown>;

/** A valid row for every table. */
function base(table: string, over: Row = {}): Row {
  const common: Row = {
    id: U(100),
    created_at: 1765300000000,
    staff_id: U(1),
    tx_id: TX,
  };
  const per: Record<string, Row> = {
    customers: {
      name: "Mona",
      phone: null,
      gender: "f",
      birth_year: 1990,
      photo_id: null,
      barcode: "A00000001",
      notes: null,
      azm_membership_id: null,
      source: "desk",
      source_id: null,
      archived_at: null,
      anonymized_at: null,
      updated_at: 1,
    },
    packages: {
      name: "Monthly",
      days: 30,
      sessions: null,
      list_price: 50000,
      max_freeze_days: 30,
      private: 0,
      active: 1,
      updated_at: 1,
    },
    products: {
      name: "Water",
      barcode: null,
      price: 1000,
      cost: 500,
      low_stock_level: null,
      active: 1,
      updated_at: 1,
    },
    desk_staff: {
      name: "Hoda",
      role: "staff",
      permissions: '["sell"]',
      active: 1,
      updated_at: 1,
    },
    settings: {
      id: "gym",
      time_zone: "Africa/Cairo",
      discount_limit_pct: 10,
      cash_diff_alert: 100,
      receipt_header: "",
      wa_templates: "{}",
      updated_at: 1,
    },
    subscriptions: {
      customer_id: U(2),
      package_id: U(3),
      pkg_name: "Monthly",
      pkg_days: 30,
      pkg_sessions: null,
      start_date: "2026-12-01",
      list_price: 50000,
      discount: 5000,
      agreed_price: 45000,
      discount_approved_by: null,
      coach_name: null,
      source: "desk",
      source_id: null,
    },
    subscription_events: {
      subscription_id: U(4),
      kind: "extended",
      on_date: "2026-12-02",
      days: 5,
      reason: "gift",
    },
    payments: {
      customer_id: U(2),
      kind: "payment",
      amount: 45000,
      method: "cash",
      subscription_id: U(4),
      sale_id: null,
      refund_of: null,
      cash_session_id: null,
      business_date: "2026-12-01",
      source: "desk",
    },
    check_ins: {
      customer_id: U(2),
      subscription_id: U(4),
      at: 1765300000000,
      result: "ok",
      override_reason: null,
      cash_session_id: null,
      business_date: "2026-12-01",
      source: "desk",
      request_id: null,
    },
    check_in_voids: { check_in_id: U(5), reason: "wrong person" },
    sales: {
      customer_id: null,
      kind: "sale",
      void_of: null,
      on_credit: 1,
      cash_session_id: null,
      business_date: "2026-12-01",
    },
    sale_lines: {
      sale_id: U(6),
      product_id: U(7),
      qty: 2,
      unit_price: 1000,
      discount: 100,
      agreed_price: 1900,
    },
    stock_moves: {
      product_id: U(7),
      qty: -2,
      kind: "sale",
      unit_cost: null,
      sale_id: U(6),
    },
    expenses: {
      category: "cleaning",
      amount: 2000,
      kind: "expense",
      void_of: null,
      paid_from_drawer: 1,
      note: null,
      cash_session_id: null,
      business_date: "2026-12-01",
    },
    cash_session_events: {
      session_id: U(8),
      kind: "closed",
      float: 1000,
      counted: 5000,
      expected: 5100,
      note: null,
    },
    staff_events: { kind: "owner_pin_used", details: '{"unlocked":"void"}' },
    reminders: {
      customer_id: U(2),
      list: "debt",
      subscription_id: null,
      channel: "whatsapp",
      business_date: "2026-12-14",
    },
  };
  return { ...common, ...per[table], ...over };
}

const op = (table: string, over: Row = {}, action = "insert") => ({
  seq: 1,
  prev_hash: "0".repeat(64),
  hash: "1".repeat(64),
  table,
  action,
  row: base(table, over),
});

const tx = (...ops: unknown[]) => ({ tx_id: TX, ops });
const code = (v: Verdict) => (v.ok ? "ok" : v.code);
const check = (t: unknown) => code(validateTx(t));

Deno.test("a valid row of every table passes", () => {
  for (const table of Object.keys(TABLES)) {
    const action = TABLES[table].mutable ? "update" : "insert";
    assertEquals(check(tx(op(table, {}, action))), "ok", table);
  }
  assertEquals(Object.keys(TABLES).length, 17);
});

Deno.test("a missing required column is bad_shape; an unknown one too", () => {
  for (const [table, def] of Object.entries(TABLES)) {
    for (const [name, col] of Object.entries(def.cols)) {
      const row = base(table);
      delete row[name];
      const expected = col.null === true || col.optional === true
        ? "ok"
        : "bad_shape";
      const action = def.mutable ? "update" : "insert";
      assertEquals(
        check(tx({ table, action, row })),
        expected,
        `${table}.${name}`,
      );
    }
    for (const common of ["id", "created_at", "staff_id", "tx_id"]) {
      const row = base(table);
      delete row[common];
      assertEquals(
        check(tx({ table, action: "insert", row })),
        "bad_shape",
        `${table}.${common}`,
      );
    }
    assertEquals(check(tx(op(table, { surprise: 1 }))), "bad_shape", table);
    assertEquals(check(tx(op(table, { gym_id: U(9) }))), "bad_shape", table);
    assertEquals(check(tx(op(table, { server_seq: 1 }))), "bad_shape", table);
  }
});

Deno.test("wrong types are bad_type; null only where allowed", () => {
  for (const [table, def] of Object.entries(TABLES)) {
    const action = def.mutable ? "update" : "insert";
    for (const [name, col] of Object.entries(def.cols)) {
      const wrong = col.t === "int" || col.t === "bool" ? "5" : 5;
      assertEquals(
        check(tx(op(table, { [name]: wrong }, action))),
        "bad_type",
        `${table}.${name} wrong type`,
      );
      assertEquals(
        check(tx(op(table, { [name]: {} }, action))),
        "bad_type",
        `${table}.${name} object`,
      );
      assertEquals(
        check(tx(op(table, { [name]: null }, action))),
        col.null === true ? "ok" : "bad_type",
        `${table}.${name} null`,
      );
    }
  }
});

Deno.test("text longer than its cap is text_too_long", () => {
  for (const [table, def] of Object.entries(TABLES)) {
    const action = def.mutable ? "update" : "insert";
    for (const [name, col] of Object.entries(def.cols)) {
      if (col.t !== "text" || col.max === undefined || col.enum) continue;
      assertEquals(
        check(tx(op(table, { [name]: "x".repeat(col.max) }, action))),
        "ok",
        `${table}.${name} at the cap`,
      );
      assertEquals(
        check(tx(op(table, { [name]: "x".repeat(col.max + 1) }, action))),
        "text_too_long",
        `${table}.${name} over the cap`,
      );
    }
  }
  // a megabyte of text is refused without being copied around
  assertEquals(
    check(tx(op("customers", { name: "x".repeat(1_000_000) }, "update"))),
    "text_too_long",
  );
});

Deno.test("length counts characters, not UTF-16 units", () => {
  assertEquals(
    check(tx(op("customers", { name: "😀".repeat(80) }, "update"))),
    "ok",
  );
  assertEquals(
    check(tx(op("customers", { name: "😀".repeat(81) }, "update"))),
    "text_too_long",
  );
});

Deno.test("enums, empty names and dates", () => {
  assertEquals(
    check(tx(op("payments", { method: "bitcoin" }))),
    "bad_type",
  );
  assertEquals(check(tx(op("payments", { kind: "gift" }))), "bad_type");
  assertEquals(check(tx(op("check_ins", { result: "maybe" }))), "bad_type");
  assertEquals(check(tx(op("customers", { name: "" }, "update"))), "bad_type");
  assertEquals(
    check(tx(op("customers", { gender: "x" }, "update"))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("payments", { business_date: "2026-02-30" }))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("payments", { business_date: "12/01/2026" }))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("payments", { business_date: "2026-12-01T00:00:00Z" }))),
    "bad_type",
  );
  assertEquals(check(tx(op("packages", { private: 2 }, "update"))), "bad_type");
  assertEquals(
    check(tx(op("packages", { private: true }, "update"))),
    "bad_type",
  );
  assertEquals(check(tx(op("packages", { days: 0 }, "update"))), "bad_type");
  assertEquals(
    check(tx(op("packages", { days: 3651 }, "update"))),
    "bad_type",
  );
});

Deno.test("floats, NaN-like and unsafe numbers are bad_type", () => {
  assertEquals(check(tx(op("payments", { amount: 10.5 }))), "bad_type");
  assertEquals(check(tx(op("payments", { amount: 2 ** 53 }))), "bad_type");
  assertEquals(check(tx(op("payments", { amount: null }))), "bad_type");
  assertEquals(
    check(tx(op("customers", { created_at: -1 }, "update"))),
    "bad_type",
  );
});

Deno.test("money: positive, capped", () => {
  assertEquals(check(tx(op("payments", { amount: 50_000_000 }))), "ok");
  assertEquals(check(tx(op("payments", { amount: 50_000_001 }))), "over_cap");
  assertEquals(check(tx(op("payments", { amount: 0 }))), "over_cap");
  assertEquals(check(tx(op("payments", { amount: -5 }))), "over_cap");
  assertEquals(check(tx(op("expenses", { amount: 1_000_000_000 }))), "ok");
  assertEquals(
    check(tx(op("expenses", { amount: 1_000_000_001 }))),
    "over_cap",
  );
  assertEquals(check(tx(op("expenses", { amount: -1 }))), "over_cap");
  assertEquals(
    check(tx(op("products", { price: -1 }, "update"))),
    "over_cap",
  );
  assertEquals(
    check(tx(op("packages", { list_price: 50_000_001 }, "update"))),
    "over_cap",
  );
});

Deno.test("ids must be UUIDs; injection-like text is just text", () => {
  assertEquals(
    check(tx(op("payments", { subscription_id: "'; drop table x; --" }))),
    "bad_type",
  );
  assertEquals(check(tx(op("payments", { customer_id: "" }))), "bad_type");
  assertEquals(
    check(tx(op("payments", { id: "../../etc/passwd" }))),
    "bad_type",
  );
  assertEquals(
    check(
      tx(op("customers", { name: "'; drop table customers; --" }, "update")),
    ),
    "ok",
  );
  assertEquals(
    check(tx(op("customers", { name: "<script>alert(1)</script>" }, "update"))),
    "ok",
  );
  assertEquals(
    check(
      tx(
        op("customers", { name: "Robert'); DROP TABLE Students;--" }, "update"),
      ),
    ),
    "ok",
  );
});

Deno.test("JSON text columns must hold the right JSON", () => {
  assertEquals(
    check(tx(op("desk_staff", { permissions: "not json" }, "update"))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("desk_staff", { permissions: "{}" }, "update"))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("desk_staff", { permissions: ["sell"] }, "update"))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("staff_events", { details: "[]" }))),
    "bad_type",
  );
  assertEquals(
    check(
      tx(
        op("staff_events", { details: "{" + '"a":1,'.repeat(1000) + '"b":2}' }),
      ),
    ),
    "text_too_long",
  );
});

Deno.test("settings has the fixed id", () => {
  assertEquals(
    check(tx(op("settings", { id: "other" }, "update"))),
    "bad_type",
  );
  assertEquals(check(tx(op("settings", {}, "update"))), "ok");
});

Deno.test("actions: updates only on mutable tables", () => {
  assertEquals(check(tx(op("payments", {}, "update"))), "action_not_allowed");
  assertEquals(check(tx(op("sales", {}, "update"))), "action_not_allowed");
  assertEquals(check(tx(op("customers", {}, "update"))), "ok");
  assertEquals(check(tx(op("customers", {}, "insert"))), "ok");
  assertEquals(check(tx(op("customers", {}, "delete"))), "bad_shape");
  assertEquals(check(tx(op("customers", {}, "upsert"))), "bad_shape");
  assertEquals(
    check(tx({ table: "customers", row: base("customers") })),
    "bad_shape",
  );
});

Deno.test("unknown tables, including prototype names, are bad_shape", () => {
  for (
    const table of [
      "nope",
      "",
      "__proto__",
      "constructor",
      "toString",
      "pg_authid",
    ]
  ) {
    assertEquals(
      check(tx({ table, action: "insert", row: base("customers") })),
      "bad_shape",
      table,
    );
  }
  assertEquals(
    check(tx({ table: 5, action: "insert", row: base("customers") })),
    "bad_shape",
  );
});

Deno.test("tx shape: id, ops, limit, tx_id of every row", () => {
  assertEquals(check(tx()), "bad_shape");
  assertEquals(check({ tx_id: TX }), "bad_shape");
  assertEquals(check({ tx_id: TX, ops: "x" }), "bad_shape");
  assertEquals(check({ tx_id: "nope", ops: [op("customers")] }), "bad_shape");
  assertEquals(check({ tx_id: 5, ops: [op("customers")] }), "bad_shape");
  assertEquals(
    check(tx(op("customers", { tx_id: U(77) }))),
    "rule_failed:tx_id",
  );
  assertEquals(check(tx(null)), "bad_shape");
  assertEquals(check(tx("x")), "bad_shape");
  assertEquals(
    check(tx({ table: "customers", action: "insert", row: null })),
    "bad_shape",
  );
  assertEquals(
    check(tx({ table: "customers", action: "insert", row: [] })),
    "bad_shape",
  );
  assertEquals(
    check(tx({ table: "customers", action: "insert", row: "x" })),
    "bad_shape",
  );
});

Deno.test("at most 5000 ops", () => {
  const filler = { table: "x", action: "insert", row: {} };
  assertEquals(
    check({ tx_id: TX, ops: new Array(MAX_OPS + 1).fill(filler) }),
    "rule_failed:ops_limit",
  );
  const good = op("check_in_voids");
  assertEquals(check({ tx_id: TX, ops: new Array(MAX_OPS).fill(good) }), "ok");
});

Deno.test("never throws on odd input", () => {
  for (
    const odd of [
      undefined,
      null,
      0,
      "x",
      [],
      {},
      () => 1,
      Symbol("x"),
      NaN,
    ]
  ) {
    assertEquals(check(odd), "bad_shape");
  }
  const cyclic: Row = { tx_id: TX };
  cyclic.ops = [cyclic];
  assertEquals(check(cyclic), "bad_shape");
});

Deno.test("rule subscription_price", () => {
  const sub = (over: Row) => tx(op("subscriptions", over));
  assertEquals(check(sub({})), "ok");
  assertEquals(
    check(sub({ agreed_price: 50000 })),
    "rule_failed:subscription_price",
  );
  assertEquals(
    check(sub({ discount: 60000, agreed_price: 0 })),
    "rule_failed:subscription_price",
  );
  assertEquals(check(sub({ discount: 0, agreed_price: 50000 })), "ok");
  assertEquals(check(sub({ discount: 50000, agreed_price: 0 })), "ok");
  assertEquals(check(sub({ discount: -1, agreed_price: 50001 })), "over_cap");
});

Deno.test("rule sale_line_price", () => {
  const sale = U(6);
  const full = (line: Row) =>
    tx(
      op("sales", { id: sale, on_credit: 1 }),
      op("sale_lines", { sale_id: sale, ...line }),
      op("stock_moves", {
        id: U(200),
        sale_id: sale,
        qty: -(line.qty as number ?? 2),
      }),
    );
  assertEquals(check(full({})), "ok");
  assertEquals(
    check(full({ agreed_price: 2000 })),
    "rule_failed:sale_line_price",
  );
  assertEquals(
    check(full({ discount: 5000, agreed_price: -3000 })),
    "over_cap",
  );
  assertEquals(
    check(full({ discount: 3000, agreed_price: 0 })),
    "rule_failed:sale_line_price",
  );
  assertEquals(check(full({ qty: 1, agreed_price: 900 })), "ok");
});

Deno.test("rule sale_stock", () => {
  const sale = U(6);
  const sales = op("sales", { id: sale, on_credit: 1 });
  const line = op("sale_lines", { sale_id: sale });
  const move = (over: Row = {}) =>
    op("stock_moves", { id: U(200), sale_id: sale, ...over });
  assertEquals(check(tx(sales, line, move())), "ok");
  assertEquals(check(tx(sales, line)), "rule_failed:sale_stock");
  assertEquals(
    check(tx(sales, line, move({ qty: -1 }))),
    "rule_failed:sale_stock",
  );
  assertEquals(
    check(tx(sales, line, move({ qty: 2 }))),
    "rule_failed:sale_stock",
  );
  assertEquals(
    check(tx(sales, line, move({ product_id: U(99) }))),
    "rule_failed:sale_stock",
  );
  assertEquals(
    check(tx(sales, line, move(), move({ id: U(201) }))),
    "rule_failed:sale_stock",
  );
  assertEquals(
    check(tx(sales, line, op("stock_moves", { id: U(200), sale_id: U(55) }))),
    "rule_failed:sale_stock",
  );
});

Deno.test("rule sale_payment", () => {
  const sale = U(6);
  const lines = [
    op("sale_lines", { sale_id: sale }),
    op("stock_moves", { id: U(200), sale_id: sale }),
  ];
  const cash = op("sales", { id: sale, on_credit: 0 });
  const pay = op("payments", {
    sale_id: sale,
    subscription_id: null,
    amount: 1900,
  });
  assertEquals(check(tx(cash, ...lines, pay)), "ok");
  assertEquals(check(tx(cash, ...lines)), "rule_failed:sale_payment");
  assertEquals(
    check(
      tx(
        cash,
        ...lines,
        op("payments", { sale_id: sale, kind: "refund", refund_of: U(300) }),
      ),
    ),
    "rule_failed:sale_payment",
  );
  assertEquals(
    check(tx(cash, ...lines, op("payments", { sale_id: U(55) }))),
    "rule_failed:sale_payment",
  );
  assertEquals(
    check(tx(op("sales", { id: sale, on_credit: 1 }), ...lines)),
    "ok",
  );
  // a free sale has nothing to pay
  const freeLine = op("sale_lines", {
    sale_id: sale,
    discount: 2000,
    agreed_price: 0,
  });
  assertEquals(
    check(tx(cash, freeLine, op("stock_moves", { id: U(200), sale_id: sale }))),
    "ok",
  );
  // a void is not a sale
  assertEquals(
    check(
      tx(
        op("sales", {
          id: sale,
          kind: "sale_void",
          void_of: U(500),
          on_credit: 0,
        }),
      ),
    ),
    "ok",
  );
});

Deno.test("rule purchase_pair", () => {
  const purchase = op("stock_moves", {
    kind: "purchase",
    qty: 10,
    unit_cost: 300,
    sale_id: null,
  });
  const expense = op("expenses", { category: "stock_purchase", amount: 3000 });
  assertEquals(check(tx(purchase, expense)), "ok");
  assertEquals(check(tx(purchase)), "rule_failed:purchase_pair");
  assertEquals(
    check(tx(purchase, op("expenses", { category: "cleaning" }))),
    "rule_failed:purchase_pair",
  );
  assertEquals(
    check(
      tx(
        purchase,
        op("expenses", {
          category: "stock_purchase",
          kind: "expense_void",
          void_of: U(9),
        }),
      ),
    ),
    "rule_failed:purchase_pair",
  );
  assertEquals(check(tx(expense)), "ok");
});

Deno.test("rule checkin_request: source app if and only if a request id", () => {
  const req = U(0x77);
  assertEquals(
    check(tx(op("check_ins", { source: "app", request_id: req }))),
    "ok",
  );
  assertEquals(
    check(tx(op("check_ins", { source: "desk", request_id: null }))),
    "ok",
  );
  assertEquals(
    check(tx(op("check_ins", { source: "app", request_id: null }))),
    "rule_failed:checkin_request",
  );
  assertEquals(
    check(tx(op("check_ins", { source: "desk", request_id: req }))),
    "rule_failed:checkin_request",
  );
  // a desk from before W6a sends neither column: a desk check-in
  const legacy = base("check_ins");
  delete legacy.source;
  delete legacy.request_id;
  assertEquals(
    check(tx({ table: "check_ins", action: "insert", row: legacy })),
    "ok",
  );
  const legacyApp = { ...legacy, request_id: req };
  assertEquals(
    check(tx({ table: "check_ins", action: "insert", row: legacyApp })),
    "rule_failed:checkin_request",
  );
});

Deno.test("check_ins source and request_id: types and hostile values", () => {
  for (const source of ["APP", "web", "", "app\u202E", null, 1]) {
    assertEquals(
      check(tx(op("check_ins", { source }))),
      "bad_type",
      String(source),
    );
  }
  for (
    const request_id of [
      "not-a-uuid",
      "' or 1=1 --",
      `${U(1)}\u200B`,
      "x".repeat(200),
      5,
    ]
  ) {
    assertEquals(
      check(tx(op("check_ins", { source: "app", request_id }))),
      "bad_type",
      String(request_id),
    );
  }
});

Deno.test("reminders: closed sets, a date, and the shape rules (F12)", () => {
  const named = { list: "expiring", subscription_id: U(4) };
  assertEquals(check(tx(op("reminders"))), "ok");
  assertEquals(check(tx(op("reminders", {}, "update"))), "action_not_allowed");
  for (const list of ["expiring", "expired", "inactive"]) {
    assertEquals(
      check(tx(op("reminders", { list, subscription_id: U(4) }))),
      "ok",
      list,
    );
    assertEquals(
      check(tx(op("reminders", { list }))),
      "rule_failed:reminder_subscription",
      list,
    );
  }
  assertEquals(
    check(tx(op("reminders", { list: "debt", subscription_id: U(4) }))),
    "rule_failed:reminder_subscription",
  );
  assertEquals(
    check(tx(op("reminders", { list: "debt", subscription_id: null }))),
    "ok",
  );
  assertEquals(check(tx(op("reminders", { list: "later" }))), "bad_type");
  assertEquals(check(tx(op("reminders", { list: null }))), "bad_type");
  assertEquals(check(tx(op("reminders", { channel: "sms" }))), "bad_type");
  assertEquals(check(tx(op("reminders", { channel: "WhatsApp" }))), "bad_type");
  assertEquals(
    check(tx(op("reminders", { ...named, business_date: "2026-02-30" }))),
    "bad_type",
  );
  assertEquals(
    check(tx(op("reminders", { business_date: "tomorrow" }))),
    "bad_type",
  );
  assertEquals(check(tx(op("reminders", { customer_id: "c1" }))), "bad_type");
  assertEquals(
    check(tx(op("reminders", { customer_id: "' or 1=1 --" }))),
    "bad_type",
  );
  assertEquals(check(tx(op("reminders", { customer_id: null }))), "bad_type");
  assertEquals(check(tx(op("reminders", { note: "hi" }))), "bad_shape");
});

Deno.test("reminders: one op per tx, nothing else in it", () => {
  assertEquals(
    check(tx(op("reminders"), op("reminders", { id: U(101) }))),
    "rule_failed:reminder_tx",
  );
  assertEquals(
    check(tx(op("reminders"), op("customers", { id: U(102) }))),
    "rule_failed:reminder_tx",
  );
  assertEquals(
    check(tx(op("customers", { id: U(102) }), op("reminders"))),
    "rule_failed:reminder_tx",
  );
});

Deno.test("reminders: the server checks no cap and no ownership (shape only)", () => {
  // Another customer's subscription and any date are fine here: the desk and
  // the foreign keys are the ones that check those.
  assertEquals(
    check(
      tx(
        op("reminders", {
          list: "expired",
          customer_id: U(900),
          subscription_id: U(901),
          business_date: "2020-01-01",
        }),
      ),
    ),
    "ok",
  );
});

Deno.test("rules subscription_request and event_request (member requests)", () => {
  const req = U(0x78);
  assertEquals(
    check(tx(op("subscriptions", { source: "app", source_id: req }))),
    "ok",
  );
  assertEquals(
    check(
      tx(op("subscriptions", { source: "app", source_id: null })),
    ),
    "rule_failed:subscription_request",
  );
  assertEquals(
    check(tx(op("subscription_events", { kind: "frozen", request_id: req }))),
    "ok",
  );
  assertEquals(
    check(tx(op("subscription_events", { kind: "extended", request_id: req }))),
    "rule_failed:event_request",
  );
  assertEquals(
    check(tx(op("subscription_events", { request_id: "nope" }))),
    "bad_type",
  );
});
