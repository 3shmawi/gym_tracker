// The words of a push notification per alert kind (docs/designs/gym_desk.md
// Appendix C), in English and Egyptian Arabic. A notification carries the gym's
// name (title) and the kind with an amount or a count (body): never a customer,
// a staff name, a phone or a free-text reason. `_shared` is not deployed as a
// function of its own.

export type PushLang = "en" | "ar";

export type PushTextInput = {
  kind: string;
  gymName: string;
  /** Money in piastres for the money kinds; days for `extended`; a count for the count kinds. */
  amount: number | null;
  /** A count taken from the alert's refs, if it had one. */
  count?: number | null;
  /** The gym's currency label when known; the product's default (EGP) otherwise. */
  currency?: string | null;
  /**
   * The claim's `summary`: the numbers of a `weekly_summary` alert, or the kind
   * and the stuck flag of a `member_request` alert. Nothing else, never a name.
   */
  summary?: WeeklySummaryRefs | MemberRequestRefs | null;
};

/** `refs` of a `weekly_summary` alert; `change_pct` is absent when the week before had no money in. */
export type WeeklySummaryRefs = {
  week_start?: unknown;
  change_pct?: unknown;
  new?: unknown;
  inactive?: unknown;
};

/** What the claim says about a `member_request` alert: `renew` or `freeze`, and whether it is a stuck one. */
export type MemberRequestRefs = { kind?: unknown; stuck?: unknown };

export type PushText = { title: string; body: string };

const MAX_TITLE = 60;
const FALLBACK_TITLE = { en: "Azm", ar: "عزم" } as const;

const MONEY_KINDS = new Set([
  "void",
  "refund",
  "discount_over_limit",
  "cash_difference",
]);
const COUNT_KINDS = new Set([
  "late_ops",
  "app_checkin_pending",
  "app_checkin_far",
  "checkins_waiting",
]);

/** "1,250" (Western digits in both languages); decimals only when not zero. */
function number(value: number): string {
  return new Intl.NumberFormat("en-US", {
    minimumFractionDigits: Number.isInteger(value) ? 0 : 2,
    maximumFractionDigits: 2,
  }).format(value);
}

function money(piastres: number, lang: PushLang, currency?: string | null) {
  const label = currency && currency.trim() !== ""
    ? currency.trim()
    : (lang === "ar" ? "ج.م" : "EGP");
  return `${number(Math.abs(piastres) / 100)} ${label}`;
}

const EN: Record<string, string> = {
  void: "A sale was voided",
  refund: "Refund",
  check_in_void: "A check-in was voided",
  override: "A check-in was let in with an override",
  discount_over_limit: "Discount over the limit",
  extended: "A subscription was extended",
  owner_pin_used: "The owner PIN was used",
  pin_lockout: "A PIN was locked after wrong tries",
  cash_difference: "The drawer is short or over",
  cash_short: "The drawer is short",
  cash_over: "The drawer is over",
  ops_gap: "Records are missing",
  ops_break: "The record chain broke",
  ops_rollback: "The desk went back in time",
  restore_from_local: "The desk was restored from a copy",
  desk_conflict: "Two records clashed",
  late_ops: "Records from the old PC",
  clock_wrong: "The desk clock is wrong",
  desk_silent: "The desk has gone quiet",
  desk_paired: "A PC was connected",
  app_checkin_pending: "App check-ins are waiting",
  app_checkin_far: "Check-in from far away",
  member_request: "A member sent a request",
  door_code_changed: "The door check-in code was changed",
  checkins_waiting: "Check-ins are waiting for your reply",
  // D14: no client name (a lock screen can be seen by others), unlike D8.
  coach_message: "New message from a client",
};

const AR: Record<string, string> = {
  void: "اتلغت عملية",
  refund: "مرتجع",
  check_in_void: "اتلغى حضور",
  override: "دخول بتجاوز",
  discount_over_limit: "خصم أعلى من الحد",
  extended: "اشتراك اتمدد",
  owner_pin_used: "اتستخدم PIN المالك",
  pin_lockout: "PIN اتقفل بعد محاولات غلط",
  cash_difference: "الدرج ناقص/زايد",
  cash_short: "الدرج ناقص",
  cash_over: "الدرج زايد",
  ops_gap: "فيه سجلات ناقصة",
  ops_break: "تسلسل السجلات اتكسر",
  ops_rollback: "الريسبشن رجع لورا",
  restore_from_local: "الريسبشن اترجّع من نسخة",
  desk_conflict: "سجلين اتعارضوا",
  late_ops: "سجلات من الجهاز القديم",
  clock_wrong: "ساعة الريسبشن غلط",
  desk_silent: "الريسبشن ساكت",
  desk_paired: "جهاز اتوصل",
  app_checkin_pending: "حضور من التطبيق مستني",
  app_checkin_far: "حضور من بعيد",
  member_request: "عضو بعت طلب",
  door_code_changed: "كود QR الحضور اتغيّر",
  checkins_waiting: "متابعات مستنية ردّك",
  coach_message: "رسالة جديدة من عميل",
};

