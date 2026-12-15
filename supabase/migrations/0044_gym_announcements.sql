-- Azm W8a: gym announcements to members (docs/designs/gym_announcements.md,
-- §5 A2-A6 and §6.1).
--
-- The owner writes a title and a message in the web dashboard and picks an
-- audience (all members, members whose subscription is running, members whose
-- subscription ended in the last 30 days and was not renewed). The members
-- read it in the app (Profile -> Gym news). Push notifications come later
-- (W8b/W8c); the push_* columns exist now so that those phases change no table.
--
-- Rules of this file
--   * Both tables have RLS on and no policies; anon and authenticated have no
--     privileges on them. Every read and write goes through the definer
--     functions below (search_path = ''; authorization problems raise 42501,
--     other failures are returned as {ok:false, error}).
--   * The recipients are fixed at send time (announcement_recipients). A member
--     who joins later, or who is no longer an active trainee, sees nothing.
--   * The text rules (private.announce_clean) are the same as the dashboard's
--     (dashboard/src/desk-owner/announceText.ts); both are tested on
--     supabase/tests/fixtures/announce_text_cases.json.
--   * Limits: the owner only, 2 announcements per gym in a rolling 24 hours
--     (counted after private.lock_gym), at most 5000 recipients.
--   * private.desk_purge() is re-created with its 0035 body plus the deletes
--     of announcements older than 90 days and those of soft-deleted gyms.
--
-- Migrations 0041 and 0042 belong to changes already merged; 0043 is W7.

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------

create table public.gym_announcements (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  author_id uuid references public.people (id) on delete set null,
  title text not null check (char_length(title) between 1 and 60),
  body text not null check (char_length(body) between 1 and 500),
  audience text not null check (audience in ('all', 'running', 'ended')),
  recipients int not null check (recipients between 0 and 5000),
  created_at timestamptz not null default now(),
  push_claimed_at timestamptz,          -- W8b
  push_sent int check (push_sent >= 0), -- W8b, null = no result yet
  push_failed int check (push_failed >= 0)
);
create index gym_announcements_gym_idx on public.gym_announcements (gym_id, created_at desc, id desc);
create index gym_announcements_created_idx on public.gym_announcements (created_at);

