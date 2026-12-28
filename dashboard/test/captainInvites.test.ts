import { describe, expect, it } from 'vitest';
import { ALL_PERMISSIONS, PLANS_AND_EXERCISES } from '../src/gyms/permissions';
import { toFailure } from '../src/core/failure';
import { CaptainInvitesRepository, toCaptainInvite, toMyCaptainInvite } from '../src/members/captainInvites';
import { fakeMembersClient, type MembersFakeOptions } from './fakes';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;

function repo(onRpc: MembersFakeOptions['onRpc']) {
  const { client, calls } = fakeMembersClient(onRpc ? { onRpc } : {});
  return { repo: new CaptainInvitesRepository(client), calls };
}
const rpcCalls = (calls: ReturnType<typeof fakeMembersClient>['calls']) => calls.filter((c) => c.kind === 'rpc');

describe('CaptainInvitesRepository.invite', () => {
  it('sends the cleaned name, the lower-cased email, the permissions in the server order and the scope', async () => {
    const { repo: r, calls } = repo(() => ({ data: id(7), error: null }));
    const result = await r.invite(GYM, '  Karim   Adel ', ' Karim@Example.COM ', new Set(['members_manage', 'members_view', 'templates_exercises']), false, [id(3), id(3), id(4)]);
    expect(result).toEqual({ ok: true, value: id(7) });
    expect(rpcCalls(calls)).toEqual([
      {
        kind: 'rpc',
        name: 'invite_captain',
        payload: {
          p_gym: GYM,
          p_name: 'Karim Adel',
          p_email: 'karim@example.com',
          p_permissions: ['templates_exercises', 'members_view', 'members_manage'],
          p_all_trainees: false,
          p_trainees: [id(3), id(4)],
        },
      },
    ]);
  });

  it('sends no trainees when the captain sees everyone', async () => {
    const { repo: r, calls } = repo(() => ({ data: id(7), error: null }));
    await r.invite(GYM, 'Karim', 'k@example.com', PLANS_AND_EXERCISES, true, [id(3)]);
    expect((rpcCalls(calls)[0]?.payload as Record<string, unknown>).p_trainees).toEqual([]);
    expect((rpcCalls(calls)[0]?.payload as Record<string, unknown>).p_all_trainees).toBe(true);
  });

  it.each([
    ['empty', ''],
    ['no @', 'karim.example.com'],
    ['no dot', 'karim@example'],
    ['two @', 'a@@b.com'],
    ['a space', 'ka rim@example.com'],
    ['a newline', 'a@b.com\nbcc:x@y.com'],
    ['too long', `${'a'.repeat(250)}@b.com`],
    ['a control character', 'a\u0001@b.com'],
    ['a bidi override', 'a\u202e@b.com'],
  ])('refuses an email that is %s without asking the server', async (_label, email) => {
    const { repo: r, calls } = repo(undefined);
    expect(await r.invite(GYM, 'Karim', email, ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind: 'invalid_email' } });
    expect(rpcCalls(calls)).toHaveLength(0);
  });

  it.each([
    ['empty', ''],
    ['blank', '   '],
    ['41 characters', 'n'.repeat(41)],
    ['only hidden characters', '\u200b\u202e'],
  ])('refuses a name that is %s', async (_label, name) => {
    const { repo: r, calls } = repo(undefined);
    expect(await r.invite(GYM, name, 'k@example.com', ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(rpcCalls(calls)).toHaveLength(0);
  });

  it('accepts a 40 character name', async () => {
    const { repo: r } = repo(() => ({ data: id(7), error: null }));
    expect((await r.invite(GYM, 'n'.repeat(40), 'k@example.com', ALL_PERMISSIONS, true, [])).ok).toBe(true);
  });

  it('passes an injection-like name as a plain argument (never as SQL)', async () => {
    const { repo: r, calls } = repo(() => ({ data: id(7), error: null }));
    await r.invite(GYM, "'); drop table x;--", 'k@example.com', ALL_PERMISSIONS, true, []);
    expect((rpcCalls(calls)[0]?.payload as Record<string, unknown>).p_name).toBe("'); drop table x;--");
  });

  it('refuses an email that tries to inject through the local part', async () => {
    const { repo: r, calls } = repo(undefined);
    const result = await r.invite(GYM, 'Karim', "x'); drop table y;--@example.com", ALL_PERMISSIONS, true, []);
    // A space makes it an invalid email; without one it is still only an argument.
    expect(result.ok).toBe(false);
    expect(rpcCalls(calls)).toHaveLength(0);
  });

  it('refuses ids that are not uuids', async () => {
    const { repo: r, calls } = repo(undefined);
    expect(await r.invite('not-a-uuid', 'Karim', 'k@example.com', ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(await r.invite(GYM, 'Karim', 'k@example.com', ALL_PERMISSIONS, false, ["x'; --"])).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(rpcCalls(calls)).toHaveLength(0);
  });

  it('fails when the server answers something that is not an id', async () => {
    const { repo: r } = repo(() => ({ data: 'nope', error: null }));
    const result = await r.invite(GYM, 'Karim', 'k@example.com', ALL_PERMISSIONS, true, []);
    expect(result.ok).toBe(false);
  });

  it.each([
    ['invalid_email', '22023', 'invalid_email'],
    ['already_invited', '23505', 'already_invited'],
    ['already_member', '23505', 'already_member'],
    ['too_many_pending_invites', '23514', 'too_many_pending_invites'],
    ['invite_rate_limited', '23514', 'invite_rate_limited'],
  ])('maps the server reason %s to its own failure kind', async (message, code, kind) => {
    const { repo: r } = repo(() => ({ data: null, error: { code, message } }));
    expect(await r.invite(GYM, 'Karim', 'k@example.com', ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind } });
  });

  it('maps forbidden and invalid permissions the usual way', async () => {
    const forbidden = repo(() => ({ data: null, error: { code: '42501', message: 'forbidden' } }));
    expect(await forbidden.repo.invite(GYM, 'Karim', 'k@example.com', ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind: 'forbidden', reason: 'forbidden' } });
    const invalid = repo(() => ({ data: null, error: { code: '22023', message: 'invalid_permissions' } }));
    expect(await invalid.repo.invite(GYM, 'Karim', 'k@example.com', ALL_PERMISSIONS, true, [])).toEqual({ ok: false, failure: { kind: 'invalid', reason: 'invalid_permissions' } });
  });

  it('does not turn free server text into a kind', () => {
    expect(toFailure({ code: '22023', message: 'invalid_email but with a trailing sentence' }, true)).toEqual({ kind: 'invalid' });
    expect(toFailure({ code: '42501', message: 'invite_expired' }, true).kind).toBe('forbidden');
  });
});

describe('CaptainInvitesRepository.list', () => {
  const row = (n: number, over: Record<string, unknown> = {}) => ({ membership_id: id(n), email: `c${n}@example.com`, sent_at: '2026-12-01T10:00:00Z', expires_at: '2026-12-08T10:00:00Z', ...over });

  it('asks for the gym and parses the rows', async () => {
    const { repo: r, calls } = repo(() => ({ data: [row(1), row(2)], error: null }));
    const result = await r.list(GYM);
    expect(rpcCalls(calls)[0]).toMatchObject({ name: 'captain_invites', payload: { p_gym: GYM } });
    expect(result.ok && result.value?.map((i) => [i.membershipId, i.email, i.expiresAt.toISOString()])).toEqual([
      [id(1), 'c1@example.com', '2026-12-08T10:00:00.000Z'],
      [id(2), 'c2@example.com', '2026-12-08T10:00:00.000Z'],
    ]);
  });

  it('drops rows that do not parse', async () => {
    const bad = [row(1, { membership_id: 'nope' }), row(2, { email: 42 }), row(3, { sent_at: 'yesterday' }), row(4, { expires_at: null }), null, 'x', row(5)];
    const { repo: r } = repo(() => ({ data: bad, error: null }));
    const result = await r.list(GYM);
    expect(result.ok && result.value?.map((i) => i.membershipId)).toEqual([id(5)]);
  });

  it('treats a non-array answer as no invites', async () => {
    const { repo: r } = repo(() => ({ data: { oops: true }, error: null }));
    const result = await r.list(GYM);
    expect(result).toEqual({ ok: true, value: [] });
  });

  it('answers null when the function is not deployed (PGRST202 and 42883)', async () => {
    for (const code of ['PGRST202', '42883']) {
      const { repo: r } = repo(() => ({ data: null, error: { code, message: 'missing' } }));
      expect(await r.list(GYM)).toEqual({ ok: true, value: null });
    }
  });

  it('fails for another error, and for a bad gym id without asking', async () => {
    const { repo: r } = repo(() => ({ data: null, error: { code: '42501', message: 'forbidden' } }));
    expect((await r.list(GYM)).ok).toBe(false);
    const none = repo(undefined);
    expect(await none.repo.list('x')).toEqual({ ok: false, failure: { kind: 'not_found' } });
    expect(rpcCalls(none.calls)).toHaveLength(0);
  });
});

describe('CaptainInvitesRepository.resend and revoke', () => {
  it('resend returns the new expiry', async () => {
    const { repo: r, calls } = repo(() => ({ data: '2026-12-13T10:00:00+00:00', error: null }));
    const result = await r.resend(id(1));
    expect(rpcCalls(calls)[0]).toMatchObject({ name: 'resend_captain_invite', payload: { p_membership: id(1) } });
    expect(result.ok && result.value.toISOString()).toBe('2026-12-13T10:00:00.000Z');
  });

  it('resend fails when the answer is not a date, and maps the rate limit', async () => {
    expect((await repo(() => ({ data: 'soon', error: null })).repo.resend(id(1))).ok).toBe(false);
    const limited = repo(() => ({ data: null, error: { code: '23514', message: 'invite_rate_limited' } }));
    expect(await limited.repo.resend(id(1))).toEqual({ ok: false, failure: { kind: 'invite_rate_limited' } });
  });

  it('revoke calls the RPC', async () => {
    const { repo: r, calls } = repo(() => ({ data: null, error: null }));
    expect(await r.revoke(id(1))).toEqual({ ok: true, value: undefined });
    expect(rpcCalls(calls)[0]).toMatchObject({ name: 'revoke_captain_invite', payload: { p_membership: id(1) } });
  });

  it('refuses ids that are not uuids without asking', async () => {
    const { repo: r, calls } = repo(undefined);
    expect(await r.resend("x'; --")).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(await r.revoke('')).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(await r.answer('nope', true)).toEqual({ ok: false, failure: { kind: 'invalid' } });
    expect(rpcCalls(calls)).toHaveLength(0);
  });
});

describe('CaptainInvitesRepository.mine and answer', () => {
  const row = (n: number, over: Record<string, unknown> = {}) => ({ membership_id: id(n), gym_id: GYM, gym_name: `Gym ${n}`, inviter_name: 'Mohamed', expires_at: '2026-12-08T10:00:00Z', ...over });

  it('parses the invites', async () => {
    const { repo: r, calls } = repo(() => ({ data: [row(1), row(2, { inviter_name: null })], error: null }));
    const result = await r.mine();
    expect(rpcCalls(calls)[0]).toMatchObject({ name: 'my_captain_invites' });
    expect(result.ok && result.value.map((i) => [i.gymName, i.inviterName])).toEqual([['Gym 1', 'Mohamed'], ['Gym 2', null]]);
  });

  it('reads the kind: coach is a coaching invite; missing, null or anything else is a captain invite', async () => {
    const data = [row(1, { kind: 'coach' }), row(2, { kind: 'captain' }), row(3), row(4, { kind: null }), row(5, { kind: 'Coach' }), row(6, { kind: 7 })];
    const result = await repo(() => ({ data, error: null })).repo.mine();
    expect(result.ok && result.value.map((i) => i.kind)).toEqual(['coach', 'captain', 'captain', 'captain', 'captain', 'captain']);
  });

  it('cleans names and drops rows that do not parse', async () => {
    const data = [row(1, { gym_name: 'Power\u202e Gym' }), row(2, { gym_id: 'x' }), row(3, { gym_name: '' }), row(4, { expires_at: 'x' }), row(5, { membership_id: 5 })];
    const result = await repo(() => ({ data, error: null })).repo.mine();
    expect(result.ok && result.value.map((i) => i.gymName)).toEqual(['Power Gym']);
  });

  it('has none when the function is missing, and fails on other errors', async () => {
    expect(await repo(() => ({ data: null, error: { code: 'PGRST202', message: 'x' } })).repo.mine()).toEqual({ ok: true, value: [] });
    expect((await repo(() => ({ data: null, error: { code: 'PGRST301', message: 'x' } })).repo.mine()).ok).toBe(false);
  });

  it('answer sends the id and the choice', async () => {
    const { repo: r, calls } = repo(() => ({ data: null, error: null }));
    expect(await r.answer(id(1), true)).toEqual({ ok: true, value: undefined });
    expect(await r.answer(id(2), false)).toEqual({ ok: true, value: undefined });
    expect(rpcCalls(calls).map((c) => [c.name, c.payload])).toEqual([
      ['answer_captain_invite', { p_membership: id(1), p_accept: true }],
      ['answer_captain_invite', { p_membership: id(2), p_accept: false }],
    ]);
  });

  it.each([
    ['invite_expired', '22023'],
    ['invite_not_found', '22023'],
    ['already_member', '23505'],
  ])('answer maps %s', async (message, code) => {
    const { repo: r } = repo(() => ({ data: null, error: { code, message } }));
    expect(await r.answer(id(1), true)).toEqual({ ok: false, failure: { kind: message } });
  });
});

describe('row parsers', () => {
  it('toCaptainInvite and toMyCaptainInvite never throw on junk', () => {
    for (const junk of [null, undefined, 1, 'x', [], {}, { membership_id: {} }]) {
      expect(toCaptainInvite(junk)).toBeNull();
      expect(toMyCaptainInvite(junk)).toBeNull();
    }
  });
});

describe('owner invites (migration 0077)', () => {
  const row = { membership_id: id(1), gym_id: GYM, gym_name: 'Lean Studio', inviter_name: null, expires_at: '2030-01-01T00:00:00Z' };

  it('reads the kind and the terms; a captain has none, an older server neither', () => {
    expect(toMyCaptainInvite({ ...row, kind: 'owner', terms: '2030-01-01' })).toMatchObject({ kind: 'owner', terms: '2030-01-01' });
    expect(toMyCaptainInvite({ ...row, kind: 'coach' })).toMatchObject({ kind: 'coach', terms: null });
    expect(toMyCaptainInvite({ ...row, kind: 'captain', terms: '2030-01-01' })).toMatchObject({ kind: 'captain', terms: null });
    for (const terms of [null, '', 4, {}]) expect(toMyCaptainInvite({ ...row, kind: 'owner', terms })?.terms).toBeNull();
  });

  it('accepts with the terms through answer_owner_invite; declines and the rest as before', async () => {
    const { repo: r, calls } = repo(() => ({ data: null, error: null }));
    await r.answer(id(1), true, '2030-01-01');
    await r.answer(id(2), false, '2030-01-01');
    await r.answer(id(3), true);
    expect(rpcCalls(calls).map((c) => c.kind === 'rpc' && [c.name, c.payload])).toMatchObject([
      ['answer_owner_invite', { p_membership: id(1), p_terms: '2030-01-01' }],
      ['answer_captain_invite', { p_membership: id(2), p_accept: false }],
      ['answer_captain_invite', { p_membership: id(3), p_accept: true }],
    ]);
  });
});
