// desk_rules: the rules every Azm Desk tx must pass before it is written
// (docs/designs/gym_desk.md §6.3 and Appendix A/B). Used by the desk before
// it writes locally and by the Edge Function `desk_api` before it applies.
// Pure TypeScript, table-driven, no Deno APIs.
//
// validateTx answers `{ok: true}` or `{ok: false, code}` where code is one
// of Appendix B: bad_shape, bad_type, over_cap, text_too_long,
// action_not_allowed, rule_failed:<rule>. (unknown_ref, cross_gym_ref and
// unknown_row are the database's to say.) It never throws and never echoes
// the input back.

export type Verdict = { ok: true } | { ok: false; code: string };

/** The most ops one tx may carry (R7). */
export const MAX_OPS = 5000;

/** Caps in piastres (§6.3). */
export const CAP_MONEY = 50_000_000;
export const CAP_EXPENSE = 1_000_000_000;

const MAX_JSON_TEXT = 4000;

type Col = {
  t: "text" | "int" | "bool" | "date" | "json" | "id";
  null?: boolean;
  /** text: max length; int: unused */
  max?: number;
  /** text: min length; int: min value */
  min?: number;
  /** int: max value */
  hi?: number;
  enum?: readonly string[];
  /** out of range is `over_cap` instead of `bad_type` */
  money?: boolean;
  /** json: the required top-level type */
  json?: "array" | "object";
  /** a row may leave the column out (an older desk): the rules read it as its default */
  optional?: boolean;
};

const text = (max: number, o: Partial<Col> = {}): Col => ({
  t: "text",
  max,
  ...o,
});
const oneOf = (values: readonly string[], o: Partial<Col> = {}): Col => ({
  t: "text",
  enum: values,
  ...o,
});
const int = (o: Partial<Col> = {}): Col => ({ t: "int", min: 0, ...o });
const money = (hi: number, min = 0, o: Partial<Col> = {}): Col => ({
  t: "int",
  money: true,
  min,
  hi,
  ...o,
});
const flag = (): Col => ({ t: "bool" });
const date = (o: Partial<Col> = {}): Col => ({ t: "date", ...o });
const id = (o: Partial<Col> = {}): Col => ({ t: "id", ...o });
const json = (kind: "array" | "object"): Col => ({ t: "json", json: kind });

const NULL = { null: true } as const;

export type TableDef = {
  mutable: boolean;
  /** `id` is a UUID, except settings ('gym'). */
  fixedId?: string;
  cols: Record<string, Col>;
};

