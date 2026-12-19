-- Online coaching C1d: the "Coach <name> accepted you" push (type coach_joined;
-- docs/designs/online_coaching.md 6.1). Same queue shape as the member request
-- push (0048 member_request_claim / member_request_result), kept on the join
-- request row. The columns are server-only: coach_join_requests has no grant for
-- anon or authenticated (0054), so clients can neither read nor write them.
-- The push carries the coach space name and a fixed sentence: no person data.

alter table public.coach_join_requests
  add column notify_pending boolean not null default false,
  add column notify_claimed_at timestamptz;

-- coach_join_request_decide: 0054 unchanged, except that an accept queues the push.
create or replace function public.coach_join_request_decide(p_request uuid, p_accept boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_r public.coach_join_requests;
  v_coach uuid := private.current_person_id();
  v_max int;
  v_m public.memberships;
  v_id uuid;
  v_has_row boolean;
begin
  if p_accept is null then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select r.gym_id into v_gym from public.coach_join_requests r where r.id = p_request;
  if v_gym is null or not private.i_own_coach(v_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform private.lock_gym(v_gym);
  perform private.expire_coach_requests(v_gym);
  select * into v_r from public.coach_join_requests where id = p_request for update;
  if v_r.status <> 'pending' then
    return jsonb_build_object('ok', false, 'error', 'already_decided');
  end if;

  if not p_accept then
    update public.coach_join_requests
       set status = 'declined', decided_at = now()
     where id = v_r.id;
    perform private.log_activity(v_gym, 'client_request_declined', null, '{}'::jsonb);
    return jsonb_build_object('ok', true);
  end if;

  select cs.max_clients into v_max from public.coach_spaces cs where cs.gym_id = v_gym;
  if (select count(*) from public.memberships m
       where m.gym_id = v_gym and m.role = 'trainee' and m.status = 'active')
     >= coalesce(v_max, 30) then
    return jsonb_build_object('ok', false, 'error', 'client_limit');
  end if;

  select * into v_m from public.memberships
   where gym_id = v_gym and person_id = v_r.person_id for update;
  v_has_row := found;
  if v_has_row and v_m.status = 'active' then
    update public.coach_join_requests
       set status = 'cancelled', decided_at = now()
     where id = v_r.id;
    return jsonb_build_object('ok', false, 'error', 'already_member');
  end if;
  if v_has_row and v_m.role <> 'trainee' then
    return jsonb_build_object('ok', false, 'error', 'already_member');
  end if;

  perform set_config('azm.activity_suppress', 'on', true);
  if v_has_row then
    -- Came back: the same row, a new stay, everything back to the defaults.
    update public.memberships
       set status = 'active', joined_at = now(), ended_at = null, ended_by = null,
           display_name = v_r.display_name, share_solo_since = null, contact_phone = null,
           can_edit_targets = true, can_edit_plan = false, can_build_own_plan = false
     where id = v_m.id;
    v_id := v_m.id;
  else
    insert into public.memberships (
      gym_id, person_id, display_name, role, status,
      can_edit_targets, can_edit_plan, can_build_own_plan, created_by, joined_at
    ) values (
      v_gym, v_r.person_id, v_r.display_name, 'trainee', 'active',
      true, false, false, v_coach, now()
    ) returning id into v_id;
  end if;
  update public.coach_join_requests
     set status = 'accepted', decided_at = now(), membership_id = v_id,
         notify_pending = true, notify_claimed_at = null
   where id = v_r.id;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_gym, 'client_request_accepted', v_id, '{}'::jsonb);
  return jsonb_build_object('ok', true, 'membership_id', v_id);
end;
$$;

-- The sender claims what is waiting (a claim is held for 10 minutes). A row
-- decided more than a day ago, or not accepted, leaves the queue unsent. The
-- tokens are the client's own, only while they are an active trainee of the space.
create function public.coach_join_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  coach_name text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.coach_join_requests q
     set notify_pending = false
   where q.notify_pending
     and (q.decided_at is null or q.decided_at < now() - interval '1 day' or q.status <> 'accepted');

  with claimed as (
    update public.coach_join_requests q
       set notify_claimed_at = now()
     where q.id in (
       select x.id from public.coach_join_requests x
         join public.gyms g on g.id = x.gym_id and g.deleted_at is null and g.kind = 'coach'
        where x.notify_pending
          and (x.notify_claimed_at is null or x.notify_claimed_at < now() - interval '10 minutes')
        order by x.decided_at, x.id
        limit greatest(1, least(coalesce(p_limit, 20), 100))
        for update of x skip locked)
    returning q.id, q.gym_id, q.person_id
  )
  select c.id, c.gym_id, g.name,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.push_tokens t
             join public.memberships m
               on m.person_id = t.person_id and m.gym_id = c.gym_id
              and m.role = 'trainee' and m.status = 'active'
            where t.person_id = c.person_id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;

-- The sender is done with one request: it leaves the queue, and the tokens FCM
-- says are dead are removed.
create function public.coach_join_result(p_id uuid, p_dead_tokens text[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.coach_join_requests q
     set notify_pending = false
   where q.id = p_id;
  delete from public.push_tokens t
   where t.token = any (coalesce(p_dead_tokens, '{}'::text[]));
$$;

revoke all on function public.coach_join_claim(int), public.coach_join_result(uuid, text[])
  from public, anon, authenticated;
grant execute on function public.coach_join_claim(int), public.coach_join_result(uuid, text[])
  to service_role;
