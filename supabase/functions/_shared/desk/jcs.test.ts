import { assertEquals, assertThrows } from "@std/assert";
import { jcs, JcsError } from "./jcs.ts";

Deno.test("scalars", () => {
  assertEquals(jcs(null), "null");
  assertEquals(jcs(true), "true");
  assertEquals(jcs(false), "false");
  assertEquals(jcs("a"), '"a"');
  assertEquals(jcs(0), "0");
  assertEquals(jcs(-0), "0");
  assertEquals(jcs(-12), "-12");
});

// RFC 8785 section 3.2.2 number serialization examples (ECMAScript form).
Deno.test("numbers use the ECMAScript form (RFC 8785 appendix B)", () => {
  assertEquals(jcs(1e21), "1e+21");
  assertEquals(jcs(1e-7), "1e-7");
  assertEquals(jcs(0.000001), "0.000001");
  assertEquals(jcs(333333333.3333333), "333333333.3333333");
  assertEquals(jcs(1.5), "1.5");
  assertEquals(jcs(4.5), "4.5");
  assertEquals(jcs(2e-3), "0.002");
  assertEquals(jcs(9007199254740991), "9007199254740991");
  assertEquals(jcs(123456789012345680000), "123456789012345680000");
  assertEquals(jcs(5e-324), "5e-324");
  assertEquals(jcs(1.7976931348623157e308), "1.7976931348623157e+308");
});

// RFC 8785 section 3.2.3: the structured example.
Deno.test("the RFC 8785 sorting example", () => {
  const input = {
    "€": "Euro Sign",
    "\r": "Carriage Return",
    "דּ": "Hebrew Letter Dalet With Dagesh",
    "1": "One",
    "😀": "Emoji: Grinning Face",
    "\u0080": "Control",
    "ö": "Latin Small Letter O With Diaeresis",
  };
  assertEquals(
    jcs(input),
    '{"\\r":"Carriage Return","1":"One","\u0080":"Control",' +
      '"\u00f6":"Latin Small Letter O With Diaeresis","\u20ac":"Euro Sign",' +
      '"\ud83d\ude00":"Emoji: Grinning Face",' +
      '"\ufb33":"Hebrew Letter Dalet With Dagesh"}',
  );
});

// RFC 8785 section 3.2.2: the literal/number/string example.
Deno.test("the RFC 8785 data example", () => {
  const input = JSON.parse(
    '{"numbers":[333333333.33333329,1E30,4.50,2e-3,0.000000000000000000000000001],"string":"\\u20ac$\\u000F\\u000aA\'\\u0042\\u0022\\u005c\\\\\\"/","literals":[null,true,false]}',
  );
  assertEquals(
    jcs(input),
    '{"literals":[null,true,false],"numbers":[333333333.3333333,1e+30,4.5,0.002,1e-27],"string":"€$\\u000f\\nA\'B\\"\\\\\\\\\\"/"}',
  );
});

Deno.test("keys are sorted at every level; arrays keep their order", () => {
  assertEquals(
    jcs({ b: 1, a: { d: [3, 1, 2], c: null }, A: "x" }),
    '{"A":"x","a":{"c":null,"d":[3,1,2]},"b":1}',
  );
});

Deno.test("unicode is written as is, except what JSON must escape", () => {
  assertEquals(jcs("مرحبا"), '"مرحبا"');
  assertEquals(jcs("a b"), '"a b"');
  assertEquals(jcs("\u0000\u001f"), '"\\u0000\\u001f"');
  assertEquals(jcs({ "ب": 1, "a": 2 }), '{"a":2,"ب":1}');
});

Deno.test("empty containers", () => {
  assertEquals(jcs({}), "{}");
  assertEquals(jcs([]), "[]");
});

Deno.test("values JSON cannot hold are errors", () => {
  assertThrows(() => jcs(NaN), JcsError);
  assertThrows(() => jcs(Infinity), JcsError);
  assertThrows(() => jcs(-Infinity), JcsError);
  assertThrows(() => jcs(undefined), JcsError);
  assertThrows(() => jcs(() => 1), JcsError);
  assertThrows(() => jcs(Symbol("x")), JcsError);
  assertThrows(() => jcs(10n), JcsError);
  assertThrows(() => jcs({ a: undefined }), JcsError);
  assertThrows(() => jcs([1, undefined]), JcsError);
  assertThrows(() => jcs({ a: { b: NaN } }), JcsError);
});
