-- Azm Desk W7: Web Push for the owner's alerts (docs/designs/gym_desk.md §6.15,
-- "W7 decisions (Web Push)").
--
-- An owner, or a captain with `desk_reports`, turns on alerts on a phone in the
-- web dashboard. The browser's push subscription (endpoint + two keys) is stored
-- here, and `desk_api` sends each new `gym_alerts` row to the gym's current
-- owner and `desk_reports` captains through the push service.
--
-- Personal data: an endpoint identifies one browser of one person. It is kept
-- only while the person has alerts on, and goes when they turn alerts off, lose
-- access (nothing is sent; the row goes with the membership), or the push
-- service says it is gone (404 / 410).
--
-- The caller's side is two RPCs (`push_subscribe`, `push_unsubscribe`). The
-- sender's side (`push_claim`, `push_result`) is for the service role only:
-- `desk_api` calls it with the project's secret key.
--
-- Migrations 0041 and 0042 belong to changes still in review.

-- ---------------------------------------------------------------------------
-- 1. The endpoint rule (also checked again by the sender, supabase/functions/
--    desk_api/push.ts): https, a known push service, no userinfo, no port, no
--    whitespace or control characters, at most 1000 characters.
-- ---------------------------------------------------------------------------

create function private.push_endpoint_ok(p_endpoint text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_endpoint is not null
     and char_length(p_endpoint) <= 1000
     and p_endpoint ~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*notify\.windows\.com)/[^[:space:][:cntrl:]]*$'
$$;

revoke all on function private.push_endpoint_ok(text) from public, anon;
grant execute on function private.push_endpoint_ok(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. The table
-- ---------------------------------------------------------------------------

create table public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  membership_id uuid not null references public.memberships (id) on delete cascade,
  endpoint text not null check (private.push_endpoint_ok(endpoint)),
  -- base64url, no padding: 65 bytes (the P-256 public key) and 16 bytes (the auth secret)
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{87}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{22}$'),
  lang text not null check (lang in ('en', 'ar')),
  created_at timestamptz not null default now(),
  last_ok_at timestamptz,
  unique (membership_id, endpoint)
);

create index push_subscriptions_endpoint_idx on public.push_subscriptions (endpoint);

alter table public.push_subscriptions enable row level security;
revoke all on table public.push_subscriptions from anon, authenticated;
grant select, delete on table public.push_subscriptions to authenticated;

-- private.owns_membership (0039) says whether a membership is the caller's own.

create policy push_subscriptions_select_own on public.push_subscriptions
  for select to authenticated
  using (private.owns_membership(membership_id));

create policy push_subscriptions_delete_own on public.push_subscriptions
  for delete to authenticated
  using (private.owns_membership(membership_id));

-- ---------------------------------------------------------------------------
-- 3. Alerts that were already sent (or are too old to send)
-- ---------------------------------------------------------------------------

alter table public.gym_alerts add column pushed_at timestamptz;

-- No backlog blast: everything that exists now counts as sent.
update public.gym_alerts set pushed_at = now();

create index gym_alerts_unpushed_idx on public.gym_alerts (at) where pushed_at is null;

-- ---------------------------------------------------------------------------
-- 4. The caller's RPCs
-- ---------------------------------------------------------------------------

-- Saves (or refreshes) this browser's subscription for the caller's membership
-- in the gym. Owner, or captain with `desk_reports`.
create function public.push_subscribe(
  p_gym_id uuid,
  p_endpoint text,
  p_p256dh text,
  p_auth text,
  p_lang text
)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid;
  v_membership uuid;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not private.push_endpoint_ok(p_endpoint)
     or p_p256dh is null or p_p256dh !~ '^[A-Za-z0-9_-]{87}$'
     or p_auth is null or p_auth !~ '^[A-Za-z0-9_-]{22}$'
     or p_lang is null or p_lang not in ('en', 'ar') then
    raise exception 'invalid' using errcode = '22023';
  end if;

  v_person := private.current_person_id();
  select m.id into v_membership
    from public.memberships m
   where m.gym_id = p_gym_id and m.person_id = v_person and m.status = 'active';
  if v_membership is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  -- A shared browser: the endpoint now belongs to this person only.
  delete from public.push_subscriptions s
   using public.memberships o
   where s.endpoint = p_endpoint
     and o.id = s.membership_id
     and o.person_id is distinct from v_person;

  insert into public.push_subscriptions (membership_id, endpoint, p256dh, auth, lang, created_at)
  values (v_membership, p_endpoint, p_p256dh, p_auth, p_lang, clock_timestamp())
  on conflict (membership_id, endpoint)
  do update set p256dh = excluded.p256dh, auth = excluded.auth, lang = excluded.lang,
                created_at = clock_timestamp();

  -- At most 10 phones per membership: the oldest go.
  delete from public.push_subscriptions s
   where s.membership_id = v_membership
     and s.id not in (
       select k.id from public.push_subscriptions k
        where k.membership_id = v_membership
        order by k.created_at desc, k.id
        limit 10);
