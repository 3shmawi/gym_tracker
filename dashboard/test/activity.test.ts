import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { ACTIVITY_GROUPS, ACTIVITY_KINDS, ActivityRepository, KIND_GROUPS, beforeFilter, parseDetails, toActivityRow, type ActivityKind } from '../src/activity/activity';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const AT = '2026-12-06T17:03:46.19704+00:00';

interface Call {
  readonly method: string;
  readonly args: readonly unknown[];
}

/** A recording stand-in for the query builder: every call is kept; awaiting answers `result`. */
function fake(result: { data: unknown; error: unknown }) {
  const calls: Call[] = [];
  let tables = 0;
  const builder: unknown = new Proxy(
    {},
    {
      get(_t, prop: string) {
        if (prop === 'then') return (resolve: (v: unknown) => void) => { resolve(result); };
        return (...args: unknown[]) => {
          calls.push({ method: prop, args });
          return builder;
        };
      },
    },
  );
  const client = { from: (table: string) => { tables++; calls.push({ method: 'from', args: [table] }); return builder; } } as unknown as SupabaseClient;
  return { client, calls, requests: () => tables };
}

const row = (n: number, over: Record<string, unknown> = {}) => ({
  id: n,
  at: `2026-12-06T17:${String(59 - (n % 60)).padStart(2, '0')}:00+00:00`,
  actor_membership_id: id(1),
  actor_role: 'owner',
  kind: 'plan_saved',
  target_membership_id: id(3),
  details: { days: 3 },
  ...over,
});
const rows = (count: number) => Array.from({ length: count }, (_, i) => row(1000 - i));
const named = (calls: Call[], method: string) => calls.filter((c) => c.method === method).map((c) => c.args);

describe('ActivityRepository.page: the query', () => {
  it('asks the gym\'s rows newest first (time, then id), 51 at a time, with only the columns it shows', async () => {
    const { client, calls } = fake({ data: [], error: null });
    await new ActivityRepository(client).page(GYM);
    expect(named(calls, 'from')).toEqual([['gym_activity']]);
    expect(named(calls, 'select')).toEqual([['id, at, actor_membership_id, actor_role, kind, target_membership_id, details']]);
    expect(named(calls, 'eq')).toEqual([['gym_id', GYM]]);
    expect(named(calls, 'order')).toEqual([['at', { ascending: false }], ['id', { ascending: false }]]);
    expect(named(calls, 'limit')).toEqual([[51]]);
    expect(named(calls, 'or')).toEqual([]);
  });

  it('applies every filter', async () => {
    const { client, calls } = fake({ data: [], error: null });
    const from = new Date('2026-12-01T00:00:00Z');
    const to = new Date('2026-12-05T23:59:59Z');
    await new ActivityRepository(client).page(GYM, { actor: id(1), target: id(3), kinds: KIND_GROUPS.plans, from, to });
    expect(named(calls, 'eq')).toEqual([['gym_id', GYM], ['actor_membership_id', id(1)], ['target_membership_id', id(3)]]);
    expect(named(calls, 'in')).toEqual([['kind', ['plan_saved', 'plan_template_applied']]]);
    expect(named(calls, 'gte')).toEqual([['at', from.toISOString()]]);
    expect(named(calls, 'lte')).toEqual([['at', to.toISOString()]]);
  });

  it('builds the keyset filter from the last row: older time, or the same time and a smaller id', async () => {
    const { client, calls } = fake({ data: [], error: null });
    await new ActivityRepository(client).page(GYM, { before: { at: AT, id: 77 } });
    expect(named(calls, 'or')).toEqual([[`at.lt.${AT},and(at.eq.${AT},id.lt.77)`]]);
    expect(beforeFilter({ at: '2026-12-06T17:03:46Z', id: 0 })).toBe('at.lt.2026-12-06T17:03:46Z,and(at.eq.2026-12-06T17:03:46Z,id.lt.0)');
  });

  it('knows the three body measurement kinds, in their own group', () => {
    expect(KIND_GROUPS.body).toEqual(['body_entry_added', 'body_entry_edited', 'body_entry_deleted']);
    expect(toActivityRow({ id: 5, at: AT, actor_membership_id: id(1), actor_role: 'captain', kind: 'body_entry_added', target_membership_id: id(3), details: {} })).toMatchObject({ kind: 'body_entry_added', targetId: id(3) });
  });

  it('every kind of every group is a known kind, and each kind is in exactly one group', () => {
    const grouped = ACTIVITY_GROUPS.flatMap((g) => KIND_GROUPS[g]);
    expect([...grouped].sort()).toEqual([...ACTIVITY_KINDS].sort());
  });
});

describe('ActivityRepository.page: paging', () => {
  it('50 rows or fewer: no more', async () => {
    const { client } = fake({ data: rows(50), error: null });
    const result = await new ActivityRepository(client).page(GYM);
    expect(result.ok && result.value?.rows).toHaveLength(50);
    expect(result.ok && result.value?.more).toBe(false);
    expect(result.ok && result.value?.next).toBeNull();
  });

  it('51 rows back: 50 are returned, more is true and the next page starts after the 50th', async () => {
    const data = rows(51);
    const { client } = fake({ data, error: null });
    const result = await new ActivityRepository(client).page(GYM);
    if (!result.ok || !result.value) throw new Error('expected a page');
    expect(result.value.rows).toHaveLength(50);
    expect(result.value.more).toBe(true);
    expect(result.value.next).toEqual({ at: data[49]?.at, id: data[49]?.id });
    expect(result.value.rows[0]?.id).toBe(1000);
  });

  it('the cursor keeps the server\'s timestamp (microseconds), not a rounded date', async () => {
    const { client } = fake({ data: [row(5, { at: AT })], error: null });
    const result = await new ActivityRepository(client).page(GYM);
    expect(result.ok && result.value?.rows[0]?.cursor).toEqual({ at: AT, id: 5 });
  });

  it('a whole page of unknown kinds still pages on', async () => {
    const data = Array.from({ length: 51 }, (_, i) => row(900 - i, { kind: 'from_the_future' }));
    const { client } = fake({ data, error: null });
    const result = await new ActivityRepository(client).page(GYM);
    expect(result.ok && result.value?.rows).toEqual([]);
    expect(result.ok && result.value?.more).toBe(true);
    expect(result.ok && result.value?.next?.id).toBe(851);
  });
});

