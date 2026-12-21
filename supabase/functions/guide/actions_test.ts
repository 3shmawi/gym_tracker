import { assert, assertEquals } from "@std/assert";
import actionsJson from "./actions.json" with { type: "json" };

type Action = { id: string; about: string; param: string | null };
type Shared = { actions: Action[]; exercises: string[] };

// The list the guide function and the app share. The Dart test
// (test/features/guide/guide_shared_list_test.dart) keeps it equal to
// `GuideAction` and the exercise catalog.
const shared: Shared = actionsJson;

Deno.test("action ids are unique lowerCamelCase", () => {
  const ids = shared.actions.map((a) => a.id);
  assertEquals(new Set(ids).size, ids.length);
  assert(ids.length > 0);
  for (const id of ids) assert(/^[a-z][a-zA-Z0-9]*$/.test(id), id);
});

Deno.test("each action has a short plain line and a known param", () => {
  for (const a of shared.actions) {
    assert(typeof a.about === "string", a.id);
    assert(a.about.length > 0 && a.about.length <= 200, a.id);
    assert(a.param === null || a.param === "exerciseId", a.id);
  }
});

Deno.test("exercise ids are unique snake_case", () => {
  assertEquals(new Set(shared.exercises).size, shared.exercises.length);
  assert(shared.exercises.length > 0);
  for (const id of shared.exercises) assert(/^[a-z0-9_]+$/.test(id), id);
});

Deno.test("actions with a param are the ones the app expects", () => {
  const withParam = shared.actions.filter((a) => a.param !== null).map((
    a,
  ) => a.id);
  assertEquals(withParam, ["howToExercise"]);
});