/** Appendix A. `id`, `created_at`, `staff_id` and `tx_id` are common (below). */
export const TABLES: Readonly<Record<string, TableDef>> = {
  customers: {
    mutable: true,
    cols: {
      name: text(80, { min: 1 }),
      phone: text(20, NULL),
      gender: oneOf(["m", "f"], NULL),
      birth_year: int({ null: true, min: 1900, hi: 2100 }),
      photo_id: id(NULL),
      barcode: text(64, { min: 1 }),
      notes: text(500, NULL),
      azm_membership_id: id(NULL),
      source: text(20, { min: 1 }),
      source_id: text(64, NULL),
      archived_at: int(NULL),
      anonymized_at: int(NULL),
      updated_at: int(),
    },
  },
  packages: {
    mutable: true,
    cols: {
      name: text(80, { min: 1 }),
      days: int({ min: 1, hi: 3650 }),
      sessions: int({ null: true, min: 1, hi: 100_000 }),
      list_price: money(CAP_MONEY),
      max_freeze_days: int({ hi: 3650 }),
      private: flag(),
      active: flag(),
      updated_at: int(),
    },
  },
  products: {
    mutable: true,
    cols: {
      name: text(80, { min: 1 }),
      barcode: text(64, NULL),
      price: money(CAP_MONEY),
      cost: money(CAP_MONEY, 0, NULL),
      low_stock_level: int({ null: true, hi: 1_000_000 }),
      active: flag(),
      updated_at: int(),
    },
  },
  desk_staff: {
    mutable: true,
    cols: {
      name: text(80, { min: 1 }),
      role: oneOf(["owner", "staff"]),
      permissions: json("array"),
      active: flag(),
      updated_at: int(),
    },
  },
  settings: {
    mutable: true,
    fixedId: "gym",
    cols: {
      time_zone: text(64, { min: 1 }),
      discount_limit_pct: int({ hi: 100 }),
      cash_diff_alert: money(CAP_EXPENSE),
      receipt_header: text(200),
      wa_templates: json("object"),
      updated_at: int(),
    },
  },
  subscriptions: {
    mutable: false,
    cols: {
      customer_id: id(),
      package_id: id(),
      pkg_name: text(80, { min: 1 }),
      pkg_days: int({ min: 1, hi: 3650 }),
      pkg_sessions: int({ null: true, min: 1, hi: 100_000 }),
      start_date: date(),
      list_price: money(CAP_MONEY),
      discount: money(CAP_MONEY),
      agreed_price: money(CAP_MONEY),
      discount_approved_by: id(NULL),
      coach_name: text(80, NULL),
      source: text(20, { min: 1 }),
      source_id: text(64, NULL),
    },
  },
  subscription_events: {
    mutable: false,
    cols: {
      subscription_id: id(),
      kind: oneOf(["frozen", "unfrozen", "extended", "voided"]),
      on_date: date(),
      days: int({ null: true, min: 1, hi: 3650 }),
      reason: text(200, NULL),
      // D1a: the member request a freeze answers (a desk from before D1a leaves it out).
      request_id: id(NULL),
    },
  },
  payments: {
    mutable: false,
    cols: {
      customer_id: id(NULL),
      kind: oneOf(["payment", "refund"]),
      amount: money(CAP_MONEY, 1),
      method: oneOf(["cash", "card", "wallet", "transfer"]),
      subscription_id: id(NULL),
      sale_id: id(NULL),
      refund_of: id(NULL),
      cash_session_id: id(NULL),
      business_date: date(),
      source: text(20, { min: 1 }),
    },
  },
  check_ins: {
    mutable: false,
    cols: {
      customer_id: id(),
      subscription_id: id(NULL),
      at: int(),
      result: oneOf([
        "ok",
        "override",
        "frozen",
        "expired",
        "no_sessions",
        "none",
        "not_started",
        "unknown",
      ]),
      override_reason: text(200, NULL),
      cash_session_id: id(NULL),
      business_date: date(),
      // W6a: `desk` (a scan or a manual check-in) or `app` (a request from the Azm
      // app, with request_id). A desk from before W6a leaves both out.
      source: oneOf(["desk", "app"], { optional: true }),
      request_id: id(NULL),
    },
  },
  check_in_voids: {
    mutable: false,
    cols: { check_in_id: id(), reason: text(200, { min: 1 }) },
  },
  sales: {
    mutable: false,
    cols: {
      customer_id: id(NULL),
      kind: oneOf(["sale", "sale_void"]),
      void_of: id(NULL),
      on_credit: flag(),
      cash_session_id: id(NULL),
      business_date: date(),
    },
  },
  sale_lines: {
    mutable: false,
    cols: {
      sale_id: id(),
      product_id: id(),
      qty: int({ min: 1, hi: 1_000_000, money: false }),
      unit_price: money(CAP_MONEY),
      discount: money(CAP_MONEY),
      agreed_price: money(CAP_MONEY),
    },
  },
  stock_moves: {
    mutable: false,
    cols: {
      product_id: id(),
      qty: int({ min: -1_000_000, hi: 1_000_000 }),
      kind: oneOf(["sale", "sale_void", "purchase", "adjust"]),
      unit_cost: money(CAP_MONEY, 0, NULL),
      sale_id: id(NULL),
    },
  },
  expenses: {
    mutable: false,
    cols: {
      category: text(40, { min: 1 }),
      amount: money(CAP_EXPENSE, 1),
      kind: oneOf(["expense", "expense_void"]),
      void_of: id(NULL),
      paid_from_drawer: flag(),
      note: text(500, NULL),
      cash_session_id: id(NULL),
      business_date: date(),
    },
  },
  cash_session_events: {
    mutable: false,
    cols: {
      session_id: id(),
      kind: oneOf(["opened", "closed"]),
      float: money(CAP_EXPENSE, 0, NULL),
      counted: money(CAP_EXPENSE, 0, NULL),
      expected: money(CAP_EXPENSE, -CAP_EXPENSE, NULL),
      note: text(500, NULL),
    },
  },
  staff_events: {
    mutable: false,
    cols: {
      kind: oneOf(["pin_lockout", "owner_pin_used"]),
      details: json("object"),
    },
  },
  // "Contacted" marks of the renewals follow-up (N2a, docs/designs/renewals_followup.md
  // 6.2). Append-only. Shape checks only (F12): the cap per day and the
  // ownership of the subscription are the desk's; the server has its FKs.
  reminders: {
    mutable: false,
    cols: {
      customer_id: id(),
      list: oneOf(["expiring", "expired", "debt", "inactive"]),
      subscription_id: id(NULL),
      channel: oneOf(["whatsapp", "other"]),
      business_date: date(),
    },
  },
};

