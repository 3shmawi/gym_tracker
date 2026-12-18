/* eslint-disable @typescript-eslint/no-unsafe-return -- chain() is the fakes' loose query builder */
import { describe, expect, it } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import { GymsRepository, staffOf } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { chain, fakeDataClient } from './fakes';

const A = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';
const B = '1b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';

describe('GymsRepository', () => {
  it('returns [] when the user has no person row', async () => {
    const repo = new GymsRepository(fakeDataClient({ person: null, rows: [] }));
    expect(await repo.managedGyms('u1')).toEqual({ ok: true, value: [] });
  });
  it('drops deleted gyms, cleans names and sorts', async () => {
    const bidi = String.fromCharCode(0x202e);
    const rows = [
      { role: 'captain', gym: { id: B, name: `Zed${bidi} Gym`, brand_color: '#FFF<script>' } },
      { role: 'owner', gym: null },
      { role: 'owner', gym: { id: A, name: 'Alpha', brand_color: '#facc15' } },
      { role: 'member', gym: { id: A, name: 'Not a manager' } },
      { role: 'owner', gym: { id: 'not-a-uuid', name: 'Bad id' } },
    ];
    const repo = new GymsRepository(fakeDataClient({ person: { id: 'p1' }, rows, counts: 7 }));
    const result = await repo.managedGyms('u1');
    expect(result).toEqual({
      ok: true,
      value: [
        { id: A, name: 'Alpha', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, memberCount: 7, logoPath: null, historyAfterEnd: 'readable', brandColor: '#facc15', kind: 'gym' },
        { id: B, name: 'Zed Gym', role: 'captain', permissions: ALL_PERMISSIONS, allTrainees: true, memberCount: 7, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym' },
      ],
    });
  });

  it('reads a captain\'s permissions and scope, and gives an owner everything', async () => {
    const rows = [
      { role: 'captain', staff_permissions: ['members_plans', 'bogus', 'templates_exercises'], all_trainees: false, gym: { id: A, name: 'Alpha' } },
      { role: 'owner', staff_permissions: null, all_trainees: null, gym: { id: B, name: 'Beta' } },
    ];
    const result = await new GymsRepository(fakeDataClient({ person: { id: 'p1' }, rows })).managedGyms('u1');
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    const [alpha, beta] = result.value;
    // members_plans brings members_view with it; the unknown entry is dropped.
    expect([...(alpha?.permissions ?? [])].sort()).toEqual(['members_plans', 'members_view', 'templates_exercises']);
    expect(alpha?.allTrainees).toBe(false);
    expect(beta?.permissions).toBe(ALL_PERMISSIONS);
    expect(beta?.allTrainees).toBe(true);
  });

  it('asks for the new columns first, and falls back to the old select when the server lacks them (42703 / PGRST204)', async () => {
    for (const code of ['42703', 'PGRST204']) {
      const asked: string[] = [];
      const client = {
        from: (table: string) => {
          if (table === 'people') return chain({ data: { id: 'p1' }, error: null });
          return {
            select: (cols: string, o?: { head?: boolean }) => {
              if (o?.head) return chain({ count: 2, error: null });
              asked.push(cols);
              return chain(asked.length <= 2 ? { data: null, error: { code, message: 'no column' } } : { data: [{ role: 'captain', gym: { id: A, name: 'Alpha' } }], error: null });
            },
          };
        },
      } as unknown as SupabaseClient;
      const result = await new GymsRepository(client).managedGyms('u1');
      expect(asked[0]).toContain('staff_permissions, all_trainees');
      expect(asked[0]).toContain('kind');
      expect(asked[1]).toContain('staff_permissions');
      expect(asked[1]).not.toContain('kind');
      expect(asked[2]).not.toContain('staff_permissions');
      expect(result.ok && result.value[0]?.permissions).toBe(ALL_PERMISSIONS);
      expect(result.ok && result.value[0]?.allTrainees).toBe(true);
    }
  });

  it('keeps a captain\'s permissions when only the kind column is missing (server before migration 0054)', async () => {
    const asked: string[] = [];
    const client = {
      from: (table: string) => {
        if (table === 'people') return chain({ data: { id: 'p1' }, error: null });
        return {
          select: (cols: string, o?: { head?: boolean }) => {
            if (o?.head) return chain({ count: 2, error: null });
            asked.push(cols);
            return chain(asked.length === 1 ? { data: null, error: { code: '42703', message: 'no column' } } : { data: [{ role: 'captain', staff_permissions: ['members_view'], all_trainees: false, gym: { id: A, name: 'Alpha' } }], error: null });
          },
        };
      },
    } as unknown as SupabaseClient;
    const result = await new GymsRepository(client).managedGyms('u1');
    expect(result.ok && [...(result.value[0]?.permissions ?? [])]).toEqual(['members_view']);
    expect(result.ok && result.value[0]?.kind).toBe('gym');
  });

  it('reads the kind: only "coach" is a coaching space; missing, null or anything else is a gym', async () => {
    const C = '2b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';
    const D = '3b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';
    const rows = [
      { role: 'owner', gym: { id: A, name: 'A', kind: 'coach' } },
      { role: 'owner', gym: { id: B, name: 'B', kind: 'Coach' } },
      { role: 'owner', gym: { id: C, name: 'C', kind: null } },
      { role: 'owner', gym: { id: D, name: 'D' } },
    ];
    const result = await new GymsRepository(fakeDataClient({ person: { id: 'p1' }, rows })).managedGyms('u1');
    expect(result.ok && result.value.map((g) => [g.name, g.kind])).toEqual([['A', 'coach'], ['B', 'gym'], ['C', 'gym'], ['D', 'gym']]);
  });

  it('does not hide other errors behind the fallback', async () => {
    const client = {
      from: (table: string) =>
        table === 'people' ? chain({ data: { id: 'p1' }, error: null }) : { select: () => chain({ data: null, error: { code: '42501', message: 'denied' } }) },
    } as unknown as SupabaseClient;
    const result = await new GymsRepository(client).managedGyms('u1');
    expect(result.ok).toBe(false);
  });

  it('a column that is there but is not a list grants nothing', () => {
    expect([...staffOf('captain', { staff_permissions: 'members_view', all_trainees: true }).permissions]).toEqual([]);
    expect(staffOf('captain', { staff_permissions: null, all_trainees: null })).toEqual({ permissions: new Set(), allTrainees: false });
    expect(staffOf('captain', {}).permissions).toBe(ALL_PERMISSIONS);
  });
});
