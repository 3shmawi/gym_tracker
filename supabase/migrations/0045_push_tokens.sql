-- Azm W8b: push notifications for gym news on Android
-- (docs/designs/gym_announcements.md, §5 A9-A10 and §6.4).
--
-- A member who turns on "Get gym news as notifications" in the app registers the
-- phone's Firebase Cloud Messaging registration id (the Firebase Installation ID
-- that HTTP v1 accepts as `message.token`). It is stored here, per person, and
-- the Edge Function `notify_members` sends each new announcement to the tokens of
-- its recipients.
--
-- Personal data: a token identifies one phone of one person. It is kept only
-- while the person has notifications on, and goes when they turn them off, sign
-- out, delete the account (cascade), FCM says it is gone (UNREGISTERED), or it is
-- not refreshed for 60 days (private.desk_purge).
--
-- Rules of this file
--   * push_tokens has RLS on and no policies; anon and authenticated have no
--     privileges on it. The caller's side is two definer RPCs (push_token_save,
--     push_token_delete, search_path = ''); the sender's side (announce_claim,
--     announce_result) is for the service role only.
--   * A token belongs to one person: saving it on a shared phone removes it from
--     the person who had it before. At most 5 tokens per person (the oldest go).
--   * announce_claim takes each announcement once (push_claimed_at, for update
--     skip locked) and never one older than an hour.
--   * private.desk_purge() is re-created with its 0044 body plus the 60-day
--     token purge, and announce_reach gains `with_push`.

-- ---------------------------------------------------------------------------
-- 1. The table
-- ---------------------------------------------------------------------------

create table public.push_tokens (
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references public.people (id) on delete cascade,
  platform text not null check (platform in ('android', 'ios')),
  token text not null unique check (
    char_length(token) between 10 and 4096 and token ~ '^[A-Za-z0-9_:.-]+$'),
  lang text not null check (lang in ('en', 'ar')),
  updated_at timestamptz not null default now()
);
create index push_tokens_person_idx on public.push_tokens (person_id);

alter table public.push_tokens enable row level security;
revoke all on table public.push_tokens from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. The caller's RPCs (any signed-in person, guests too)
-- ---------------------------------------------------------------------------

