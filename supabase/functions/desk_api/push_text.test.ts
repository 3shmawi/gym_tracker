import { assert, assertEquals, assertNotEquals } from "@std/assert";
import { pushText, summaryText } from "../_shared/push_text.ts";

const KINDS = [
  "void",
  "refund",
  "check_in_void",
  "override",
  "discount_over_limit",
  "extended",
  "owner_pin_used",
  "pin_lockout",
  "cash_difference",
  "ops_gap",
  "ops_break",
  "ops_rollback",
  "restore_from_local",
  "desk_conflict",
  "late_ops",
  "clock_wrong",
  "desk_silent",
  "desk_paired",
  "app_checkin_pending",
  "app_checkin_far",
];

Deno.test("every alert kind has a body in English and Arabic, with the gym as title", () => {
  for (const kind of KINDS) {
    for (const lang of ["en", "ar"] as const) {
      const t = pushText(
        { kind, gymName: "Iron Gym", amount: 15000, count: null },
        lang,
      );
      assertEquals(t.title, "Iron Gym");
      assert(t.body.length > 0, kind);
      assert(!/[{}]/.test(t.body + t.title), `${kind} ${lang}: ${t.body}`);
      assertNotEquals(t.body, lang === "en" ? "New alert" : "تنبيه جديد");
    }
  }
});

Deno.test("amounts: money in the gym currency, days and counts", () => {
  const en = (kind: string, amount: number | null, extra = {}) =>
    pushText({ kind, gymName: "G", amount, ...extra }, "en").body;
  assertEquals(en("void", 15000), "A sale was voided — 150 EGP");
  assertEquals(en("void", null), "A sale was voided");
  assertEquals(en("refund", 125050), "Refund — 1,250.50 EGP");
  assertEquals(en("refund", 5000, { currency: "SAR" }), "Refund — 50 SAR");
  assertEquals(en("cash_difference", -5000), "The drawer is short — 50 EGP");
  assertEquals(en("cash_difference", 5000), "The drawer is over — 50 EGP");
  assertEquals(en("cash_difference", 0), "The drawer is short or over");
  assertEquals(en("extended", 3), "A subscription was extended — 3 days");
  assertEquals(en("extended", 1), "A subscription was extended — 1 day");
  assertEquals(
    en("late_ops", null, { count: 4 }),
    "Records from the old PC — 4 waiting",
  );
  assertEquals(
    en("app_checkin_pending", 2),
    "App check-ins are waiting — 2 waiting",
  );
  // clock_wrong keeps seconds in `amount`: never shown
  assertEquals(en("clock_wrong", 300), "The desk clock is wrong");
  const ar = pushText({ kind: "void", gymName: "جيم", amount: 15000 }, "ar");
  assertEquals(ar.title, "جيم");
  assertEquals(ar.body, "اتلغت عملية — 150 ج.م");
});

Deno.test("an unknown kind is a generic alert", () => {
  assertEquals(
    pushText({ kind: "from_the_future", gymName: "G", amount: 1 }, "en").body,
    "New alert",
  );
  assertEquals(
    pushText({ kind: "constructor", gymName: "G", amount: 1 }, "ar").body,
    "تنبيه جديد",
  );
});

Deno.test("only the gym name, kind and numbers can appear: never a name or a reason", () => {
  // the input type has no staff or reason field; extra fields are never read
  const input = {
    kind: "void",
    gymName: "G",
    amount: 100,
    staffName: "Secret Sara",
    reason: "secret reason",
    customer: "Secret Customer",
  };
  for (const lang of ["en", "ar"] as const) {
    const t = pushText(input, lang);
    assert(!/Secret|secret/.test(t.title + t.body));
  }
});

Deno.test("title: empty gym name falls back, a long one is clipped; summary text", () => {
  assertEquals(
    pushText({ kind: "void", gymName: " ", amount: null }, "en").title,
    "Azm",
  );
  assertEquals(
    pushText({ kind: "void", gymName: "x".repeat(200), amount: null }, "en")
      .title.length,
    60,
  );
  assertEquals(summaryText("G", 3, "en"), {
    title: "G",
    body: "3 more alerts",
  });
  assertEquals(summaryText("G", 3, "ar").body, "3 تنبيهات تانية");
});
