import { assertEquals } from "@std/assert";
import { toDelete } from "./retention.ts";

const NOW = Date.parse("2026-12-09T12:00:00Z"); // a Wednesday
const DAY = 86_400_000;
const p = (iso: string, desk = "d1", gym = "g1") =>
  `${gym}/${desk}/${Date.parse(iso)}.bin`;
const dateOf = (path: string) =>
  new Date(Number(path.split("/")[2].replace(".bin", ""))).toISOString()
    .slice(0, 10);

Deno.test("nothing to delete for no files, one file, or unparseable names", () => {
  assertEquals(toDelete([], NOW), []);
  assertEquals(toDelete([p("2020-01-01T03:00:00Z")], NOW), []);
  assertEquals(
    toDelete(["g/d/notes.txt", "g/d/12.bin", "g/d/abc.bin", "g/x.bin"], NOW),
    [],
  );
});

Deno.test("an old file is kept as the newest overall, and as the newest of its day", () => {
  const files = [
    p("2020-01-01T03:00:00Z"),
    p("2020-01-01T05:00:00Z"),
    p("2020-01-02T03:00:00Z"),
  ];
  assertEquals(toDelete(files, NOW), [p("2020-01-01T03:00:00Z")]);
});

Deno.test("every file younger than 24 h is kept", () => {
  const files = [
    p("2026-12-09T11:00:00Z"),
    p("2026-12-09T10:00:00Z"), // same day, but young
    p("2026-12-08T13:00:00Z"), // 23 h old: young, and newest of its day
    p("2026-12-08T12:00:01Z"), // 23 h 59 min 59 s: young
    p("2026-12-08T11:59:59Z"), // 24 h and 1 s: old, and not the newest of its day
  ];
  assertEquals(toDelete(files, NOW), [p("2026-12-08T11:59:59Z")]);
});

Deno.test("keeps the newest file of the 7 most recent days only", () => {
  // Nine old days (no Fridays inside 28 days), two files each.
  const files: string[] = [];
  for (let d = 1; d <= 9; d++) {
    const day = `2026-06-0${d}`;
    files.push(p(`${day}T03:00:00Z`), p(`${day}T05:00:00Z`));
  }
  const deleted = toDelete(files, NOW);
  const expected = [
    p("2026-06-01T03:00:00Z"),
    p("2026-06-01T05:00:00Z"),
    p("2026-06-02T03:00:00Z"),
    p("2026-06-02T05:00:00Z"),
    ...[3, 4, 5, 6, 7, 8, 9].map((d) => p(`2026-06-0${d}T03:00:00Z`)),
  ].sort();
  assertEquals(deleted, expected);
});

Deno.test("keeps the Friday snapshot of each of the last 4 weeks, not older ones", () => {
  const files: string[] = [];
  for (let d = 0; d < 40; d++) {
    files.push(`g1/d1/${Date.parse("2026-12-09T03:00:00Z") - d * DAY}.bin`);
  }
  const deleted = new Set(toDelete(files, NOW));
  const kept = files.filter((f) => !deleted.has(f)).map(dateOf).sort();
  assertEquals(kept, [
    "2026-11-13", // Friday, 26 days back
    "2026-11-20",
    "2026-11-27",
    "2026-12-03", // the 7 most recent days: Dec 3 to Dec 9
    "2026-12-04",
    "2026-12-05",
    "2026-12-06",
    "2026-12-07",
    "2026-12-08",
    "2026-12-09",
  ]);
  // 2026-11-06 is a Friday too, but 33 days back.
  assertEquals(deleted.has(p("2026-11-06T03:00:00Z")), true);
});

Deno.test("several desks of one gym count as one stream of files", () => {
  const files = [
    p("2026-12-01T03:00:00Z", "d1"),
    p("2026-12-01T05:00:00Z", "d2"), // newest of that day
    p("2026-12-09T03:00:00Z", "d2"),
  ];
  assertEquals(toDelete(files, NOW), [p("2026-12-01T03:00:00Z", "d1")]);
});

Deno.test("the result does not depend on the order of the input", () => {
  const files = [
    p("2026-05-01T03:00:00Z"),
    p("2026-05-01T04:00:00Z"),
    p("2026-05-02T03:00:00Z"),
    p("2026-12-09T03:00:00Z"),
  ];
  const a = toDelete(files, NOW);
  assertEquals(a, toDelete([...files].reverse(), NOW));
  assertEquals(a, [p("2026-05-01T03:00:00Z")]);
});

Deno.test("unparseable names are never returned, even among deletable files", () => {
  const files = [
    "g1/d1/readme.txt",
    p("2020-01-01T03:00:00Z"),
    p("2020-01-01T05:00:00Z"),
    "g1/d1/x.bin",
    "g1/d1/sub/1765300000000.bin",
  ];
  assertEquals(toDelete(files, NOW), [p("2020-01-01T03:00:00Z")]);
});
