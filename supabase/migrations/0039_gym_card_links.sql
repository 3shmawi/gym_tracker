-- Azm Desk W6a: gym card links, the gym check-in code and check-in requests
-- (docs/designs/gym_desk.md §6.14, Appendix A, B, C).
--
-- * A desk customer is linked to an Azm trainee by a one-time 6-character
--   code made at the desk (desk_link_codes). The link is owned by the server
--   (desk_customer_links) and reaches the desk through `pull`.
-- * Each gym has one check-in code (gym_checkin_codes), printed as a QR by the
--   owner. A trainee with a linked card sends a check-in request
--   (checkin_requests); the desk turns it into the official check-in.
-- * Codes are never stored: only HMAC-SHA256(pepper, code) (the invite
--   helper). A gym check-in code is shown once, when the owner rotates it.
--
-- Rules of this file
--   * Every table has RLS on. Only desk_customer_links and checkin_requests
--     are readable (RLS policies: the owner, and the trainee for own rows);
--     every write goes through the definer functions below.
--   * Every function sets search_path = '' and uses qualified names.
--   * Failures of link_gym_card and checkin_request are RETURNED as
--     {ok:false, error:<code>} and not raised: a raise would roll back the
--     failed-attempt row the throttle counts. Authorization problems (no
--     account, anonymous session, not the owner) are raised as 42501.

-- ---------------------------------------------------------------------------
-- 1. Mirror and desk table change: check_ins.source and check_ins.request_id
-- ---------------------------------------------------------------------------
alter table public.desk_check_ins
  add column source text not null default 'desk' check (source in ('desk', 'app')),
  add column request_id uuid,
  add constraint desk_check_ins_source_request check ((source = 'app') = (request_id is not null));

create unique index desk_check_ins_request_idx on public.desk_check_ins (gym_id, request_id)
  where request_id is not null;

-- ---------------------------------------------------------------------------
-- 2. Tables
-- ---------------------------------------------------------------------------

-- One-time link codes (24 hours). Only the HMAC is stored.
create table public.desk_link_codes (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  customer_id text not null check (char_length(customer_id) between 1 and 64),
  code_hash bytea not null unique check (octet_length(code_hash) = 32),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours',
  used_at timestamptz,
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade
);
create index desk_link_codes_gym_idx on public.desk_link_codes (gym_id, customer_id, created_at);

-- The link between a desk customer and an Azm membership. Owned by the server.
create table public.desk_customer_links (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  customer_id text not null check (char_length(customer_id) between 1 and 64),
  membership_id uuid not null references public.memberships (id) on delete cascade,
  linked_at timestamptz not null default now(),
  unlinked_at timestamptz,
  server_seq bigint not null check (server_seq > 0),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade
);
create unique index desk_customer_links_customer_idx on public.desk_customer_links (gym_id, customer_id)
  where unlinked_at is null;
create unique index desk_customer_links_membership_idx on public.desk_customer_links (membership_id)
  where unlinked_at is null;
create index desk_customer_links_seq_idx on public.desk_customer_links (gym_id, server_seq);

-- The gym's check-in code (hash only) and the far-alert switch. A row exists
-- as soon as the owner touches either; code_hash stays null until the first
-- rotation.
create table public.gym_checkin_codes (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  code_hash bytea unique check (code_hash is null or octet_length(code_hash) = 32),
  rotated_at timestamptz,
  far_alert boolean not null default true
);

create table public.checkin_requests (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  customer_id text not null check (char_length(customer_id) between 1 and 64),
  membership_id uuid not null references public.memberships (id) on delete cascade,
  at timestamptz not null default now(),
  business_date date not null,
  hint text not null check (hint in ('active', 'frozen', 'expired', 'not_started', 'no_sessions', 'none')),
  status text not null default 'pending' check (status in ('pending', 'recorded', 'expired')),
  recorded_at timestamptz,
  server_seq bigint not null check (server_seq > 0),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade
);
create index checkin_requests_seq_idx on public.checkin_requests (gym_id, server_seq);
create index checkin_requests_day_idx on public.checkin_requests (gym_id, customer_id, business_date);
create index checkin_requests_pending_idx on public.checkin_requests (at) where status = 'pending';
create index checkin_requests_membership_idx on public.checkin_requests (membership_id, at);

