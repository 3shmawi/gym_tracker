import { assert, assertEquals, assertStringIncludes } from "@std/assert";
import { MAIL_KINDS, mailText, sendBrevo } from "./mail.ts";

const AT = "2026-12-27T23:05:09.123+02:00";
const SQL = "select private.owner_new_code('<your email>');";

Deno.test("every kind has a short plain text, Arabic first, times in UTC", () => {
  const generic = mailText("never_heard_of", {}, AT);
  for (const kind of MAIL_KINDS) {
    const mail = mailText(kind, {
      label: "Key 1",
      failures: 250,
      last_id: 9,
      last_hash: "ab".repeat(32),
      broken_at: null,
    }, AT);
    assert(mail.subject !== generic.subject, kind);
    assert(/^[\s\S]*[\u0600-\u06ff][\s\S]*\n\n[\s\S]+$/.test(mail.text), kind);
    assertStringIncludes(mail.text, "2026-12-27 21:05 UTC");
    assert(mail.text.length < 900, kind);
    assert(!/https?:|www\.|\d+\.\d+\.\d+\.\d+/.test(mail.text), kind);
    // No address at all: the only placeholder is the SQL argument.
    assert(!(mail.subject + mail.text).includes("@"), kind);
    if (kind !== "daily") assertStringIncludes(mail.text, SQL);
  }
  assertStringIncludes(generic.text, SQL);
  assertEquals(mailText("sign_in", {}, "garbage").text.includes("-"), true);
});

Deno.test("the label and the numbers come from data", () => {
  for (
    const kind of [
      "sign_in",
      "passkey_added",
      "passkey_revoked",
      "counter_refused",
    ]
  ) {
    assertStringIncludes(
      mailText(kind, { label: "My key" }, AT).text,
      "My key",
    );
  }
  const hostile = mailText("sign_in", { label: "a\r\nBcc: x‮" }, AT);
  assert(!hostile.text.includes("\nBcc"));
  assert(!hostile.text.includes("‮"));
  assert(!mailText("sign_in", { label: { a: 1 } }, AT).text.includes("object"));
  assertStringIncludes(
    mailText("many_failures", { failures: 321 }, AT).text,
    "321",
  );
  assertStringIncludes(
    mailText("passkeys_replaced", { recovery: true }, AT).text,
    "24 hours",
  );
  assert(
    !mailText("passkeys_replaced", { recovery: false }, AT).text.includes(
      "24 hours",
    ),
  );
});

Deno.test("the daily mail carries the chain, and warns when it is broken", () => {
  const data = {
    last_id: 41,
    last_hash: "cd".repeat(32),
    failures: 3,
    broken_at: null,
  };
  const fine = mailText("daily", data, AT);
  assert(!fine.subject.startsWith("⚠️"));
  for (const part of ["last_id: 41", `last_hash: ${"cd".repeat(32)}`, "3"]) {
    assertStringIncludes(fine.text, part);
  }
  const broken = mailText("daily", { ...data, broken_at: 17 }, AT);
  assert(broken.subject.startsWith("⚠️"));
  assertStringIncludes(broken.subject, "row 17");
  assertStringIncludes(broken.text, "The audit log was changed at row 17.");
  assertStringIncludes(broken.text, SQL);
});

Deno.test("Brevo gets the key in its header, and failures become a word", async () => {
  const seen: { url: string; init: RequestInit }[] = [];
  const answer = (status: number): typeof fetch => (url, init) => {
    seen.push({ url: String(url), init: init! });
    return Promise.resolve(new Response("{}", { status }));
  };
  const mail = {
    key: "test-key",
    from: "from@example.com",
    to: "to@example.com",
    subject: "s",
    text: "t",
  };
  assertEquals(await sendBrevo(answer(201), mail), null);
  assertEquals(seen[0].url, "https://api.brevo.com/v3/smtp/email");
  assertEquals(seen[0].init.method, "POST");
  const headers = new Headers(seen[0].init.headers);
  assertEquals(headers.get("api-key"), "test-key");
  assertEquals(headers.get("content-type"), "application/json");
  assertEquals(headers.get("accept"), "application/json");
  assertEquals(JSON.parse(String(seen[0].init.body)), {
    sender: { name: "Azm Owner", email: "from@example.com" },
    to: [{ email: "to@example.com" }],
    subject: "s",
    textContent: "t",
  });
  assert(seen[0].init.signal instanceof AbortSignal);
  assertEquals(await sendBrevo(answer(401), mail), "http_401");
  assertEquals(await sendBrevo(answer(500), mail), "http_500");
  const failing = (name: string): typeof fetch => () =>
    Promise.reject(new DOMException("x", name));
  assertEquals(await sendBrevo(failing("TimeoutError"), mail), "timeout");
  assertEquals(await sendBrevo(failing("NetworkError"), mail), "network");
});
