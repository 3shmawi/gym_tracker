-- Announcements: 5 a day instead of 2, and a test send for the owner's own phone
-- (docs/designs/gym_announcements.md A3 and Q1, docs/features/announcements.md).
--
--   * public.gym_announce is re-created with its 0044 body; the only change is
--     the window query: the fifth newest announcement of the last 24 hours
--     (was the second) says when the owner can send again. Its grants stay.
--   * public.announce_test_sends: one row per test send, so a test send can be
--     throttled (10 an hour per person). It is not an announcement: it creates
--     no gym_announcements row and does not count toward the daily limit.
--     RLS on, no policies, no privileges for anon and authenticated.
--   * public.announce_test_tokens(p_user, p_gym_id): called by the Edge Function
--     `notify_members` with the service role only. For an active owner of the
--     gym it returns the owner's own push tokens (and records the send).

-- {ok:true, id, recipients, created_at}
-- | {ok:false, error:'invalid_text', field:'title'|'body'} | {ok:false, error:'invalid_audience'}
-- | {ok:false, error:'no_recipients'} | {ok:false, error:'too_many', retry_at}
-- | {ok:false, error:'too_many_recipients'}
-- Not the owner, no permanent session, a missing or deleted gym: 42501.
create or replace function public.gym_announce(p_gym_id uuid, p_title text, p_body text, p_audience text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_title text;
  v_body text;
  v_ids uuid[];
  v_id uuid;
  v_at timestamptz;
  v_retry timestamptz;
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_audience is null or p_audience not in ('all', 'running', 'ended') then
    return jsonb_build_object('ok', false, 'error', 'invalid_audience');
  end if;
  v_title := private.announce_clean(p_title, true);
  if v_title is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_text', 'field', 'title');
  end if;
  v_body := private.announce_clean(p_body, false);
  if v_body is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_text', 'field', 'body');
  end if;

  perform private.lock_gym(p_gym_id);

  -- 5 in a rolling 24 hours: the fifth newest of the window says when the
  -- window holds one again.
  select a.created_at + interval '24 hours' into v_retry
    from public.gym_announcements a
   where a.gym_id = p_gym_id and a.created_at > now() - interval '24 hours'
   order by a.created_at desc, a.id desc
   offset 4 limit 1;
  if v_retry is not null then
    return jsonb_build_object('ok', false, 'error', 'too_many', 'retry_at', v_retry);
  end if;

  -- A safety cap, also what keeps the per-customer summaries bounded.
  if (select count(*) from public.memberships m
       where m.gym_id = p_gym_id and m.role = 'trainee' and m.status = 'active') > 5000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_recipients');
  end if;
  v_ids := array(select private.announce_members(p_gym_id, p_audience));
  if coalesce(cardinality(v_ids), 0) = 0 then
    return jsonb_build_object('ok', false, 'error', 'no_recipients');
  end if;

  insert into public.gym_announcements (gym_id, author_id, title, body, audience, recipients)
  values (p_gym_id, private.current_person_id(), v_title, v_body, p_audience, cardinality(v_ids))
  returning id, created_at into v_id, v_at;
  insert into public.announcement_recipients (announcement_id, membership_id)
  select v_id, x from unnest(v_ids) as x;
  return jsonb_build_object('ok', true, 'id', v_id, 'recipients', cardinality(v_ids), 'created_at', v_at);
end;
$$;


-- ---------------------------------------------------------------------------
-- Test sends
-- ---------------------------------------------------------------------------

create table public.announce_test_sends (
  id bigint generated always as identity primary key,
  person_id uuid not null references public.people (id) on delete cascade,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now()
);
create index announce_test_sends_person_idx on public.announce_test_sends (person_id, at);

alter table public.announce_test_sends enable row level security;
revoke all on table public.announce_test_sends from anon, authenticated;

-- {result:'ok', tokens:[{token, platform}], lang, gym_name}
-- | {result:'forbidden'}   the user is not an active owner of a live gym
-- | {result:'throttled', retry_at}   more than 10 test sends in the last hour
-- | {result:'no_devices'}  the owner has no push token
-- `lang` is the language of the newest token. Only the service role can run it.
create function public.announce_test_tokens(p_user uuid, p_gym_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid;
  v_tokens jsonb;
  v_lang text;
  v_name text;
  v_retry timestamptz;
begin
  if p_user is null or p_gym_id is null then
    return jsonb_build_object('result', 'forbidden');
  end if;
  select p.id into v_person from public.people p where p.auth_user_id = p_user;
  if v_person is null
     or not exists (select 1 from auth.users u where u.id = p_user and not coalesce(u.is_anonymous, false))
     or not exists (
       select 1
         from public.memberships m
         join public.gyms g on g.id = m.gym_id and g.deleted_at is null
        where m.gym_id = p_gym_id and m.person_id = v_person
          and m.role = 'owner' and m.status = 'active') then
    return jsonb_build_object('result', 'forbidden');
  end if;
  select g.name into v_name from public.gyms g where g.id = p_gym_id;

  delete from public.announce_test_sends where at < now() - interval '1 day';

  -- More than 10 in the last hour: the tenth newest says when there is room again.
  select s.at + interval '1 hour' into v_retry
    from public.announce_test_sends s
   where s.person_id = v_person and s.at > now() - interval '1 hour'
   order by s.at desc, s.id desc
   offset 9 limit 1;
  if v_retry is not null then
    return jsonb_build_object('result', 'throttled', 'retry_at', v_retry);
  end if;

  select jsonb_agg(jsonb_build_object('token', t.token, 'platform', t.platform) order by t.updated_at desc, t.id),
         (array_agg(t.lang order by t.updated_at desc, t.id))[1]
    into v_tokens, v_lang
    from public.push_tokens t
   where t.person_id = v_person;
  if v_tokens is null then
    return jsonb_build_object('result', 'no_devices');
  end if;

  insert into public.announce_test_sends (person_id, gym_id) values (v_person, p_gym_id);
  return jsonb_build_object('result', 'ok', 'tokens', v_tokens, 'lang', v_lang, 'gym_name', v_name);
end;
$$;

revoke all on function public.announce_test_tokens(uuid, uuid) from public, anon, authenticated;
grant execute on function public.announce_test_tokens(uuid, uuid) to service_role;