-- Throttle and audit for link_gym_card and checkin_request. No policies.
create table public.gym_card_attempts (
  id bigint generated always as identity primary key,
  auth_user_id uuid not null,
  kind text not null check (kind in ('link', 'checkin')),
  ok boolean not null,
  at timestamptz not null default now()
);
create index gym_card_attempts_user_idx on public.gym_card_attempts (auth_user_id, kind, at);
create index gym_card_attempts_at_idx on public.gym_card_attempts (at);

-- RLS --------------------------------------------------------------------------
alter table public.desk_link_codes enable row level security;
revoke all on table public.desk_link_codes from anon, authenticated;
alter table public.gym_checkin_codes enable row level security;
revoke all on table public.gym_checkin_codes from anon, authenticated;
alter table public.gym_card_attempts enable row level security;
revoke all on table public.gym_card_attempts from anon, authenticated;
alter table public.desk_customer_links enable row level security;
revoke all on table public.desk_customer_links from anon, authenticated;
alter table public.checkin_requests enable row level security;
revoke all on table public.checkin_requests from anon, authenticated;

-- Is this membership the caller's own? (reads memberships as the owner, so a
-- policy here does not recurse into the policies of memberships)
create function private.owns_membership(p_membership_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_permanent() and exists (
    select 1 from public.memberships m
     where m.id = p_membership_id and m.person_id = private.current_person_id()
  )
$$;

grant select on table public.desk_customer_links to authenticated;
grant select on table public.checkin_requests to authenticated;

create policy "owner or the linked trainee reads the link" on public.desk_customer_links
  for select to authenticated
  using ((select private.i_own(gym_id)) or (select private.owns_membership(membership_id)));

create policy "owner or the trainee reads the requests" on public.checkin_requests
  for select to authenticated
  using ((select private.i_own(gym_id)) or (select private.owns_membership(membership_id)));

-- server_seq of the two server-owned tables: the same per-gym counter as the
-- mirror tables, taken under the gym lock, set on insert and on every update.
create function private.card_server_seq()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.lock_gym(new.gym_id);
  insert into public.desk_gym_state (gym_id) values (new.gym_id) on conflict do nothing;
  update public.desk_gym_state set server_seq = server_seq + 1
   where gym_id = new.gym_id
  returning server_seq into new.server_seq;
  return new;
end;
$$;

create trigger desk_customer_links_seq
  before insert or update on public.desk_customer_links
  for each row execute function private.card_server_seq();
create trigger checkin_requests_seq
  before insert or update on public.checkin_requests
  for each row execute function private.card_server_seq();

-- ---------------------------------------------------------------------------
-- 3. Helpers (private)
-- ---------------------------------------------------------------------------

-- The subscription summary of a customer, with the desk's rules (derive.ts):
-- the `active` subscription ending first (ties: earliest start, then id), else
-- the latest one (start, created, id). Voided ones never count. NULL when the
-- customer has none. `today` is the date in the gym's zone.
--   {package, end_date, sessions_left, status}
create function private.desk_card_summary(p_gym uuid, p_customer text, p_today date)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  s record;
  v_end date;
  v_used bigint;
  v_left bigint;
  v_status text;
  v_json jsonb;
  v_key text;
  v_act jsonb;
  v_act_key text;
  v_last jsonb;
  v_last_key text;
begin
  for s in
    select x.id, x.pkg_name, x.pkg_days, x.pkg_sessions, x.start_date, x.created_at
      from public.desk_subscriptions x
     where x.gym_id = p_gym and x.customer_id = p_customer
       and not private.desk_sub_voided(p_gym, x.id)
  loop
    -- NULL while a freeze is open (the subscription exists, so NULL means frozen).
    v_end := private.desk_sub_end(p_gym, s.id);
    select count(*) into v_used
      from public.desk_check_ins c
     where c.gym_id = p_gym and c.subscription_id = s.id and c.result in ('ok', 'override')
       and not exists (
         select 1 from public.desk_check_in_voids v
          where v.gym_id = c.gym_id and v.check_in_id = c.id);
    v_left := case when s.pkg_sessions is null then null else greatest(0, s.pkg_sessions - v_used) end;
    v_status := case
      when v_end is null then 'frozen'
      when p_today < s.start_date then 'not_started'
      when p_today > v_end then 'expired'
      when v_left = 0 then 'no_sessions'
      else 'active' end;
    v_json := jsonb_build_object(
      'package', s.pkg_name, 'end_date', v_end, 'sessions_left', v_left, 'status', v_status);
    if v_status = 'active' then
      v_key := coalesce(v_end::text, '') || '|' || s.start_date::text || '|' || s.id;
      if v_act_key is null or v_key < v_act_key then
        v_act := v_json;
        v_act_key := v_key;
      end if;
    end if;
    v_key := s.start_date::text || '|' || lpad(s.created_at::text, 20, '0') || '|' || s.id;
    if v_last_key is null or v_key > v_last_key then
      v_last := v_json;
      v_last_key := v_key;
    end if;
  end loop;
  return coalesce(v_act, v_last);
end;
$$;

-- Strips spaces and dashes, upper case (the same normalisation as the invites).
create function private.card_code(p_code text)
returns text
language sql
immutable
set search_path = ''
as $$
  select upper(regexp_replace(btrim(coalesce(p_code, '')), '[[:space:]-]', '', 'g'))
$$;

-- The trainee's own person id, or an error: an account without a permanent session cannot use cards.
create function private.card_person()
returns uuid
language plpgsql
stable
set search_path = ''
as $$
declare
  v_person uuid;
begin
  if auth.uid() is null or not private.is_permanent() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_person := private.current_person_id();
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return v_person;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Link codes (desk_api route link_code, service_role only)
-- ---------------------------------------------------------------------------

-- {result:'ok', code, expires_at} | {result:'not_active'} | {result:'unknown_customer'}
-- | {result:'throttled'}. The code is returned once; only its HMAC is stored.
-- A new code for the customer ends the older unused ones. 20 codes an hour per
-- gym (one active desk per gym).
create function public.desk_link_code_create(p_desk_id uuid, p_customer_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_code text;
  v_hash bytea;
  v_expires timestamptz;
  v_tries int := 0;
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    return jsonb_build_object('result', 'not_active');
  end if;
  perform private.lock_gym(v_gym);

  if p_customer_id is null or char_length(p_customer_id) not between 1 and 64
     or not exists (
       select 1 from public.desk_customers c
        where c.gym_id = v_gym and c.id = p_customer_id and c.anonymized_at is null) then
    return jsonb_build_object('result', 'unknown_customer');
  end if;

  if (select count(*) from public.desk_link_codes l
       where l.gym_id = v_gym and l.created_at > now() - interval '1 hour') >= 20 then
    return jsonb_build_object('result', 'throttled');
  end if;

  update public.desk_link_codes
     set expires_at = now()
   where gym_id = v_gym and customer_id = p_customer_id
     and used_at is null and expires_at > now();

  loop
    v_code := private.generate_code(6);
    v_hash := private.hash_invite_code(v_code);
    exit when not exists (select 1 from public.desk_link_codes l where l.code_hash = v_hash);
    v_tries := v_tries + 1;
    if v_tries > 20 then
      raise exception 'no free code' using errcode = 'XX000';
    end if;
  end loop;

  insert into public.desk_link_codes (gym_id, customer_id, code_hash)
  values (v_gym, p_customer_id, v_hash)
  returning expires_at into v_expires;

  return jsonb_build_object('result', 'ok', 'code', v_code, 'expires_at', v_expires);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Trainee RPCs
-- ---------------------------------------------------------------------------

-- Links the caller's membership to the customer the code was made for.
--   {ok:true, gym_id, gym_name}
--   {ok:false, error: invalid_code | expired | used | not_member | already_linked | too_many_attempts}
-- 10 failed attempts an hour per user (and 200 in 10 minutes for everyone)
-- end in too_many_attempts, like invite redemption.
create function public.link_gym_card(p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_user uuid := auth.uid();
  v_code text := private.card_code(p_code);
  v_row public.desk_link_codes;
  v_m public.memberships;
  v_gym_name text;
  v_error text;
begin
  perform pg_advisory_xact_lock(hashtextextended('gym_card:' || v_user::text, 0));

  if (select count(*) from public.gym_card_attempts
       where auth_user_id = v_user and kind = 'link' and not ok
         and at > now() - interval '1 hour') >= 10
     or (select count(*) from public.gym_card_attempts
          where kind = 'link' and not ok and at > now() - interval '10 minutes') > 200 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  end if;

  if v_code !~ '^[A-HJKMNP-Z2-9]{6}$' then
    v_error := 'invalid_code';
  else
    select * into v_row from public.desk_link_codes where code_hash = private.hash_invite_code(v_code) for update;
    if not found then
      v_error := 'invalid_code';
    elsif v_row.used_at is not null then
      v_error := 'used';
    elsif v_row.expires_at <= now() then
      v_error := 'expired';
    else
      select m.* into v_m
        from public.memberships m
        join public.gyms g on g.id = m.gym_id
       where m.gym_id = v_row.gym_id and m.person_id = v_person
         and m.role = 'trainee' and m.status = 'active' and g.deleted_at is null;
      if not found then
        v_error := 'not_member';
      elsif exists (
        select 1 from public.desk_customer_links l
         where l.unlinked_at is null
           and ((l.gym_id = v_row.gym_id and l.customer_id = v_row.customer_id)
                or l.membership_id = v_m.id)
      ) then
        v_error := 'already_linked';
      end if;
    end if;
  end if;

  if v_error is not null then
    insert into public.gym_card_attempts (auth_user_id, kind, ok) values (v_user, 'link', false);
    return jsonb_build_object('ok', false, 'error', v_error);
  end if;

  perform private.lock_gym(v_row.gym_id);
  update public.desk_link_codes set used_at = now() where id = v_row.id;
  insert into public.desk_customer_links (gym_id, customer_id, membership_id)
  values (v_row.gym_id, v_row.customer_id, v_m.id);
  insert into public.gym_card_attempts (auth_user_id, kind, ok) values (v_user, 'link', true);

  select g.name into v_gym_name from public.gyms g where g.id = v_row.gym_id;
  return jsonb_build_object('ok', true, 'gym_id', v_row.gym_id, 'gym_name', v_gym_name);
end;
$$;

-- A trainee unlinks their own card (p_customer_id is ignored). The owner of the
-- gym unlinks the link of the customer p_customer_id. true when a link ended.
create function public.unlink_gym_card(p_gym_id uuid, p_customer_id text default null)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n int;
begin
  if auth.uid() is null or not private.is_permanent() or p_gym_id is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.lock_gym(p_gym_id);

  if private.i_own(p_gym_id) then
    if p_customer_id is null or char_length(p_customer_id) not between 1 and 64 then
      raise exception 'invalid_customer' using errcode = '22023';
    end if;
    update public.desk_customer_links
       set unlinked_at = now()
     where gym_id = p_gym_id and customer_id = p_customer_id and unlinked_at is null;
  else
    if private.current_person_id() is null then
      raise exception 'forbidden' using errcode = '42501';
    end if;
    update public.desk_customer_links l
       set unlinked_at = now()
      from public.memberships m
     where l.gym_id = p_gym_id and l.unlinked_at is null
       and m.id = l.membership_id and m.person_id = private.current_person_id();
  end if;
  get diagnostics v_n = row_count;
  return v_n > 0;
end;
$$;

-- The caller's own card:
--   {linked:false} or {linked:true, customer:{name, barcode},
--     subscription:{package, end_date, sessions_left, status} | null, as_of}
-- as_of is the active desk's last contact. Never a phone, notes or another customer.
create function public.my_gym_card(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_l public.desk_customer_links;
  v_c public.desk_customers;
  v_today date;
  v_as_of timestamptz;
begin
  select l.* into v_l
    from public.desk_customer_links l
    join public.memberships m on m.id = l.membership_id
    join public.gyms g on g.id = l.gym_id
   where l.gym_id = p_gym_id and l.unlinked_at is null
     and m.person_id = v_person and m.role = 'trainee' and m.status = 'active'
     and g.deleted_at is null;
  if not found then
    return jsonb_build_object('linked', false);
  end if;
  select c.* into v_c from public.desk_customers c where c.gym_id = v_l.gym_id and c.id = v_l.customer_id;
  if not found then
    return jsonb_build_object('linked', false);
  end if;
  v_today := (now() at time zone private.desk_zone(v_l.gym_id))::date;
  select d.last_seen_at into v_as_of
    from public.gym_desks d where d.gym_id = v_l.gym_id and d.status = 'active';
  return jsonb_build_object(
    'linked', true,
    'customer', jsonb_build_object('name', v_c.name, 'barcode', v_c.barcode),
    'subscription', private.desk_card_summary(v_l.gym_id, v_l.customer_id, v_today),
    'as_of', v_as_of);
end;
$$;

-- The member scanned the gym's QR (docs/designs/gym_desk.md §6.14):
--   {ok:true, status:'pending', hint, request_id} | {ok:true, status:'already_in'}
--   {ok:false, error: invalid_code | not_member | not_linked | too_many_attempts}
-- 10 attempts an hour per user. No location is used.
create function public.checkin_request(p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_user uuid := auth.uid();
  v_code text := private.card_code(p_code);
  v_gym uuid;
  v_m public.memberships;
  v_l public.desk_customer_links;
  v_today date;
  v_hint text;
  v_id uuid;
  v_error text;
begin
  perform pg_advisory_xact_lock(hashtextextended('gym_card:' || v_user::text, 0));

  if (select count(*) from public.gym_card_attempts
       where auth_user_id = v_user and kind = 'checkin'
         and at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  end if;
  -- Every attempt counts toward the 10 an hour (`ok` is only used by 'link').
  insert into public.gym_card_attempts (auth_user_id, kind, ok) values (v_user, 'checkin', false);

  if v_code !~ '^[A-HJKMNP-Z2-9]{16}$' then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  select c.gym_id into v_gym from public.gym_checkin_codes c
   where c.code_hash = private.hash_invite_code(v_code);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  select m.* into v_m
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
   where m.gym_id = v_gym and m.person_id = v_person
     and m.role = 'trainee' and m.status = 'active' and g.deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_member');
  end if;
  select l.* into v_l from public.desk_customer_links l
   where l.membership_id = v_m.id and l.unlinked_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_linked');
  end if;

  perform private.lock_gym(v_gym);
  v_today := (now() at time zone private.desk_zone(v_gym))::date;
  if exists (
       select 1 from public.checkin_requests q
        where q.gym_id = v_gym and q.customer_id = v_l.customer_id
          and q.business_date = v_today and q.status in ('pending', 'recorded'))
     or exists (
       select 1 from public.desk_check_ins c
        where c.gym_id = v_gym and c.customer_id = v_l.customer_id
          and c.business_date = v_today and c.result in ('ok', 'override')
          and not exists (
            select 1 from public.desk_check_in_voids v
             where v.gym_id = c.gym_id and v.check_in_id = c.id)) then
    return jsonb_build_object('ok', true, 'status', 'already_in');
  end if;

  v_hint := coalesce(private.desk_card_summary(v_gym, v_l.customer_id, v_today)->>'status', 'none');
  insert into public.checkin_requests (gym_id, customer_id, membership_id, business_date, hint)
  values (v_gym, v_l.customer_id, v_m.id, v_today, v_hint)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'status', 'pending', 'hint', v_hint, 'request_id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Owner RPCs
-- ---------------------------------------------------------------------------

-- A new check-in code (16 characters). The old one stops working at once. The
-- code is in the answer, once: only its HMAC is stored.
create function public.checkin_code_rotate(p_gym_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_hash bytea;
  v_at timestamptz := now();
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  perform private.lock_gym(p_gym_id);
  loop
    v_code := private.generate_code(16);
    v_hash := private.hash_invite_code(v_code);
    exit when not exists (select 1 from public.gym_checkin_codes c where c.code_hash = v_hash);
  end loop;
  insert into public.gym_checkin_codes (gym_id, code_hash, rotated_at)
  values (p_gym_id, v_hash, v_at)
  on conflict (gym_id) do update set code_hash = excluded.code_hash, rotated_at = excluded.rotated_at;
  return jsonb_build_object('code', v_code, 'rotated_at', v_at);
end;
$$;

-- What the owner may see about the code: never the code itself.
--   {exists, rotated_at, far_alert}
create function public.checkin_code_print(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_c public.gym_checkin_codes;
begin
  if p_gym_id is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select * into v_c from public.gym_checkin_codes c where c.gym_id = p_gym_id;
  return jsonb_build_object(
    'exists', found and v_c.code_hash is not null,
    'rotated_at', v_c.rotated_at,
    'far_alert', coalesce(v_c.far_alert, true));
end;
$$;

-- The owner's switch for the app_checkin_far alert.
create function public.checkin_far_alert_set(p_gym_id uuid, p_on boolean)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or p_on is null or auth.uid() is null or not private.i_own(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  insert into public.gym_checkin_codes (gym_id, far_alert) values (p_gym_id, p_on)
  on conflict (gym_id) do update set far_alert = excluded.far_alert;
  return p_on;
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Push: a check_ins op with request_id records its request; normalising old rows
-- ---------------------------------------------------------------------------

-- 0035 body + check_ins.source defaults to 'desk' (a desk that has not been
-- upgraded does not send it).
create or replace function private.desk_normalize_row(p_table text, p_row jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_col text;
begin
  if jsonb_typeof(p_row) is distinct from 'object' then
    raise exception 'a row must be an object' using errcode = '22023';
  end if;
  v_col := case p_table
    when 'desk_staff' then 'permissions'
    when 'settings' then 'wa_templates'
    when 'staff_events' then 'details'
  end;
  if v_col is not null and jsonb_typeof(p_row->v_col) = 'string' then
    -- invalid JSON text raises 22P02
    p_row := p_row || jsonb_build_object(v_col, (p_row->>v_col)::jsonb);
  end if;
  if p_table = 'check_ins' and not (p_row ? 'source') then
    p_row := p_row || jsonb_build_object('source', 'desk');
  end if;
  return p_row;
end;
$$;

-- 0035 body + the check_ins request step: the request must be of this gym and
-- customer and not recorded yet (pending, or expired a moment ago while the
-- desk was offline); it becomes `recorded`. Anything else raises DK001, which
-- desk_try_apply answers as rule_failed:checkin_request.
create or replace function private.desk_apply_tx(p_gym uuid, p_desk uuid, p_tx jsonb)
returns void
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_op jsonb;
  v_table text;
  v_action text;
  v_mut boolean;
  v_mirror text;
  v_row jsonb;
  v_seq bigint;
  v_set text;
  v_n bigint;
  v_req uuid;
begin
  insert into public.desk_gym_state (gym_id) values (p_gym) on conflict do nothing;

  for v_op in
    select o.value from jsonb_array_elements(p_tx->'ops') with ordinality as o(value, n) order by o.n
  loop
    v_table := v_op->>'table';
    v_action := coalesce(v_op->>'action', '');
    select t.mutable into v_mut from private.desk_tables() t where t.name = v_table;
    if not found or v_action not in ('insert', 'update') or (v_action = 'update' and not v_mut) then
      raise exception 'action not allowed' using errcode = '42501';
    end if;
    v_mirror := 'desk_' || v_table;
    v_row := private.desk_normalize_row(v_table, v_op->'row');

    update public.desk_gym_state set server_seq = server_seq + 1
     where gym_id = p_gym
    returning server_seq into v_seq;

    v_row := v_row || jsonb_build_object(
      'gym_id', p_gym, 'desk_id', p_desk, 'server_seq', v_seq, 'received_at', now());

    if v_action = 'insert' then
      execute format(
        'insert into public.%I select * from jsonb_populate_record(null::public.%I, $1)',
        v_mirror, v_mirror) using v_row;
    else
      select string_agg(format('%I = r.%I', a.attname, a.attname), ', ' order by a.attnum)
        into v_set
        from pg_attribute a
       where a.attrelid = format('public.%I', v_mirror)::regclass
         and a.attnum > 0 and not a.attisdropped
         and a.attname not in ('gym_id', 'id');
      execute format(
        'update public.%I t set %s from jsonb_populate_record(null::public.%I, $1) r '
        'where t.gym_id = $2 and t.id = $3',
        v_mirror, v_set, v_mirror) using v_row, p_gym, v_row->>'id';
      get diagnostics v_n = row_count;
      if v_n = 0 then
        raise exception 'unknown row' using errcode = 'P0002';
      end if;
    end if;

    if v_table = 'check_ins' and v_row->>'request_id' is not null then
      v_req := (v_row->>'request_id')::uuid;
      update public.checkin_requests q
         set status = 'recorded', recorded_at = now()
       where q.id = v_req and q.gym_id = p_gym and q.customer_id = v_row->>'customer_id'
         and q.status in ('pending', 'expired');
      get diagnostics v_n = row_count;
      if v_n = 0 then
        raise exception 'checkin request' using errcode = 'DK001';
      end if;
    end if;

    perform private.desk_row_alerts(p_gym, v_table, v_row);
  end loop;
end;
$$;

-- 0035 body + DK001.
create or replace function private.desk_try_apply(p_gym uuid, p_desk uuid, p_tx jsonb)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_state text;
begin
  begin
    perform private.desk_apply_tx(p_gym, p_desk, p_tx);
    return null;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state = '23503' then
      return 'unknown_ref';
    elsif v_state in ('23505', '23502') then
      return 'bad_shape';
    elsif v_state in ('23514', '22P02', '22003', '22007', '22008', '22023', '22P05', '22021') then
      return 'bad_type';
    elsif v_state = 'P0002' then
      return 'unknown_row';
    elsif v_state = '42501' then
      return 'action_not_allowed';
    elsif v_state = 'DK001' then
      return 'rule_failed:checkin_request';
    end if;
    -- The sqlstate only: the message may hold row data.
    raise warning 'desk apply failed (sqlstate %)', v_state;
    return 'rule_failed:apply';
  end;
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. Pull: the two server-owned tables ride along (same cursor, no gym_id)
-- ---------------------------------------------------------------------------
-- Same signature as 0035. Rows of desk_customer_links and checkin_requests come
-- as {table: 'desk_customer_links' | 'checkin_requests', row} with times in
-- UTC ms and without membership_id. From a fresh cursor (0) only pending
-- requests come; later, every request that changed (a recorded or expired one
-- too).
create or replace function public.desk_pull(p_desk_id uuid, p_after bigint, p_include_own boolean, p_limit int)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_sql text;
  v_rows jsonb;
  v_through bigint;
  v_after bigint := greatest(coalesce(p_after, 0), 0);
  v_limit int := greatest(1, least(coalesce(p_limit, 1000), 1000));
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    raise exception 'desk is not active' using errcode = '28000';
  end if;

  select string_agg(
           format('select %L::text as tbl, to_jsonb(t) as r, t.server_seq as seq, t.desk_id as did '
                  'from public.%I t where t.gym_id = $1 and t.server_seq > $2',
                  m.name, 'desk_' || m.name),
           ' union all ' order by m.ord, m.name)
    into v_sql
    from private.desk_tables() m;

  v_sql := v_sql ||
    ' union all select ''desk_customer_links'', jsonb_build_object(''id'', l.id, ''customer_id'', l.customer_id, '
    '''linked_at'', (extract(epoch from l.linked_at) * 1000)::bigint, '
    '''unlinked_at'', (extract(epoch from l.unlinked_at) * 1000)::bigint, ''server_seq'', l.server_seq), '
    'l.server_seq, null::uuid '
    'from public.desk_customer_links l where l.gym_id = $1 and l.server_seq > $2'
    ' union all select ''checkin_requests'', jsonb_build_object(''id'', q.id, ''customer_id'', q.customer_id, '
    '''at'', (extract(epoch from q.at) * 1000)::bigint, ''business_date'', q.business_date, '
    '''hint'', q.hint, ''status'', q.status, '
    '''recorded_at'', (extract(epoch from q.recorded_at) * 1000)::bigint, ''server_seq'', q.server_seq), '
    'q.server_seq, null::uuid '
    'from public.checkin_requests q where q.gym_id = $1 and q.server_seq > $2 '
    'and (q.status = ''pending'' or $2 > 0)';

  v_sql :=
    'with c as (' || v_sql || '), '
    'w as (select * from c order by seq limit $3) '
    'select coalesce(jsonb_agg(jsonb_build_object(''table'', tbl, ''row'', '
    'r - ''gym_id'' - ''desk_id'' - ''received_at'') order by seq) '
    'filter (where $5 or did is distinct from $4), ''[]''::jsonb), coalesce(max(seq), $2) from w';

  execute v_sql into v_rows, v_through
    using v_gym, v_after, v_limit, p_desk_id, coalesce(p_include_own, false);
  return jsonb_build_object('rows', v_rows, 'through', v_through);
end;
$$;

-- ---------------------------------------------------------------------------
-- 9. Cron: expiry, the pending alert, the far heuristic (in the hourly desk job)
-- ---------------------------------------------------------------------------

-- Requests pending for more than 2 days become `expired`, with ONE
-- app_checkin_pending alert per gym per UTC day (a count, no names; later
-- expiries of the same day add to its count). A request whose customer was
-- checked in at the desk that day is expired without counting.
-- app_checkin_far (§6.14): more than 3 recorded app requests of one customer in
-- 7 days, none of them with another check-in of the gym within 5 minutes
-- before or after; once per customer a week; off when the owner switched it off.
create function private.desk_app_checkin_check()
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
  r record;
begin
  for r in
    with e as (
      update public.checkin_requests q
         set status = 'expired'
       where q.status = 'pending' and q.at < now() - interval '2 days'
      returning q.gym_id, q.customer_id, q.business_date
    )
    select e.gym_id, count(*)::bigint as n
      from e
     where not exists (
       select 1 from public.desk_check_ins c
        where c.gym_id = e.gym_id and c.customer_id = e.customer_id
          and c.business_date = e.business_date and c.result in ('ok', 'override')
          and not exists (
            select 1 from public.desk_check_in_voids v
             where v.gym_id = c.gym_id and v.check_in_id = c.id))
     group by e.gym_id
  loop
    update public.gym_alerts a
       set amount = coalesce(a.amount, 0) + r.n, seen_at = null
     where a.id = (
       select x.id from public.gym_alerts x
        where x.gym_id = r.gym_id and x.kind = 'app_checkin_pending'
          and x.at >= date_trunc('day', now() at time zone 'UTC') at time zone 'UTC'
        order by x.id desc limit 1);
    if not found then
      perform private.desk_alert(r.gym_id, 'app_checkin_pending', null, r.n, null, '{}'::jsonb);
    end if;
    v_n := v_n + r.n;
  end loop;

  insert into public.gym_alerts (gym_id, kind, amount, refs)
  select f.gym_id, 'app_checkin_far', f.n,
         jsonb_build_object('customer_id', f.customer_id, 'membership_id', f.membership_id)
    from (
      select q.gym_id, q.customer_id, (array_agg(q.membership_id))[1] as membership_id, count(*) as n
        from public.checkin_requests q
        join public.desk_check_ins a on a.gym_id = q.gym_id and a.request_id = q.id
       where q.status = 'recorded' and q.at > now() - interval '7 days'
         and not exists (
           select 1 from public.desk_check_ins o
            where o.gym_id = a.gym_id and o.id <> a.id
              and abs(o."at" - a."at") <= 300000
              and not exists (
                select 1 from public.desk_check_in_voids v
                 where v.gym_id = o.gym_id and v.check_in_id = o.id))
       group by q.gym_id, q.customer_id
      having count(*) > 3
    ) f
   where coalesce((select k.far_alert from public.gym_checkin_codes k where k.gym_id = f.gym_id), true)
     and not exists (
       select 1 from public.gym_alerts x
        where x.gym_id = f.gym_id and x.kind = 'app_checkin_far'
          and x.refs->>'customer_id' = f.customer_id
          and x.at > now() - interval '7 days');
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.gym_card_attempts where at < now() - interval '7 days';
  delete from public.desk_link_codes where expires_at < now() - interval '7 days';
  return v_n;
end;
$$;

-- 0035 body + the app check-in job, so the one hourly desk job does both.
create or replace function private.desk_silent_check()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n bigint;
begin
  insert into public.gym_alerts (gym_id, kind, reason, refs)
  select d.gym_id, 'desk_silent',
         to_char(coalesce(d.last_seen_at, d.paired_at) at time zone 'UTC', 'YYYY-MM-DD HH24:MI "UTC"'),
         jsonb_build_object('desk_id', d.id)
    from public.gym_desks d
   where d.status = 'active'
     and coalesce(d.last_seen_at, d.paired_at) < now() - interval '24 hours'
     and not exists (
       select 1 from public.gym_alerts a
        where a.gym_id = d.gym_id and a.kind = 'desk_silent'
          and a.refs->>'desk_id' = d.id::text
          and a.at > now() - interval '24 hours'
     );
  get diagnostics v_n = row_count;
  perform private.desk_app_checkin_check();
  return v_n;
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. Grants
-- ---------------------------------------------------------------------------
revoke all on function
  private.owns_membership(uuid), private.card_server_seq(), private.desk_card_summary(uuid, text, date),
  private.card_code(text), private.card_person(), private.desk_app_checkin_check()
  from public, anon, authenticated;
grant execute on function private.owns_membership(uuid) to authenticated;

revoke all on function
  public.desk_link_code_create(uuid, text), public.link_gym_card(text),
  public.unlink_gym_card(uuid, text), public.my_gym_card(uuid), public.checkin_request(text),
  public.checkin_code_rotate(uuid), public.checkin_code_print(uuid), public.checkin_far_alert_set(uuid, boolean)
  from public, anon, authenticated;

grant execute on function public.desk_link_code_create(uuid, text) to service_role;
grant execute on function
  public.link_gym_card(text), public.unlink_gym_card(uuid, text), public.my_gym_card(uuid),
  public.checkin_request(text), public.checkin_code_rotate(uuid), public.checkin_code_print(uuid),
  public.checkin_far_alert_set(uuid, boolean)
  to authenticated;