create table public.announcement_recipients (
  announcement_id uuid not null references public.gym_announcements (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  primary key (announcement_id, membership_id)
);
create index announcement_recipients_membership_idx on public.announcement_recipients (membership_id);

alter table public.gym_announcements enable row level security;
revoke all on table public.gym_announcements from anon, authenticated;
alter table public.announcement_recipients enable row level security;
revoke all on table public.announcement_recipients from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Internal helpers
-- ---------------------------------------------------------------------------

-- The text rules (design A4). Returns the cleaned text, or NULL when it is not
-- valid (NULL input, or a length outside 1-60 / 1-500 code points once clean).
--   * removed: U+0001-0008, U+000B-001F (so \r too), U+007F-009F, U+061C,
--     U+200B-200F, U+202A-202E, U+2060, U+2066-2069, U+FEFF
--     (U+0000 cannot be in a text value at all);
--   * a tab becomes a space;
--   * title: a newline becomes a space; trimmed (spaces);
--   * body: trailing spaces of every line removed, 3 or more newlines become 2,
--     trimmed (spaces and newlines).
-- Only spaces and newlines are trimmed, as in the dashboard (no no-break space).
create function private.announce_clean(p_text text, p_is_title boolean)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text;
  v_len int;
  v_max int;
begin
  if p_text is null then
    return null;
  end if;
  v := replace(p_text, chr(9), ' ');
  v := regexp_replace(
    v,
    E'[\u0001-\u0008\u000B-\u001F\u007F-\u009F\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
    '', 'g');
  if p_is_title then
    v := replace(v, chr(10), ' ');
    v := regexp_replace(v, '^ +| +$', '', 'g');
  else
    v := regexp_replace(v, E' +(\n|$)', E'\\1', 'g');
    v := regexp_replace(v, E'\n{3,}', E'\n\n', 'g');
    v := regexp_replace(v, E'^[ \n]+|[ \n]+$', '', 'g');
  end if;
  v_len := char_length(v);
  v_max := case when p_is_title then 60 else 500 end;
  if v_len < 1 or v_len > v_max then
    return null;
  end if;
  return v;
end;
$$;

-- The memberships an audience would reach now (design A2): active trainees of
-- a gym that is not deleted. `running` and `ended` need a card link
-- (desk_customer_links, not unlinked) to a customer that is not anonymized.
create function private.announce_members(p_gym uuid, p_audience text)
returns setof uuid
language plpgsql
stable
set search_path = ''
as $$
declare
  v_today date;
begin
  if not exists (select 1 from public.gyms g where g.id = p_gym and g.deleted_at is null) then
    return;
  end if;
  if p_audience = 'all' then
    return query
      select m.id from public.memberships m
       where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active';
    return;
  end if;
  v_today := (now() at time zone private.desk_zone(p_gym))::date;
  if p_audience = 'running' then
    return query
      select distinct m.id
        from public.memberships m
        join public.desk_customer_links l
          on l.membership_id = m.id and l.gym_id = p_gym and l.unlinked_at is null
        join public.desk_customers c
          on c.gym_id = l.gym_id and c.id = l.customer_id and c.anonymized_at is null
       where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active'
         and coalesce(private.desk_card_summary(p_gym, l.customer_id, v_today) ->> 'status', 'none')
             in ('active', 'frozen', 'not_started');
  elsif p_audience = 'ended' then
    return query
      select distinct m.id
        from public.memberships m
        join public.desk_customer_links l
          on l.membership_id = m.id and l.gym_id = p_gym and l.unlinked_at is null
        join public.desk_customers c
          on c.gym_id = l.gym_id and c.id = l.customer_id and c.anonymized_at is null
       where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active'
         and l.customer_id in (
           select f.customer_id from private.desk_followup(p_gym, v_today, null) f where f.list = 'expired');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The owner's RPCs
-- ---------------------------------------------------------------------------

-- {ok:true, id, recipients, created_at}
-- | {ok:false, error:'invalid_text', field:'title'|'body'} | {ok:false, error:'invalid_audience'}
-- | {ok:false, error:'no_recipients'} | {ok:false, error:'too_many', retry_at}
-- | {ok:false, error:'too_many_recipients'}
-- Not the owner, no permanent session, a missing or deleted gym: 42501.
create function public.gym_announce(p_gym_id uuid, p_title text, p_body text, p_audience text)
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

  -- 2 in a rolling 24 hours: the second newest of the window says when the
  -- window holds one again.
  select a.created_at + interval '24 hours' into v_retry
    from public.gym_announcements a
   where a.gym_id = p_gym_id and a.created_at > now() - interval '24 hours'
   order by a.created_at desc, a.id desc
   offset 1 limit 1;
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

-- {all, running, ended, linked, time_zone}: what each audience would reach now.
-- `linked` is the number of active trainees with a card link. `time_zone` is the
-- gym's zone (the dashboard shows "You can send again at HH:MM" in it).
create function public.announce_reach(p_gym_id uuid)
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

-- {items:[{id, title, body, audience, recipients, created_at,
--          push:{state:'none'|'sending'|'sent'|'failed', sent, failed}}], more}
-- 20 a page, newest first; the cursor is the last item's (created_at, id).
-- push.state is 'none' while nothing was claimed (always, in W8a).
create function public.gym_announcements_list(
  p_gym_id uuid,
  p_before_at timestamptz default null,
  p_before_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_items jsonb;
  v_n int;
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  with page as (
    select a.* from public.gym_announcements a
     where a.gym_id = p_gym_id
       and (p_before_at is null
            or (a.created_at, a.id) < (p_before_at, coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
     order by a.created_at desc, a.id desc
     limit 21
  ), shown as (
    select * from page order by created_at desc, id desc limit 20
  )
  select
    coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'title', s.title, 'body', s.body, 'audience', s.audience,
        'recipients', s.recipients, 'created_at', s.created_at,
        'push', jsonb_build_object(
          'state', case
            when s.push_claimed_at is null then 'none'
            when s.push_sent is not null then 'sent'
            when s.push_claimed_at < now() - interval '15 minutes' then 'failed'
            else 'sending' end,
          'sent', s.push_sent, 'failed', s.push_failed))
        order by s.created_at desc, s.id desc) from shown s), '[]'::jsonb),
    (select count(*)::int from page)
    into v_items, v_n;
  return jsonb_build_object('items', v_items, 'more', v_n > 20);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The member's RPC
-- ---------------------------------------------------------------------------

-- {items:[{id, title, body, created_at}]}: the last 30 days, at most 50, newest
-- first, only the announcements this person was a recipient of and only while
-- the membership is an active trainee one in a gym that is not deleted.
-- Anonymous (guest) sessions are fine. Anything else is an empty list, never an
-- error; text is plain text.
create function public.my_announcements(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  if p_gym_id is null or auth.uid() is null then
    return jsonb_build_object('items', '[]'::jsonb);
  end if;
  v_person := private.current_person_id();
  if v_person is null then
    return jsonb_build_object('items', '[]'::jsonb);
  end if;
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', x.id, 'title', x.title, 'body', x.body, 'created_at', x.created_at)
        order by x.created_at desc, x.id desc)
      from (
        select a.id, a.title, a.body, a.created_at
          from public.gym_announcements a
          join public.announcement_recipients r on r.announcement_id = a.id
          join public.memberships m on m.id = r.membership_id
          join public.gyms g on g.id = a.gym_id
         where a.gym_id = p_gym_id
           and m.person_id = v_person and m.gym_id = p_gym_id
           and m.role = 'trainee' and m.status = 'active'
           and g.deleted_at is null
           and a.created_at > now() - interval '30 days'
         order by a.created_at desc, a.id desc
         limit 50) x), '[]'::jsonb));
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Retention (design A6): the 0035 purge plus the announcements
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
  return v_n + v_k;
end;
$$;

revoke all on function private.desk_purge() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Grants
-- ---------------------------------------------------------------------------

revoke all on function private.announce_clean(text, boolean), private.announce_members(uuid, text)
  from public, anon, authenticated;

revoke all on function
  public.gym_announce(uuid, text, text, text), public.announce_reach(uuid),
  public.gym_announcements_list(uuid, timestamptz, uuid), public.my_announcements(uuid)
  from public, anon, authenticated;
grant execute on function
  public.gym_announce(uuid, text, text, text), public.announce_reach(uuid),
  public.gym_announcements_list(uuid, timestamptz, uuid), public.my_announcements(uuid)
  to authenticated;