end;
$$;

-- Removes the caller's subscriptions with this endpoint (every gym).
create function public.push_unsubscribe(p_endpoint text)
returns void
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
  if p_endpoint is null or char_length(p_endpoint) > 1000 then
    raise exception 'invalid' using errcode = '22023';
  end if;
  v_person := private.current_person_id();
  delete from public.push_subscriptions s
   using public.memberships m
   where s.endpoint = p_endpoint
     and m.id = s.membership_id
     and m.person_id = v_person;
end;
$$;

revoke all on function public.push_subscribe(uuid, text, text, text, text),
  public.push_unsubscribe(text) from public, anon;
grant execute on function public.push_subscribe(uuid, text, text, text, text),
  public.push_unsubscribe(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. The sender's RPCs (service role only: desk_api)
-- ---------------------------------------------------------------------------

-- Claims the alerts nobody has sent yet and answers one row per (alert,
-- subscription) for people who are, right now, the gym's owner or a captain
-- with `desk_reports`. Alerts older than a day are marked and never sent.
-- The answer never carries a staff name, a reason or the refs: a notification
-- shows the kind, the amount, a count and the gym's name only.
create function public.push_claim(p_limit int default 200)
returns table (
  alert_id bigint,
  gym_id uuid,
  gym_name text,
  kind text,
  amount bigint,
  count bigint,
  at timestamptz,
  sub_id uuid,
  endpoint text,
  p256dh text,
  auth text,
  lang text
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.gym_alerts s
     set pushed_at = now()
   where s.pushed_at is null and s.at < now() - interval '1 day';

  with claimed as (
    update public.gym_alerts a
       set pushed_at = now()
     where a.id in (
       select x.id from public.gym_alerts x
        where x.pushed_at is null
        order by x.at, x.id
        limit greatest(1, least(coalesce(p_limit, 200), 1000))
        for update skip locked)
    returning a.id, a.gym_id, a.kind, a.amount, a.at, a.refs
  )
  select c.id, c.gym_id, g.name, c.kind, c.amount,
         case when (c.refs ->> 'count') ~ '^[0-9]{1,9}$' then (c.refs ->> 'count')::bigint end,
         c.at, s.id, s.endpoint, s.p256dh, s.auth, s.lang
    from claimed c
    join public.gyms g on g.id = c.gym_id and g.deleted_at is null
    join public.memberships m
      on m.gym_id = c.gym_id
     and m.status = 'active'
     and m.person_id is not null
     and (m.role = 'owner' or (m.role = 'captain' and 'desk_reports' = any (m.staff_permissions)))
    join public.push_subscriptions s on s.membership_id = m.id
   order by c.at desc, c.id desc, s.id
$$;

-- Records what the push services answered: delivered (2xx) and gone (404 / 410).
create function public.push_result(p_ok uuid[], p_gone uuid[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.push_subscriptions s
     set last_ok_at = now()
   where s.id = any (coalesce(p_ok, '{}'::uuid[]));
  delete from public.push_subscriptions s
   where s.id = any (coalesce(p_gone, '{}'::uuid[]));
$$;

revoke all on function public.push_claim(int), public.push_result(uuid[], uuid[])
  from public, anon, authenticated;
grant execute on function public.push_claim(int), public.push_result(uuid[], uuid[])
  to service_role;