/** Columns every synced row has. */
const COMMON: Record<string, Col> = {
  id: id(),
  created_at: int(),
  staff_id: id(),
  tx_id: id(),
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

const fail = (code: string): Verdict => ({ ok: false, code });
const OK: Verdict = { ok: true };

function isRecord(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

function validDate(s: string): boolean {
  const m = DATE.exec(s);
  if (m === null) return false;
  const y = Number(m[1]);
  const mo = Number(m[2]);
  const d = Number(m[3]);
  const t = new Date(Date.UTC(y, mo - 1, d));
  return t.getUTCFullYear() === y && t.getUTCMonth() === mo - 1 &&
    t.getUTCDate() === d;
}

/** null = fine, else the error code. */
function checkValue(col: Col, value: unknown): string | null {
  if (value === null) return col.null === true ? null : "bad_type";
  switch (col.t) {
    case "id":
      return typeof value === "string" && UUID.test(value) ? null : "bad_type";
    case "text": {
      if (typeof value !== "string") return "bad_type";
      const length = [...value].length;
      if (col.max !== undefined && length > col.max) return "text_too_long";
      if (col.min !== undefined && length < col.min) return "bad_type";
      if (col.enum !== undefined && !col.enum.includes(value)) {
        return "bad_type";
      }
      return null;
    }
    case "int": {
      if (typeof value !== "number" || !Number.isSafeInteger(value)) {
        return "bad_type";
      }
      const outside = (col.min !== undefined && value < col.min) ||
        (col.hi !== undefined && value > col.hi);
      if (outside) return col.money === true ? "over_cap" : "bad_type";
      return null;
    }
    case "bool":
      return value === 0 || value === 1 ? null : "bad_type";
    case "date":
      return typeof value === "string" && validDate(value) ? null : "bad_type";
    case "json": {
      if (typeof value !== "string") return "bad_type";
      if (value.length > MAX_JSON_TEXT) return "text_too_long";
      let parsed: unknown;
      try {
        parsed = JSON.parse(value);
      } catch {
        return "bad_type";
      }
      const kind = col.json === "array"
        ? Array.isArray(parsed)
        : isRecord(parsed);
      return kind ? null : "bad_type";
    }
  }
}

/** Shape, types and caps of one row. null = fine. */
function checkRow(def: TableDef, row: unknown): string | null {
  if (!isRecord(row)) return "bad_shape";
  const cols = def.cols;
  for (const key of Object.keys(row)) {
    if (!(key in cols) && !(key in COMMON)) return "bad_shape";
  }
  for (const key of Object.keys(COMMON)) {
    if (!(key in row)) return "bad_shape";
  }
  for (const [key, col] of Object.entries(cols)) {
    if (col.null !== true && col.optional !== true && !(key in row)) {
      return "bad_shape";
    }
  }
  // Types after shape, so "unknown column" always wins over "wrong type".
  for (const [key, col] of Object.entries(COMMON)) {
    if (key === "id" && def.fixedId !== undefined) {
      if (row.id !== def.fixedId) return "bad_type";
      continue;
    }
    const problem = checkValue(col, row[key]);
    if (problem !== null) return problem;
  }
  for (const [key, col] of Object.entries(cols)) {
    if (!(key in row)) continue;
    const problem = checkValue(col, row[key]);
    if (problem !== null) return problem;
  }
  return null;
}

type Row = Record<string, unknown>;
type CheckedOp = { table: string; action: string; row: Row };

const rows = (ops: CheckedOp[], table: string): Row[] =>
  ops.filter((o) => o.table === table).map((o) => o.row);

/** The tx-shape rules of §6.3. Returns the rule name that failed, or null. */
function checkTxRules(ops: CheckedOp[]): string | null {
  const num = (v: unknown) => v as number;

  for (const s of rows(ops, "subscriptions")) {
    const list = num(s.list_price);
    const discount = num(s.discount);
    if (discount > list || num(s.agreed_price) !== list - discount) {
      return "subscription_price";
    }
  }

  const lines = rows(ops, "sale_lines");
  for (const l of lines) {
    const total = num(l.unit_price) * num(l.qty) - num(l.discount);
    if (total < 0 || num(l.agreed_price) !== total) return "sale_line_price";
  }

  const moves = rows(ops, "stock_moves");
  const payments = rows(ops, "payments");
  for (const sale of rows(ops, "sales")) {
    if (sale.kind !== "sale") continue;
    const own = lines.filter((l) => l.sale_id === sale.id);
    if (own.length > 0) {
      const wanted = own.map((l) => `${l.product_id}|${-num(l.qty)}`).sort();
      const got = moves
        .filter((m) => m.sale_id === sale.id && m.kind === "sale")
        .map((m) => `${m.product_id}|${m.qty}`)
        .sort();
      if (wanted.length !== got.length || wanted.some((w, i) => w !== got[i])) {
        return "sale_stock";
      }
    }
    const free = own.length > 0 &&
      own.reduce((sum, l) => sum + num(l.agreed_price), 0) === 0;
    if (sale.on_credit === 0 && !free) {
      const paid = payments.some((p) =>
        p.sale_id === sale.id && p.kind === "payment"
      );
      if (!paid) return "sale_payment";
    }
  }

  // Member requests (docs/designs/member_requests.md R7, R8): a sale from the app
  // names its request in source_id, and only a freeze names one in a subscription event.
  for (const s of rows(ops, "subscriptions")) {
    if (s.source === "app" && (s.source_id ?? null) === null) {
      return "subscription_request";
    }
  }
  for (const e of rows(ops, "subscription_events")) {
    if ((e.request_id ?? null) !== null && e.kind !== "frozen") {
      return "event_request";
    }
  }

  // §6.14: a check-in is an app check-in exactly when it names its request.
  for (const c of rows(ops, "check_ins")) {
    const app = c.source === "app";
    const named = c.request_id !== undefined && c.request_id !== null;
    if (app !== named) return "checkin_request";
  }

  // A mark is alone in its tx, and names a subscription unless it is a debt one.
  const marks = rows(ops, "reminders");
  if (marks.length > 0) {
    if (ops.length !== 1) return "reminder_tx";
    for (const m of marks) {
      if ((m.list === "debt") !== ((m.subscription_id ?? null) === null)) {
        return "reminder_subscription";
      }
    }
  }

  if (moves.some((m) => m.kind === "purchase")) {
    const paired = rows(ops, "expenses").some((e) =>
      e.category === "stock_purchase" && e.kind === "expense"
    );
    if (!paired) return "purchase_pair";
  }
  return null;
}

/**
 * Validates one tx: `{tx_id, ops: [{table, action, row}]}`. Ops may carry
 * more fields (seq, prev_hash, hash): they are not looked at here.
 */
export function validateTx(tx: unknown): Verdict {
  if (!isRecord(tx)) return fail("bad_shape");
  if (typeof tx.tx_id !== "string" || !UUID.test(tx.tx_id)) {
    return fail("bad_shape");
  }
  if (!Array.isArray(tx.ops) || tx.ops.length === 0) return fail("bad_shape");
  if (tx.ops.length > MAX_OPS) return fail("rule_failed:ops_limit");

  const checked: CheckedOp[] = [];
  for (const op of tx.ops as unknown[]) {
    if (!isRecord(op)) return fail("bad_shape");
    const { table, action, row } = op;
    if (typeof table !== "string" || !Object.hasOwn(TABLES, table)) {
      return fail("bad_shape");
    }
    if (action !== "insert" && action !== "update") return fail("bad_shape");
    const def = TABLES[table];
    if (def === undefined) return fail("bad_shape");
    if (action === "update" && !def.mutable) return fail("action_not_allowed");
    const problem = checkRow(def, row);
    if (problem !== null) return fail(problem);
    const r = row as Row;
    if (r.tx_id !== tx.tx_id) return fail("rule_failed:tx_id");
    checked.push({ table, action, row: r });
  }

  const broken = checkTxRules(checked);
  return broken === null ? OK : fail(`rule_failed:${broken}`);
}