describe('ActivityRepository.page: hostile input is refused before any request', () => {
  const attempts: [string, Parameters<ActivityRepository['page']>][] = [
    ['a gym id that is not a uuid', ['x', {}]],
    ['an injection-like gym id', [`${GYM}' or 1=1 --`, {}]],
    ['an actor that is not a uuid', [GYM, { actor: 'abc' }]],
    ['an actor with a filter in it', [GYM, { actor: `${id(1)},kind.eq.plan_saved` }]],
    ['a target that is not a uuid', [GYM, { target: '1; drop table gym_activity' }]],
    ['an unknown kind', [GYM, { kinds: ['plan_saved', 'made_up' as ActivityKind] }]],
    ['a kind with a filter in it', [GYM, { kinds: ['plan_saved,gym_id.neq.x' as ActivityKind] }]],
    ['a "before" with a bad timestamp', [GYM, { before: { at: 'yesterday', id: 1 } }]],
    ['a "before" that tries to add a filter', [GYM, { before: { at: `${AT}),gym_id.neq.${GYM}`, id: 1 } }]],
    ['a "before" with a non-integer id', [GYM, { before: { at: AT, id: 1.5 } }]],
    ['a "before" with a negative id', [GYM, { before: { at: AT, id: -1 } }]],
    ['a "before" id that is not a number', [GYM, { before: { at: AT, id: '1) or (1=1' as unknown as number } }]],
    ['an invalid date', [GYM, { from: new Date('nope') }]],
  ];
  it.each(attempts)('%s', async (_label, args) => {
    const { client, requests } = fake({ data: [], error: null });
    const result = await new ActivityRepository(client).page(...args);
    expect(result.ok).toBe(false);
    expect(requests()).toBe(0);
  });
});

describe('ActivityRepository.page: errors', () => {
  it.each(['42P01', 'PGRST205', 'PGRST200'])('%s means the log is not there yet: null', async (code) => {
    const { client } = fake({ data: null, error: { code, message: 'relation "public.gym_activity" does not exist' } });
    expect(await new ActivityRepository(client).page(GYM)).toEqual({ ok: true, value: null });
  });

  it('other errors are failures, never the server text', async () => {
    const { client } = fake({ data: null, error: { code: '42501', message: 'permission denied for table gym_activity' } });
    expect(await new ActivityRepository(client).page(GYM)).toEqual({ ok: false, failure: { kind: 'forbidden' } });
  });
});

describe('toActivityRow', () => {
  it('parses a row', () => {
    expect(toActivityRow(row(7, { details: { days: 2 } }))).toMatchObject({ id: 7, actorId: id(1), actorRole: 'owner', kind: 'plan_saved', targetId: id(3), details: { days: 2 } });
  });

  it.each([
    ['an unknown kind', row(1, { kind: 'from_the_future' })],
    ['no id', row(1, { id: undefined })],
    ['a string id', row(1, { id: '5' })],
    ['a bad timestamp', row(1, { at: 'soon' })],
    ['a timestamp with a filter in it', row(1, { at: `${AT}),x` })],
    ['null', null],
    ['a string', 'row'],
  ])('skips %s', (_label, raw) => {
    expect(toActivityRow(raw)).toBeNull();
  });

  it('keeps a row whose ids are missing or bad, with null ids', () => {
    expect(toActivityRow(row(1, { actor_membership_id: null, target_membership_id: 'nope', actor_role: 'trainee' }))).toMatchObject({ actorId: null, targetId: null, actorRole: null });
  });
});

describe('parseDetails', () => {
  it('keeps the known keys with the right types', () => {
    expect(
      parseDetails({
        role: 'trainee', from: 'trainee', to: 'captain',
        can_edit_targets: true, can_edit_plan: false, can_build_own_plan: true,
        permissions: 2, all_trainees: false, trainees_added: 1, trainees_removed: 0, trainees: 3,
        days: 4, count: 2, template_id: id(9), exercise_id: 'flat_db_press', kind: 'recover',
        fields: ['name', 'brand_color'],
      }),
    ).toEqual({
      role: 'trainee', from: 'trainee', to: 'captain',
      canEditTargets: true, canEditPlan: false, canBuildOwnPlan: true,
      permissions: 2, allTrainees: false, traineesAdded: 1, traineesRemoved: 0, trainees: 3,
      days: 4, count: 2, templateId: id(9), exerciseId: 'flat_db_press', codeKind: 'recover',
      fields: ['name', 'brand_color'],
    });
  });

  it('drops unknown keys and wrong types', () => {
    expect(
      parseDetails({
        name: 'Ahmed', email: 'a@b.test', code: 'ABC234', days: '3', count: -1, permissions: 1.5,
        role: 'root', template_id: 'x', exercise_id: 'Not An Id', kind: 'other', fields: ['name', 'secret', 5, 'name'], all_trainees: 'yes',
      }),
    ).toEqual({ fields: ['name'] });
  });

  it.each([null, 'text', 5, [1, 2], undefined])('gives nothing for %j', (raw) => {
    expect(parseDetails(raw)).toEqual({});
  });
});
