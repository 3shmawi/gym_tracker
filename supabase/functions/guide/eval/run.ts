// Runs the eval questions against the REAL Gemini model and prints accuracy
// per language. It spends free-tier quota, so it is run by hand before a
// prompt or model change (scripts/guide_eval.sh), never in CI.
//
// Reads GEMINI_API_KEY (and optionally GUIDE_MODEL) from the environment and
// never prints either. A wrong answer prints the question and the expected
// and the real action: the questions are our own test data. A call that
// fails (not a wrong answer) is tried once more after a pause, and a miss
// prints the failure's short reason (an HTTP status or a parse step), never
// the reply text.
import { GeminiClient, pickModel } from "../model.ts";
import { buildUser, SCHEMA, SYSTEM } from "../prompt.ts";
import questions from "./questions.json" with { type: "json" };

type Item = {
  q: string;
  lang: "en" | "ar";
  script: "en" | "ar" | "franco";
  screen: string;
  actions: string[];
  expected_action: string | null;
  expected_exercise: string | null;
};

const apiKey = Deno.env.get("GEMINI_API_KEY");
if (!apiKey) {
  console.error("GEMINI_API_KEY is not set.");
  Deno.exit(1);
}
const client = new GeminiClient(apiKey, pickModel(Deno.env.get("GUIDE_MODEL")));
// The free tier allows a few requests a minute; stay under it.
const PAUSE_MS = 4_500;

type Stat = { total: number; right: number; busy: number; failed: number };
const stats = new Map<string, Stat>();

async function ask(item: Item) {
  return await client.answer(
    {
      system: SYSTEM,
      user: buildUser({
        q: item.q,
        lang: item.lang,
        screen: item.screen,
        actions: item.actions,
      }),
      schema: SCHEMA,
    },
    AbortSignal.timeout(20_000),
  );
}

for (const item of questions.items as Item[]) {
  const s = stats.get(item.script) ??
    { total: 0, right: 0, busy: 0, failed: 0 };
  s.total++;
  stats.set(item.script, s);

  let result = await ask(item);
  if (result.kind !== "ok") {
    await new Promise((resolve) => setTimeout(resolve, 3 * PAUSE_MS));
    result = await ask(item);
  }
  if (result.kind === "busy") s.busy++;
  if (result.kind === "failed") s.failed++;
  const why = result.kind === "failed" ? ` (${result.reason})` : "";
  const json = result.kind === "ok" && typeof result.json === "object" &&
      result.json !== null
    ? result.json as Record<string, unknown>
    : {};
  // The same re-check as the handler: an action outside the list is null.
  const action = typeof json.action === "string" &&
      item.actions.includes(json.action)
    ? json.action
    : null;
  const exercise = action === "howToExercise" &&
      typeof json.exercise_id === "string"
    ? json.exercise_id
    : null;
  const right = result.kind === "ok" && action === item.expected_action &&
    exercise === item.expected_exercise;
  if (right) s.right++;
  else {
    console.log(
      `MISS [${item.script}] ${item.q} -> ${result.kind}${why} ${action}` +
        `${exercise ? `/${exercise}` : ""} (expected ${item.expected_action}` +
        `${item.expected_exercise ? `/${item.expected_exercise}` : ""})`,
    );
  }
  await new Promise((resolve) => setTimeout(resolve, PAUSE_MS));
}

let total = 0;
let right = 0;
for (const [script, s] of stats) {
  total += s.total;
  right += s.right;
  const pct = ((s.right / s.total) * 100).toFixed(1);
  console.log(
    `${script}: ${s.right}/${s.total} (${pct}%)` +
      `${s.busy ? `, ${s.busy} busy` : ""}` +
      `${s.failed ? `, ${s.failed} failed` : ""}`,
  );
}
console.log(`all: ${right}/${total} (${((right / total) * 100).toFixed(1)}%)`);
