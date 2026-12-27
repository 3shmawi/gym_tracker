// The emails to the admin: fixed plain texts (Arabic, then English) and the
// Brevo call. No link and no address in any of them.

/** Every `kind` the outbox accepts (the check in migration 0073). */
export const MAIL_KINDS = [
  "sign_in",
  "passkey_added",
  "passkey_revoked",
  "code_created",
  "setup_started",
  "recovery_started",
  "passkeys_replaced",
  "signed_out_everywhere",
  "block_lifted",
  "counter_refused",
  "many_failures",
  "daily",
] as const;

export type Mail = { subject: string; text: string };

const SQL = "select private.owner_new_code('<your email>');";
const NOT_YOU = {
  ar: `لو مش أنت: افتح SQL editor في Supabase واعمل كود جديد بالأمر ده:\n${SQL}`,
  en:
    `If this wasn't you: open the Supabase SQL editor and make a new code:\n${SQL}`,
};

type Words = { ar: string; en: string };

function label(data: Record<string, unknown>): string {
  const text = typeof data.label === "string" ? data.label : "";
  return text.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ").slice(0, 60);
}

/** A number or a hash from `data`, or a dash. */
function value(raw: unknown): string {
  return typeof raw === "number" ||
      (typeof raw === "string" && /^[0-9a-f]{1,64}$/.test(raw))
    ? String(raw)
    : "-";
}

function message(
  kind: string,
  data: Record<string, unknown>,
): [Words, Words] {
  const name = label(data);
  switch (kind) {
    case "sign_in":
      return [
        { ar: "دخول جديد", en: "New sign-in" },
        {
          ar: `تم الدخول بمفتاح المرور: ${name}`,
          en: `Signed in with the passkey: ${name}`,
        },
      ];
    case "passkey_added":
      return [
        { ar: "مفتاح مرور جديد", en: "New passkey" },
        {
          ar: `تمت إضافة مفتاح مرور: ${name}`,
          en: `A passkey was added: ${name}`,
        },
      ];
    case "passkey_revoked":
      return [
        { ar: "إلغاء مفتاح مرور", en: "Passkey revoked" },
        {
          ar: `تم إلغاء مفتاح المرور: ${name}`,
          en: `The passkey was revoked: ${name}`,
        },
      ];
    case "code_created":
      return [
        { ar: "كود جديد", en: "New code" },
        {
          ar: "تم عمل كود دخول لمرة واحدة من SQL editor.",
          en: "A one-time code was made in the SQL editor.",
        },
      ];
    case "setup_started":
      return [
        { ar: "بدأ الإعداد", en: "Setup started" },
        {
          ar: "تم استخدام الكود لبدء إعداد مفاتيح المرور.",
          en: "The code was used to start setting up passkeys.",
        },
      ];
    case "recovery_started":
      return [
        { ar: "بدأ الاسترداد", en: "Recovery started" },
        {
          ar: "تم استخدام كود لاسترداد الحساب. كل التغييرات متوقفة.",
          en:
            "A code was used to recover the account. All changes are blocked.",
        },
      ];
    case "passkeys_replaced":
      return data.recovery === true
        ? [
          { ar: "تغيير مفاتيح المرور", en: "Passkeys replaced" },
          {
            ar: "مفتاحان جديدان حلّا محل القديمة. التغييرات متوقفة 24 ساعة.",
            en:
              "Two new passkeys replaced the old ones. Changes stay blocked for 24 hours.",
          },
        ]
        : [
          { ar: "مفاتيح المرور جاهزة", en: "Passkeys ready" },
          {
            ar: "تم تسجيل أول مفتاحين.",
            en: "The first two passkeys were registered.",
          },
        ];
    case "signed_out_everywhere":
      return [
        { ar: "خروج من كل الأجهزة", en: "Signed out everywhere" },
        {
          ar: "تم إنهاء كل الجلسات.",
          en: "Every session was closed.",
        },
      ];
    case "block_lifted":
      return [
        { ar: "تم رفع الإيقاف", en: "Block lifted" },
        {
          ar: "تم رفع إيقاف التغييرات من SQL editor.",
          en: "The change block was lifted in the SQL editor.",
        },
      ];
    case "counter_refused":
      return [
        { ar: "رفض مفتاح مرور", en: "Passkey refused" },
        {
          ar: `عداد المفتاح ${name} لم يزد. قد يكون منسوخًا.`,
          en: `The counter of ${name} did not move. It may have been copied.`,
        },
      ];
    case "many_failures":
      return [
        { ar: "محاولات فاشلة كثيرة", en: "Many failed attempts" },
        {
          ar: `محاولات فاشلة في آخر يوم: ${value(data.failures)}`,
          en: `Failed attempts in the last day: ${value(data.failures)}`,
        },
      ];
    default:
      return [
        { ar: "تنبيه", en: "Alert" },
        {
          ar: "حدث شيء في لوحة المالك. راجع صفحة الأمان.",
          en:
            "Something happened in the owner console. Check the Security page.",
        },
      ];
  }
}