-- {ok:true} | {ok:false, error:'invalid'}. Not signed in: 42501.
create function public.push_token_save(p_token text, p_platform text, p_lang text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  if auth.uid() is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_person := private.current_person_id();
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_token is null or char_length(p_token) not between 10 and 4096
     or p_token !~ '^[A-Za-z0-9_:.-]+$'
     or p_platform is null or p_platform not in ('android', 'ios')
     or p_lang is null or p_lang not in ('en', 'ar') then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;

  -- A shared phone: the token now belongs to this person only.
  delete from public.push_tokens t
   where t.token = p_token and t.person_id <> v_person;

  insert into public.push_tokens (person_id, platform, token, lang, updated_at)
  values (v_person, p_platform, p_token, p_lang, clock_timestamp())
  on conflict (token)
  do update set platform = excluded.platform, lang = excluded.lang,
                updated_at = clock_timestamp();

  -- At most 5 phones per person: the oldest go.
  delete from public.push_tokens t
   where t.person_id = v_person
     and t.id not in (
       select k.id from public.push_tokens k
        where k.person_id = v_person
        order by k.updated_at desc, k.id
        limit 5);
  return jsonb_build_object('ok', true);
end;
$$;

-- {ok:true}. Removes the caller's own row with this token (nothing else).
create function public.push_token_delete(p_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  if auth.uid() is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_person := private.current_person_id();
  if v_person is not null and p_token is not null then
    delete from public.push_tokens t
     where t.token = p_token and t.person_id = v_person;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The sender's RPCs (service role only: notify_members, desk_api)
-- ---------------------------------------------------------------------------

-- Claims the announcements nobody has sent yet (not older than an hour, gym not
-- deleted) and answers one row per announcement with the tokens of its
-- recipients who are still active trainees. Each announcement is claimed once.
create function public.announce_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  gym_name text,
  title text,
  body text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  with claimed as (
    update public.gym_announcements a
       set push_claimed_at = now()
     where a.id in (
       select x.id from public.gym_announcements x
         join public.gyms g on g.id = x.gym_id and g.deleted_at is null
        where x.push_claimed_at is null
          and x.created_at > now() - interval '1 hour'
        order by x.created_at, x.id
        limit greatest(1, least(coalesce(p_limit, 20), 100))
        for update of x skip locked)
    returning a.id, a.gym_id, a.title, a.body
  )
  select c.id, c.gym_id, g.name, c.title, c.body,
         coalesce((
           select jsonb_agg(jsonb_build_object('token', t.token, 'lang', t.lang)
                            order by t.updated_at desc, t.id)
             from public.announcement_recipients r
             join public.memberships m
               on m.id = r.membership_id and m.role = 'trainee' and m.status = 'active'
              and m.person_id is not null
             join public.push_tokens t on t.person_id = m.person_id
            where r.announcement_id = c.id), '[]'::jsonb)
    from claimed c
    join public.gyms g on g.id = c.gym_id
   order by c.id
$$;

-- Records the counts of one announcement and removes the tokens FCM says are dead.
create function public.announce_result(p_id uuid, p_sent int, p_failed int, p_dead_tokens text[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.gym_announcements a
     set push_sent = greatest(coalesce(p_sent, 0), 0),
         push_failed = greatest(coalesce(p_failed, 0), 0)
   where a.id = p_id;
  delete from public.push_tokens t
   where t.token = any (coalesce(p_dead_tokens, '{}'::text[]));
$$;

-- ---------------------------------------------------------------------------
-- 4. announce_reach: + with_push (recipients of `all` with at least one token)
-- ---------------------------------------------------------------------------

create or replace function public.announce_reach(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'all', (select count(*) from private.announce_members(p_gym_id, 'all')),
    'running', (select count(*) from private.announce_members(p_gym_id, 'running')),
    'ended', (select count(*) from private.announce_members(p_gym_id, 'ended')),
    'time_zone', private.desk_zone(p_gym_id),
    'with_push', (
      select count(*) from private.announce_members(p_gym_id, 'all') as a(id)
       where exists (
         select 1 from public.memberships m
           join public.push_tokens t on t.person_id = m.person_id
          where m.id = a.id)),
    'linked', (
      select count(distinct m.id)
        from public.memberships m
        join public.desk_customer_links l
          on l.membership_id = m.id and l.gym_id = p_gym_id and l.unlinked_at is null
        join public.desk_customers c
          on c.gym_id = l.gym_id and c.id = l.customer_id and c.anonymized_at is null
       where m.gym_id = p_gym_id and m.role = 'trainee' and m.status = 'active'));
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Retention (design A6): the 0044 purge plus the stale tokens
-- ---------------------------------------------------------------------------

create or replace function private.desk_purge()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  update public.desk_txs set payload = null
   where payload is not null and status in ('rejected', 'held', 'blocked', 'dropped')
     and received_at < now() - interval '90 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairing_attempts where at < now() - interval '7 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_pairings where expires_at < now() - interval '1 day';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.desk_push_limits where minute < now() - interval '1 hour';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Announcements: 90 days, and at once for a soft-deleted gym. The recipients
  -- go with them (cascade).
  delete from public.gym_announcements
   where created_at < now() - interval '90 days'
      or gym_id in (select g.id from public.gyms g where g.deleted_at is not null);
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Push tokens a phone has not refreshed for 60 days.
  delete from public.push_tokens where updated_at < now() - interval '60 days';
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

revoke all on function private.desk_purge() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Grants
-- ---------------------------------------------------------------------------

revoke all on function public.push_token_save(text, text, text), public.push_token_delete(text)
  from public, anon, authenticated;
grant execute on function public.push_token_save(text, text, text), public.push_token_delete(text)
  to authenticated;

revoke all on function public.announce_claim(int), public.announce_result(uuid, int, int, text[])
  from public, anon, authenticated;
grant execute on function public.announce_claim(int), public.announce_result(uuid, int, int, text[])
  to service_role;
