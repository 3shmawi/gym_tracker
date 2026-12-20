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
  "member_request",
  "door_code_changed",
  "checkins_waiting",
  "coach_message",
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

Deno.test("weekly_summary: title, money in whole pounds, change, new and stopped coming (EN)", () => {
  const t = pushText({
    kind: "weekly_summary",
    gymName: "Iron Gym",
    amount: 1250099,
    summary: { week_start: "2026-11-07", change_pct: 12, new: 4, inactive: 7 },
  }, "en");
  assertEquals(t.title, "Last week at Iron Gym");
  assertEquals(t.body, "12,501 EGP in (+12%) · 4 new · 7 stopped coming");
});

Deno.test("weekly_summary: Egyptian Arabic with Western digits", () => {
  const t = pushText({
    kind: "weekly_summary",
    gymName: "جيم الحديد",
    amount: 5000000,
    summary: { change_pct: 3, new: 2, inactive: 1 },
  }, "ar");
  assertEquals(t.title, "الأسبوع اللي فات في جيم الحديد");
  assertEquals(t.body, "50,000 ج.م دخل (+3%) · 2 جديد · 1 بطّلوا ييجوا");
});

Deno.test("weekly_summary: a null change is left out, a negative one keeps its sign, zero new shows 0", () => {
  const en = (summary: Record<string, unknown>) =>
    pushText(
      { kind: "weekly_summary", gymName: "G", amount: 100000, summary },
      "en",
    ).body;
  assertEquals(
    en({ change_pct: null, new: 0, inactive: 0 }),
    "1,000 EGP in · 0 new · 0 stopped coming",
  );
  assertEquals(
    en({ new: 3, inactive: 2 }),
    "1,000 EGP in · 3 new · 2 stopped coming",
  );
  assertEquals(
    en({ change_pct: -8, new: 0, inactive: 5 }),
    "1,000 EGP in (-8%) · 0 new · 5 stopped coming",
  );
  assertEquals(
    en({ change_pct: 0, new: 1, inactive: 0 }),
    "1,000 EGP in (0%) · 1 new · 0 stopped coming",
  );
  const ar = pushText({
    kind: "weekly_summary",
    gymName: "G",
    amount: 100000,
    summary: { change_pct: -8, new: 0, inactive: 5 },
  }, "ar").body;
  assertEquals(ar, "1,000 ج.م دخل (-8%) · 0 جديد · 5 بطّلوا ييجوا");
});

Deno.test("weekly_summary: hostile or missing numbers never print as text", () => {
  const body = pushText({
    kind: "weekly_summary",
    gymName: "G",
    amount: null,
    summary: { change_pct: "<b>x</b>", new: "9", inactive: { a: 1 } },
  }, "en").body;
  assertEquals(body, "0 EGP in · 0 new · 0 stopped coming");
  assertEquals(
    pushText({ kind: "weekly_summary", gymName: "", amount: 100 }, "en").title,
    "Last week",
  );
  const long = pushText(
    { kind: "weekly_summary", gymName: "x".repeat(200), amount: 100 },
    "en",
  ).title;
  assert(long.length <= 60, long);
});

Deno.test("member_request: a renewal shows its price, a freeze does not, a stuck one says it is still waiting", () => {
  const text = (
    summary: Record<string, unknown> | null,
    amount: number | null,
    lang: "en" | "ar",
  ) =>
    pushText({ kind: "member_request", gymName: "G", amount, summary }, lang);
  assertEquals(
    text({ kind: "renew", stuck: false }, 50000, "en").body,
    "A member asked to renew — 500 EGP",
  );
  assertEquals(
    text({ kind: "renew", stuck: false }, 50000, "ar").body,
    "عضو طلب تجديد — 500 ج.م",
  );
  assertEquals(
    text({ kind: "freeze", stuck: false }, null, "en").body,
    "A member asked to freeze",
  );
  assertEquals(
    text({ kind: "freeze", stuck: false }, null, "ar").body,
    "عضو طلب إيقاف الاشتراك",
  );
  assertEquals(
    text({ kind: "renew", stuck: true }, 50000, "en").body,
    "A member request is still waiting",
  );
  assertEquals(
    text({ kind: "renew", stuck: true }, 50000, "ar").body,
    "طلب عضو لسه مستني",
  );
  assertEquals(text(null, null, "en").body, "A member sent a request");
  assertEquals(text(null, null, "ar").body, "عضو بعت طلب");
  assertEquals(text(null, null, "en").title, "G");
});

Deno.test("member_request: hostile refs never print as text", () => {
  const body = pushText({
    kind: "member_request",
    gymName: "G",
    amount: 100,
    summary: { kind: "<b>x</b>", stuck: "yes" },
  }, "en").body;
  assertEquals(body, "A member sent a request");
  assert(!/<|payer|reference/i.test(body));
});

Deno.test("waiting check-ins: a count in both languages, none when it is 0 or missing, never a name", () => {
  const t = (count: number | null | undefined, lang: "en" | "ar") =>
    pushText({
      kind: "checkins_waiting",
      gymName: "Coach",
      amount: null,
      count,
    }, lang)
      .body;
  assertEquals(
    t(2, "en"),
    "Check-ins are waiting for your reply — 2 waiting",
  );
  assertEquals(t(2, "ar"), "متابعات مستنية ردّك — 2 مستنيين");
  for (const n of [0, null, undefined]) {
    assertEquals(t(n, "en"), "Check-ins are waiting for your reply");
    assertEquals(t(n, "ar"), "متابعات مستنية ردّك");
  }
});