function utc(createdAt: string): string {
  const at = new Date(createdAt);
  return Number.isNaN(at.getTime())
    ? "-"
    : `${at.toISOString().slice(0, 16).replace("T", " ")} UTC`;
}

export function mailText(
  kind: string,
  data: Record<string, unknown>,
  createdAt: string,
): Mail {
  const at = utc(createdAt);
  if (kind === "daily") return daily(data, at);
  const [title, body] = message(kind, data);
  return {
    subject: `Azm Owner: ${title.ar} | ${title.en}`,
    text: [
      body.ar,
      `الوقت: ${at}`,
      NOT_YOU.ar,
      "",
      body.en,
      `Time: ${at}`,
      NOT_YOU.en,
    ].join("\n"),
  };
}

function daily(data: Record<string, unknown>, at: string): Mail {
  const broken = data.broken_at !== null && data.broken_at !== undefined;
  const row = value(data.broken_at);
  const numbers = [
    `last_id: ${value(data.last_id)}`,
    `last_hash: ${value(data.last_hash)}`,
    `failures: ${value(data.failures)}`,
  ];
  return {
    subject: broken
      ? `⚠️ Azm Owner: سجل المراجعة اتغيّر عند الصف ${row} | the audit log was changed at row ${row}`
      : "Azm Owner: التقرير اليومي | Daily report",
    text: [
      broken
        ? `سجل المراجعة اتغيّر عند الصف ${row}.`
        : "احتفظ بهذه الرسالة: فيها نسخة من سجل المراجعة.",
      `الوقت: ${at}`,
      ...numbers,
      ...(broken ? [NOT_YOU.ar] : []),
      "",
      broken
        ? `The audit log was changed at row ${row}.`
        : "Keep this message: it holds a copy of the audit log's last hash.",
      `Time: ${at}`,
      ...numbers,
      ...(broken ? [NOT_YOU.en] : []),
    ].join("\n"),
  };
}

/** Null when Brevo took the mail, else a word for `owner_console_mail_done`. */
export async function sendBrevo(
  fetchFn: typeof fetch,
  mail: {
    key: string;
    from: string;
    to: string;
    subject: string;
    text: string;
  },
): Promise<string | null> {
  try {
    const res = await fetchFn("https://api.brevo.com/v3/smtp/email", {
      method: "POST",
      headers: {
        "api-key": mail.key,
        "content-type": "application/json",
        accept: "application/json",
      },
      body: JSON.stringify({
        sender: { name: "Azm Owner", email: mail.from },
        to: [{ email: mail.to }],
        subject: mail.subject,
        textContent: mail.text,
      }),
      signal: AbortSignal.timeout(10_000),
    });
    await res.body?.cancel();
    return res.ok ? null : `http_${res.status}`;
  } catch (error) {
    return error instanceof Error && error.name === "TimeoutError"
      ? "timeout"
      : "network";
  }
}