const REQUEST_EN = {
  renew: "A member asked to renew",
  freeze: "A member asked to freeze",
  stuck: "A member request is still waiting",
} as const;
const REQUEST_AR = {
  renew: "عضو طلب تجديد",
  freeze: "عضو طلب إيقاف الاشتراك",
  stuck: "طلب عضو لسه مستني",
} as const;

const WEEKLY_TITLE = { en: "Last week", ar: "الأسبوع اللي فات" } as const;

function whole(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value)
    ? Math.max(0, Math.round(value))
    : 0;
}

/** "(+12%)" / "(-8%)" / "(0%)"; empty when there is no change to show. */
function change(value: unknown): string {
  if (typeof value !== "number" || !Number.isFinite(value)) return "";
  const n = Math.round(value);
  return ` (${n > 0 ? "+" : ""}${number(n)}%)`;
}

/**
 * "Last week at {gym}": "{in} EGP in (+12%) · 3 new · 2 stopped coming".
 * The money is whole pounds with a thousands separator; the change is left
 * out when it is null.
 */
function weeklyText(input: PushTextInput, lang: PushLang): PushText {
  const gym = clipTitle(input.gymName);
  const head = WEEKLY_TITLE[lang];
  const title = gym === ""
    ? head
    : clipTitle(lang === "ar" ? `${head} في ${gym}` : `${head} at ${gym}`);
  const summary = (input.summary ?? {}) as WeeklySummaryRefs;
  const piastres = Number.isFinite(input.amount) ? input.amount ?? 0 : 0;
  const wholeMoney = money(
    Math.round(piastres / 100) * 100,
    lang,
    input.currency,
  );
  const pct = change(summary.change_pct);
  const fresh = number(whole(summary.new));
  const gone = number(whole(summary.inactive));
  return lang === "ar"
    ? {
      title,
      body: `${wholeMoney} دخل${pct} · ${fresh} جديد · ${gone} بطّلوا ييجوا`,
    }
    : {
      title,
      body: `${wholeMoney} in${pct} · ${fresh} new · ${gone} stopped coming`,
    };
}

const GENERIC = { en: "New alert", ar: "تنبيه جديد" } as const;

function days(n: number, lang: PushLang): string {
  if (lang === "en") return `${number(n)} ${n === 1 ? "day" : "days"}`;
  if (n === 1) return "يوم";
  if (n === 2) return "يومين";
  return `${number(n)} ${n >= 3 && n <= 10 ? "أيام" : "يوم"}`;
}

function counted(n: number, lang: PushLang): string {
  return lang === "en" ? `${number(n)} waiting` : `${number(n)} مستنيين`;
}

export function pushText(input: PushTextInput, lang: PushLang): PushText {
  if (input.kind === "weekly_summary") return weeklyText(input, lang);
  const words = lang === "ar" ? AR : EN;
  const title = clipTitle(input.gymName) || FALLBACK_TITLE[lang];
  const amount = Number.isFinite(input.amount) ? input.amount : null;
  const count = Number.isFinite(input.count) ? input.count ?? null : null;
  const base = Object.hasOwn(words, input.kind) ? input.kind : null;
  if (base === null) return { title, body: GENERIC[lang] };

  let line = words[base];
  let extra: string | null = null;
  if (input.kind === "cash_difference" && amount !== null && amount !== 0) {
    line = words[amount < 0 ? "cash_short" : "cash_over"];
    extra = money(amount, lang, input.currency);
  } else if (
    MONEY_KINDS.has(input.kind) && input.kind !== "cash_difference" &&
    amount !== null
  ) {
    extra = money(amount, lang, input.currency);
  } else if (input.kind === "extended" && amount !== null && amount > 0) {
    extra = days(amount, lang);
  } else if (COUNT_KINDS.has(input.kind)) {
    const n = count ?? amount;
    if (n !== null && n > 0) extra = counted(n, lang);
  } else if (input.kind === "member_request") {
    // `renew` or `freeze`; a stuck request is told as "still waiting". The
    // price shows for a renewal; no name, no payer, no reference.
    const refs = (input.summary ?? {}) as MemberRequestRefs;
    const names = lang === "ar" ? REQUEST_AR : REQUEST_EN;
    if (refs.stuck === true) {
      line = names.stuck;
    } else if (refs.kind === "renew" || refs.kind === "freeze") {
      line = names[refs.kind];
    }
    if (refs.stuck !== true && refs.kind === "renew" && amount !== null) {
      extra = money(amount, lang, input.currency);
    }
  }
  return { title, body: extra === null ? line : `${line} — ${extra}` };
}

function clipTitle(name: string): string {
  const text = name.trim();
  return text.length > MAX_TITLE ? `${text.slice(0, MAX_TITLE - 1)}…` : text;
}

/** "N more alerts" for a subscription that has more than the per-run cap. */
export function summaryText(
  gymName: string,
  more: number,
  lang: PushLang,
): PushText {
  const title = clipTitle(gymName) || FALLBACK_TITLE[lang];
  const n = number(Math.max(0, more));
  return {
    title,
    body: lang === "ar" ? `${n} تنبيهات تانية` : `${n} more alerts`,
  };
}
