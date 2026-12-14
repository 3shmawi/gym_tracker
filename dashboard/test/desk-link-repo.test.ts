import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { MembersRepository } from '../src/members/members';

const M = 'a0000000-0000-4000-8000-000000000003';
const C = 'a0000000-0000-4000-8000-000000000900';
const GYM = 'b0000000-0000-4000-8000-000000000001';

function client(result: { data: unknown; error: unknown }) {
  const calls: string[][] = [];
  const chain: Record<string, unknown> = {};
  for (const name of ['select', 'eq', 'is', 'limit']) chain[name] = (...args: string[]) => { calls.push([name, ...args.map(String)]); return chain; };
  chain.overrideTypes = () => Promise.resolve(result);
  const rpc = vi.fn(() => Promise.resolve({ data: true, error: null }));
  return { repo: new MembersRepository({ from: () => chain, rpc } as unknown as SupabaseClient), calls, rpc };
}

describe('desk card link', () => {
  it('reads the active link of a membership', async () => {
    const { repo, calls } = client({ data: [{ customer_id: C, linked_at: '2026-12-01T10:00:00+00:00' }], error: null });
    const out = await repo.deskLink(M);
    expect(out).toEqual({ ok: true, value: { customerId: C, linkedAt: new Date('2026-12-01T10:00:00Z') } });
    expect(calls).toContainEqual(['eq', 'membership_id', M]);
    expect(calls).toContainEqual(['is', 'unlinked_at', 'null']);
  });

  it('no row, a server without the table, or a hostile row is "no link"', async () => {
    expect(await client({ data: [], error: null }).repo.deskLink(M)).toEqual({ ok: true, value: null });
    expect(await client({ data: null, error: { code: '42P01', message: 'relation does not exist' } }).repo.deskLink(M)).toEqual({ ok: true, value: null });
    expect(await client({ data: [{ customer_id: "x'; drop", linked_at: 'nope' }], error: null }).repo.deskLink(M)).toEqual({ ok: true, value: null });
  });

  it('refuses a malformed id without asking', async () => {
    const { repo, rpc } = client({ data: [], error: null });
    expect((await repo.deskLink("x'; --")).ok).toBe(false);
    expect((await repo.unlinkDeskCard(GYM, "x'; --")).ok).toBe(false);
    expect((await repo.unlinkDeskCard('', C)).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('unlink calls the RPC with the gym and the customer', async () => {
    const { repo, rpc } = client({ data: [], error: null });
    expect((await repo.unlinkDeskCard(GYM, C)).ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('unlink_gym_card', { p_gym_id: GYM, p_customer_id: C });
  });
});
