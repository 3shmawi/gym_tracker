import { assertEquals } from "@std/assert";
import {
  clientIp,
  fromBase64url,
  knownTransports,
  normalizeCode,
  toBase64url,
} from "./validate.ts";

Deno.test("base64url round trip, anything else refused", () => {
  const bytes = new Uint8Array([0, 1, 250, 251, 252, 253, 254, 255]);
  assertEquals(fromBase64url(toBase64url(bytes)), bytes);
  for (const bad of ["", "a", "a+b/", "ab==", "a b", "é"]) {
    assertEquals(fromBase64url(bad), null, bad);
  }
});

Deno.test("codes and transports", () => {
  assertEquals(normalizeCode("AB".repeat(16)), "ab".repeat(16));
  assertEquals(normalizeCode("x".repeat(32)), null);
  assertEquals(normalizeCode("-".repeat(200) + "a".repeat(32)), null);
  assertEquals(knownTransports("usb"), []);
  assertEquals(knownTransports(["usb", "internal", "?"]), ["internal", "usb"]);
});

Deno.test("the address comes from the edge, never from the client's first hop", () => {
  const ip = (headers: Record<string, string>) =>
    clientIp(new Headers(headers));
  assertEquals(
    ip({ "cf-connecting-ip": " 203.0.113.1 ", "x-forwarded-for": "1.1.1.1" }),
    "203.0.113.1",
  );
  assertEquals(ip({ "x-forwarded-for": "1.1.1.1, 2.2.2.2" }), "2.2.2.2");
  assertEquals(ip({}), "unknown");
  assertEquals(ip({ "cf-connecting-ip": "9".repeat(200) }).length, 64);
});
