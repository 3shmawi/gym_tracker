-- Azm member requests D1a: renew by transfer and freeze from the app
-- (docs/designs/member_requests.md, D1a: server; the app is D1b).
--
-- * `gym_pay_options`: how the owner is paid by transfer (InstaPay handle or
--   link, a wallet number, a short note) and the two switches.
-- * `member_requests`: one server-owned table for both kinds (`renew`,
--   `freeze`). The member creates and cancels through definer RPCs; the owner
--   (web) and desk staff with `requests` (desk_api, online) decide through ONE
--   transition function; the desk applies an accepted request as a normal
--   subscription sale or freeze and the server marks it `done` when that tx
--   arrives. The desk pulls the table like `checkin_requests`.
-- * Privacy: `payer` and `reference` are nulled 90 days after the request
--   closes and the row is deleted after a year (`desk_purge`). They never go
--   into an alert, a log or analytics.
--
-- Rules of this file
--   * Both tables have RLS on, no policy, and no grant for anon or
--     authenticated: every access is through the functions below.
--   * Every function sets search_path = '' and uses qualified names.
--   * Failures the client can act on are RETURNED as {ok:false, error:<code>};
--     authorization problems (no account, anonymous session, not the owner of
--     the gym) are raised as 42501.
--   * Re-created functions start from their newest body: desk_pull (0039),
--     desk_apply_tx and desk_try_apply (0039), desk_silent_check (0047),
--     desk_purge (0047), push_claim (0047).

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------

create table public.gym_pay_options (
  gym_id uuid primary key references public.gyms (id) on delete cascade,
  -- a handle, or a link that starts with https://ipn.eg/ (only those are clickable)
  instapay text check (
    instapay is null
    or instapay ~ '^[A-Za-z0-9._@-]{3,80}$'
    or (char_length(instapay) <= 80 and instapay ~ '^https://ipn\.eg/[A-Za-z0-9._~/?=&%@+:#-]*$')),
  wallet text check (wallet is null or wallet ~ '^01[0-9]{9}$'),
  note text check (note is null or char_length(note) between 1 and 200),
  renew_enabled boolean not null default false,
  freeze_enabled boolean not null default false,
  updated_at timestamptz not null default now()
);

create table public.member_requests (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null references public.gyms (id) on delete cascade,
  customer_id text not null check (char_length(customer_id) between 1 and 64),
  membership_id uuid not null references public.memberships (id) on delete cascade,
  person_id uuid not null references public.people (id) on delete cascade,
  kind text not null check (kind in ('renew', 'freeze')),
  status text not null default 'pending' check (status in (
    'pending', 'checking', 'accepted', 'declined', 'cancelled', 'expired', 'done', 'failed', 'closed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- set exactly when the status is final
  closed_at timestamptz,
  server_seq bigint not null check (server_seq > 0),
  -- renewal
  package_id text check (char_length(package_id) between 1 and 64),
  package_name text check (char_length(package_name) between 1 and 80),
  price bigint check (price between 0 and 50000000),
  method text check (method in ('transfer', 'wallet')),
  payer text check (char_length(payer) between 1 and 60),
  reference text check (reference ~ '^[A-Za-z0-9-]{1,40}$'),
  -- freeze
  subscription_id text check (char_length(subscription_id) between 1 and 64),
  reason text check (char_length(reason) between 1 and 200),
  -- decision
  decided_by text check (char_length(decided_by) between 1 and 80),
  decided_at timestamptz,
  decline_reason text check (char_length(decline_reason) between 1 and 200),
  checking_note text check (char_length(checking_note) between 1 and 200),
  fail_code text check (fail_code in (
    'price_changed', 'package_unavailable', 'renewed_meanwhile', 'not_active', 'freeze_limit', 'customer_gone')),
  close_note text check (char_length(close_note) between 1 and 200),
  done_at timestamptz,
  notify_pending boolean not null default false,
  -- the member push queue (member_request_claim) and the one stuck alert
  notify_claimed_at timestamptz,
  stuck_alerted_at timestamptz,
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  constraint member_requests_final_closed check (
    (status in ('declined', 'cancelled', 'expired', 'done', 'closed')) = (closed_at is not null)),
  -- payer is only null once the request is closed (the 90-day purge)
  constraint member_requests_renew_shape check (
    kind <> 'renew'
    or (package_id is not null and package_name is not null and price is not null and method is not null
        and (payer is not null or closed_at is not null)
        and subscription_id is null and reason is null)),
  constraint member_requests_freeze_shape check (
    kind <> 'freeze'
    or (subscription_id is not null
        and package_id is null and package_name is null and price is null and method is null
        and payer is null and reference is null)),
  constraint member_requests_decline_text check (status <> 'declined' or decline_reason is not null),
  constraint member_requests_fail_code check ((status = 'failed') = (fail_code is not null) or status = 'closed')
);
create index member_requests_seq_idx on public.member_requests (gym_id, server_seq);
create index member_requests_membership_idx on public.member_requests (membership_id, created_at);
create index member_requests_open_idx on public.member_requests (gym_id, status)
  where status in ('pending', 'checking', 'accepted');
create index member_requests_reference_idx on public.member_requests (gym_id, reference)
  where reference is not null;
create index member_requests_person_idx on public.member_requests (person_id, created_at);

alter table public.gym_pay_options enable row level security;
revoke all on table public.gym_pay_options from anon, authenticated;
alter table public.member_requests enable row level security;
revoke all on table public.member_requests from anon, authenticated;

-- server_seq: the same per-gym counter as the other server-owned tables. An
-- update only takes a number when a column the desk pulls changes (the push
-- queue and stuck-alert bookkeeping do not).
create trigger member_requests_seq_insert
  before insert on public.member_requests
  for each row execute function private.card_server_seq();
create trigger member_requests_seq_update
  before update on public.member_requests
  for each row
  when (row(old.status, old.checking_note, old.decline_reason, old.fail_code, old.close_note,
            old.decided_by, old.decided_at, old.done_at, old.closed_at, old.payer, old.reference)
        is distinct from
        row(new.status, new.checking_note, new.decline_reason, new.fail_code, new.close_note,
            new.decided_by, new.decided_at, new.done_at, new.closed_at, new.payer, new.reference))
  execute function private.card_server_seq();

-- The desk's mirror: the request that an applied subscription or freeze answers.
alter table public.desk_subscription_events
  add column request_id text check (request_id is null or char_length(request_id) <= 64);

-- The last guard against a double apply (a desk that lost its local mark).
create unique index desk_subscriptions_app_source_idx
  on public.desk_subscriptions (gym_id, source_id) where source = 'app';
create unique index desk_subscription_events_request_idx
  on public.desk_subscription_events (gym_id, request_id) where request_id is not null;

-- The alert kind (all 21 kinds of 0047 plus `member_request`).
alter table public.gym_alerts drop constraint gym_alerts_kind_check;
alter table public.gym_alerts add constraint gym_alerts_kind_check check (kind in (
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
  'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
  'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary', 'member_request'
));

-- ---------------------------------------------------------------------------
-- 2. Helpers (private)
-- ---------------------------------------------------------------------------

-- Cleans one line of text typed by a person: removes control, bidi and
-- zero-width characters, turns tabs and line breaks into spaces, trims spaces.
-- NULL when the input is NULL or the clean text is shorter than p_min or longer
-- than p_max code points.
create function private.request_clean(p_text text, p_min int, p_max int)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text;
begin
  if p_text is null then
    return null;
  end if;
  v := regexp_replace(p_text, E'[\t\r\n]', ' ', 'g');
  v := regexp_replace(
    v,
    E'[\u0001-\u0008\u000B-\u001F\u007F-\u009F\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
    '', 'g');
  v := regexp_replace(v, '^ +| +$', '', 'g');
  if char_length(v) < p_min or char_length(v) > p_max then
    return null;
  end if;
  return v;
end;
$$;

-- The caller's active card: the link, the membership and the person. No row
-- when the caller has no linked, active trainee membership at the gym (the
-- same rules as my_gym_card).
create function private.card_link(p_gym uuid)
returns table (customer_id text, membership_id uuid, person_id uuid)
language sql
stable
set search_path = ''
as $$
  select l.customer_id, m.id, m.person_id
    from public.desk_customer_links l
    join public.memberships m on m.id = l.membership_id
    join public.gyms g on g.id = l.gym_id
   where l.gym_id = p_gym and l.unlinked_at is null
     and m.person_id = private.card_person() and m.role = 'trainee' and m.status = 'active'
     and g.deleted_at is null
$$;

-- The subscription the card shows (the desk_card_summary rule) with its id:
-- {id, package, end_date, sessions_left, status}, or NULL when there is none.
create function private.desk_card_current(p_gym uuid, p_customer text, p_today date)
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
      'id', s.id, 'package', s.pkg_name, 'end_date', v_end, 'sessions_left', v_left, 'status', v_status);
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

-- The one transition function (design R5, R6): the owner's RPC and the desk's
-- service-role RPC both call it. It takes the gym lock, then answers
-- {ok:true} or {ok:false, error}. Decisions are `accept`, `decline` and
-- `checking`; decline and checking need a text (1-200 characters once clean).
--   pending, checking -> accepted | declined | checking
--   accepted, declined, done, failed -> already_decided for accept and decline
--   anything final (or checking on a decided one) -> not_open
create function private.request_decide(p_gym uuid, p_id uuid, p_decision text, p_text text, p_by text)
returns jsonb
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_r public.member_requests;
  v_text text;
begin
  if p_decision is null or p_decision not in ('accept', 'decline', 'checking') then
    raise exception 'invalid decision' using errcode = '22023';
  end if;
  perform private.lock_gym(p_gym);
  select r.* into v_r from public.member_requests r where r.id = p_id and r.gym_id = p_gym for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;

  if v_r.status in ('accepted', 'declined', 'done', 'failed') then
    return jsonb_build_object('ok', false, 'error',
      case when p_decision = 'checking' then 'not_open' else 'already_decided' end);
  elsif v_r.status not in ('pending', 'checking') then
    return jsonb_build_object('ok', false, 'error', 'not_open');
  end if;

  if p_decision in ('decline', 'checking') then
    v_text := private.request_clean(p_text, 1, 200);
    if v_text is null then
      return jsonb_build_object('ok', false, 'error', 'bad_text');
    end if;
  end if;

  if p_decision = 'accept' then
    update public.member_requests
       set status = 'accepted', decided_by = p_by, decided_at = now(), updated_at = now(),
           notify_pending = true, notify_claimed_at = null
     where id = v_r.id;
  elsif p_decision = 'decline' then
    update public.member_requests
       set status = 'declined', decline_reason = v_text, decided_by = p_by, decided_at = now(),
           updated_at = now(), closed_at = now(), notify_pending = true, notify_claimed_at = null
     where id = v_r.id;
  else
    update public.member_requests
       set status = 'checking', checking_note = v_text, updated_at = now()
     where id = v_r.id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The owner's pay options
-- ---------------------------------------------------------------------------

-- {instapay, wallet, note, renew_enabled, freeze_enabled, updated_at}; the
-- defaults when the owner has not set anything.
create function public.gym_pay_options_get(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v public.gym_pay_options;
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select o.* into v from public.gym_pay_options o where o.gym_id = p_gym_id;
  if not found then
    return jsonb_build_object('instapay', null, 'wallet', null, 'note', null,
      'renew_enabled', false, 'freeze_enabled', false, 'updated_at', null);
  end if;
  return jsonb_build_object('instapay', v.instapay, 'wallet', v.wallet, 'note', v.note,
    'renew_enabled', v.renew_enabled, 'freeze_enabled', v.freeze_enabled, 'updated_at', v.updated_at);
end;
$$;

-- Saves the options. Blank text means "not set". Errors: bad_instapay,
-- bad_wallet, bad_note, bad_switch.
create function public.gym_pay_options_set(
  p_gym_id uuid, p_instapay text, p_wallet text, p_note text, p_renew_enabled boolean, p_freeze_enabled boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_instapay text;
  v_wallet text;
  v_note text;
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_renew_enabled is null or p_freeze_enabled is null then
    return jsonb_build_object('ok', false, 'error', 'bad_switch');
  end if;

  if p_instapay is not null and btrim(p_instapay) <> '' then
    v_instapay := btrim(p_instapay);
    if not (v_instapay ~ '^[A-Za-z0-9._@-]{3,80}$'
            or (char_length(v_instapay) <= 80 and v_instapay ~ '^https://ipn\.eg/[A-Za-z0-9._~/?=&%@+:#-]*$')) then
      return jsonb_build_object('ok', false, 'error', 'bad_instapay');
    end if;
  end if;
  if p_wallet is not null and btrim(p_wallet) <> '' then
    v_wallet := btrim(p_wallet);
    if v_wallet !~ '^01[0-9]{9}$' then
      return jsonb_build_object('ok', false, 'error', 'bad_wallet');
    end if;
  end if;
  if p_note is not null and btrim(p_note) <> '' then
    v_note := private.request_clean(p_note, 0, 200);
    if v_note is null then
      return jsonb_build_object('ok', false, 'error', 'bad_note');
    end if;
    v_note := nullif(v_note, '');
  end if;

  perform private.lock_gym(p_gym_id);
  insert into public.gym_pay_options (gym_id, instapay, wallet, note, renew_enabled, freeze_enabled, updated_at)
  values (p_gym_id, v_instapay, v_wallet, v_note, p_renew_enabled, p_freeze_enabled, now())
  on conflict (gym_id) do update
     set instapay = excluded.instapay, wallet = excluded.wallet, note = excluded.note,
         renew_enabled = excluded.renew_enabled, freeze_enabled = excluded.freeze_enabled,
         updated_at = now();
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The member's RPCs
-- ---------------------------------------------------------------------------

-- What the member may do at this gym and how to pay:
--   {ok:true, renew_enabled, freeze_enabled, instapay, wallet, note,
--    packages:[{id, name, price, days, sessions}]}
--   {ok:false, error:'no_card'}
-- `renew_enabled` is true only when the owner turned it on and set at least one
-- way to pay; the packages (active, not private) come only then.
create function public.my_gym_pay_options(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_l record;
  v_o public.gym_pay_options;
  v_renew boolean;
begin
  select * into v_l from private.card_link(p_gym_id);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'no_card');
  end if;
  select o.* into v_o from public.gym_pay_options o where o.gym_id = p_gym_id;
  if not found then
    return jsonb_build_object('ok', true, 'renew_enabled', false, 'freeze_enabled', false,
      'instapay', null, 'wallet', null, 'note', null, 'packages', '[]'::jsonb);
  end if;
  v_renew := v_o.renew_enabled and (v_o.instapay is not null or v_o.wallet is not null);
  return jsonb_build_object(
    'ok', true,
    'renew_enabled', v_renew,
    'freeze_enabled', v_o.freeze_enabled,
    'instapay', case when v_renew then v_o.instapay end,
    'wallet', case when v_renew then v_o.wallet end,
    'note', case when v_renew then v_o.note end,
    'packages', case when v_renew then coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.list_price,
                                          'days', p.days, 'sessions', p.sessions)
                       order by p.list_price, p.name, p.id)
        from public.desk_packages p
       where p.gym_id = p_gym_id and p.active = 1 and p.private = 0), '[]'::jsonb)
      else '[]'::jsonb end);
end;
$$;

-- A member's request (design R3, R4, R9). The payload holds ids and the member's
-- own text only; the server fills the package name, the price and the
-- subscription.
--   renew:  {package_id, method: 'instapay' | 'wallet', payer, reference}
--   freeze: {reason}
--   {ok:true, id} | {ok:false, error: no_card | not_enabled | limit_open | limit_daily
--     | package_unavailable | bad_method | bad_payer | bad_reference | bad_reason | not_active}
create function public.member_request_create(p_gym_id uuid, p_kind text, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_user uuid := auth.uid();
  v_l record;
  v_o public.gym_pay_options;
  v_payload jsonb := case when jsonb_typeof(p_payload) = 'object' then p_payload else '{}'::jsonb end;
  v_pkg public.desk_packages;
  v_method text;
  v_payer text;
  v_reference text;
  v_reason text;
  v_sub jsonb;
  v_today date;
  v_id uuid;
begin
  if p_kind is null or p_kind not in ('renew', 'freeze') then
    raise exception 'invalid kind' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('member_request:' || v_user::text, 0));

  select * into v_l from private.card_link(p_gym_id);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'no_card');
  end if;

  perform private.lock_gym(p_gym_id);
  select o.* into v_o from public.gym_pay_options o where o.gym_id = p_gym_id;
  if not found
     or (p_kind = 'renew' and not (v_o.renew_enabled and (v_o.instapay is not null or v_o.wallet is not null)))
     or (p_kind = 'freeze' and not v_o.freeze_enabled) then
    return jsonb_build_object('ok', false, 'error', 'not_enabled');
  end if;

  if p_kind = 'renew' then
    v_method := case when jsonb_typeof(v_payload->'method') = 'string' then v_payload->>'method' end;
    if v_method is null or v_method not in ('instapay', 'wallet')
       or (v_method = 'instapay' and v_o.instapay is null)
       or (v_method = 'wallet' and v_o.wallet is null) then
      return jsonb_build_object('ok', false, 'error', 'bad_method');
    end if;
    v_payer := case when jsonb_typeof(v_payload->'payer') = 'string'
                    then private.request_clean(v_payload->>'payer', 1, 60) end;
    if v_payer is null then
      return jsonb_build_object('ok', false, 'error', 'bad_payer');
    end if;
    if v_payload->'reference' is not null and jsonb_typeof(v_payload->'reference') <> 'null' then
      if jsonb_typeof(v_payload->'reference') <> 'string' then
        return jsonb_build_object('ok', false, 'error', 'bad_reference');
      end if;
      v_reference := btrim(v_payload->>'reference');
      if v_reference = '' then
        v_reference := null;
      elsif v_reference !~ '^[A-Za-z0-9-]{1,40}$' then
        return jsonb_build_object('ok', false, 'error', 'bad_reference');
      end if;
    end if;
    if jsonb_typeof(v_payload->'package_id') = 'string' then
      select p.* into v_pkg from public.desk_packages p
       where p.gym_id = p_gym_id and p.id = v_payload->>'package_id' and p.active = 1 and p.private = 0;
    end if;
    if v_pkg.id is null then
      return jsonb_build_object('ok', false, 'error', 'package_unavailable');
    end if;
  else
    if v_payload->'reason' is not null and jsonb_typeof(v_payload->'reason') <> 'null' then
      if jsonb_typeof(v_payload->'reason') <> 'string' then
        return jsonb_build_object('ok', false, 'error', 'bad_reason');
      end if;
      v_reason := private.request_clean(v_payload->>'reason', 0, 200);
      if v_reason is null then
        return jsonb_build_object('ok', false, 'error', 'bad_reason');
      end if;
      v_reason := nullif(v_reason, '');
    end if;
    v_today := (now() at time zone private.desk_zone(p_gym_id))::date;
    v_sub := private.desk_card_current(p_gym_id, v_l.customer_id, v_today);
    if v_sub is null or v_sub->>'status' <> 'active' then
      return jsonb_build_object('ok', false, 'error', 'not_active');
    end if;
  end if;

  if exists (
       select 1 from public.member_requests q
        where q.membership_id = v_l.membership_id and q.kind = p_kind
          and q.status in ('pending', 'checking', 'accepted')) then
    return jsonb_build_object('ok', false, 'error', 'limit_open');
  end if;
  if (select count(*) from public.member_requests q
       where q.membership_id = v_l.membership_id and q.created_at > now() - interval '24 hours') >= 5 then
    return jsonb_build_object('ok', false, 'error', 'limit_daily');
  end if;

  if p_kind = 'renew' then
    insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind,
      package_id, package_name, price, method, payer, reference)
    values (p_gym_id, v_l.customer_id, v_l.membership_id, v_l.person_id, 'renew',
      v_pkg.id, v_pkg.name, v_pkg.list_price, case v_method when 'wallet' then 'wallet' else 'transfer' end,
      v_payer, v_reference)
    returning id into v_id;
    perform private.desk_alert(p_gym_id, 'member_request', null, v_pkg.list_price, null,
      jsonb_build_object('request_id', v_id, 'kind', 'renew'));
  else
    insert into public.member_requests (gym_id, customer_id, membership_id, person_id, kind,
      subscription_id, reason)
    values (p_gym_id, v_l.customer_id, v_l.membership_id, v_l.person_id, 'freeze',
      v_sub->>'id', v_reason)
    returning id into v_id;
    perform private.desk_alert(p_gym_id, 'member_request', null, null, null,
      jsonb_build_object('request_id', v_id, 'kind', 'freeze'));
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- The requester withdraws a request that is still pending or being checked.
--   {ok:true} | {ok:false, error: not_found | not_open}
create function public.member_request_cancel(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_gym uuid;
  v_r public.member_requests;
begin
  perform pg_advisory_xact_lock(hashtextextended('member_request:' || auth.uid()::text, 0));
  select r.gym_id into v_gym from public.member_requests r where r.id = p_id and r.person_id = v_person;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform private.lock_gym(v_gym);
  select r.* into v_r from public.member_requests r where r.id = p_id and r.person_id = v_person for update;
  if v_r.status not in ('pending', 'checking') then
    return jsonb_build_object('ok', false, 'error', 'not_open');
  end if;
  update public.member_requests
     set status = 'cancelled', closed_at = now(), updated_at = now(), notify_pending = false
   where id = v_r.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- The caller's last 20 requests at the gym, newest first. Never the owner's
-- close note, the payer or the reference.
create function public.my_member_requests(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', q.id, 'kind', q.kind, 'status', q.status, 'package_name', q.package_name,
             'price', q.price, 'created_at', q.created_at, 'updated_at', q.updated_at,
             'decided_at', q.decided_at, 'done_at', q.done_at, 'closed_at', q.closed_at,
             'decline_reason', q.decline_reason, 'checking_note', q.checking_note,
             'fail_code', q.fail_code)
           order by q.created_at desc, q.id)
      from (
        select r.* from public.member_requests r
         where r.gym_id = p_gym_id and r.person_id = v_person
         order by r.created_at desc, r.id
         limit 20) q), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. The owner's RPCs
-- ---------------------------------------------------------------------------

-- Pages of 20, newest first. p_filter: open (not closed yet, `failed` too),
-- closed, all. p_before: the created_at of the last row of the page before.
-- Each item has the customer's name and phone as the desk knows them, the payer
-- and reference, and reference_seen_on (the date, in the gym's zone, of the
-- latest OTHER request of the gym with the same reference in the last 12
-- months, else null). {items:[...], more:boolean}
create function public.member_requests_list(p_gym_id uuid, p_filter text default 'open', p_before timestamptz default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_zone text;
  v_items jsonb;
  v_n int;
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id)
     or not exists (select 1 from public.gyms g where g.id = p_gym_id and g.deleted_at is null) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_filter is null or p_filter not in ('open', 'closed', 'all') then
    raise exception 'invalid filter' using errcode = '22023';
  end if;
  v_zone := private.desk_zone(p_gym_id);

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', q.id, 'kind', q.kind, 'status', q.status,
           'created_at', q.created_at, 'updated_at', q.updated_at, 'closed_at', q.closed_at,
           'customer_id', q.customer_id, 'name', c.name, 'phone', c.phone,
           'package_name', q.package_name, 'price', q.price, 'method', q.method,
           'payer', q.payer, 'reference', q.reference,
           'reference_seen_on', (
             select (max(o.created_at) at time zone v_zone)::date
               from public.member_requests o
              where q.reference is not null and o.gym_id = q.gym_id and o.id <> q.id
                and upper(o.reference) = upper(q.reference)
                and o.created_at > now() - interval '12 months'),
           'subscription_id', q.subscription_id, 'reason', q.reason,
           'decided_by', q.decided_by, 'decided_at', q.decided_at,
           'decline_reason', q.decline_reason, 'checking_note', q.checking_note,
           'fail_code', q.fail_code, 'close_note', q.close_note, 'done_at', q.done_at)
           order by q.created_at desc, q.id), '[]'::jsonb),
         count(*)
    into v_items, v_n
    from (
      select r.* from public.member_requests r
       where r.gym_id = p_gym_id
         and (p_filter = 'all' or (p_filter = 'open') = (r.closed_at is null))
         and (p_before is null or r.created_at < p_before)
       order by r.created_at desc, r.id
       limit 21) q
    left join public.desk_customers c on c.gym_id = q.gym_id and c.id = q.customer_id;
  -- the 21st row only says there is more
  if v_n > 20 then
    v_items := v_items - 20;
  end if;
  return jsonb_build_object('items', v_items, 'more', v_n > 20);
end;
$$;

-- The nav badge: requests that are not closed yet.
create function public.member_requests_open_count(p_gym_id uuid)
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_gym_id is null or auth.uid() is null or not private.is_permanent()
     or not private.i_own(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return (select count(*)::int from public.member_requests r
           where r.gym_id = p_gym_id and r.closed_at is null);
end;
$$;

-- The owner decides on the web: accept, decline or checking (design R5, R6).
-- A request that is not the caller's gym, or does not exist, is `not_found`.
--   {ok:true} | {ok:false, error: not_found | already_decided | not_open | bad_text}
create function public.member_request_decide(p_id uuid, p_decision text, p_text text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  if auth.uid() is null or not private.is_permanent() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select r.gym_id into v_gym from public.member_requests r where r.id = p_id;
  if not found or not private.i_own(v_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return private.request_decide(v_gym, p_id, p_decision, p_text, 'owner');
end;
$$;

-- The owner resolves an accepted or failed request by hand, with a note.
--   {ok:true} | {ok:false, error: not_found | not_open | bad_text}
create function public.member_request_close(p_id uuid, p_note text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_r public.member_requests;
  v_note text;
begin
  if auth.uid() is null or not private.is_permanent() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select r.gym_id into v_gym from public.member_requests r where r.id = p_id;
  if not found or not private.i_own(v_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform private.lock_gym(v_gym);
  select r.* into v_r from public.member_requests r where r.id = p_id and r.gym_id = v_gym for update;
  if v_r.status not in ('accepted', 'failed') then
    return jsonb_build_object('ok', false, 'error', 'not_open');
  end if;
  v_note := private.request_clean(p_note, 1, 200);
  if v_note is null then
    return jsonb_build_object('ok', false, 'error', 'bad_text');
  end if;
  update public.member_requests
     set status = 'closed', close_note = v_note, closed_at = now(), updated_at = now(), notify_pending = false
   where id = v_r.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. The desk's online routes (desk_api, service role only)
-- ---------------------------------------------------------------------------

-- Staff of the desk decide: decided_by is `desk:<staff_id>`. The desk checks the
-- staff member's permissions; the server checks the desk and the gym.
create function public.desk_request_decide(p_desk_id uuid, p_staff_id text, p_id uuid, p_decision text, p_text text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    raise exception 'desk is not active' using errcode = '28000';
  end if;
  if p_staff_id is null or p_staff_id !~ '^[0-9a-fA-F-]{36}$' then
    return jsonb_build_object('ok', false, 'error', 'bad_text');
  end if;
  return private.request_decide(v_gym, p_id, p_decision, p_text, 'desk:' || lower(p_staff_id));
end;
$$;

-- The desk could not apply an accepted request: it becomes `failed` (the member
-- is told). Asking again for a failed request with the same code is fine.
--   {ok:true} | {ok:false, error: not_found | not_open | bad_text}
create function public.desk_request_failed(p_desk_id uuid, p_id uuid, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_r public.member_requests;
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    raise exception 'desk is not active' using errcode = '28000';
  end if;
  if p_code is null or p_code not in (
       'price_changed', 'package_unavailable', 'renewed_meanwhile', 'not_active', 'freeze_limit', 'customer_gone') then
    return jsonb_build_object('ok', false, 'error', 'bad_text');
  end if;
  perform private.lock_gym(v_gym);
  select r.* into v_r from public.member_requests r where r.id = p_id and r.gym_id = v_gym for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_r.status = 'failed' and v_r.fail_code = p_code then
    return jsonb_build_object('ok', true);
  end if;
  if v_r.status <> 'accepted' then
    return jsonb_build_object('ok', false, 'error', 'not_open');
  end if;
  update public.member_requests
     set status = 'failed', fail_code = p_code, updated_at = now(),
         notify_pending = true, notify_claimed_at = null
   where id = v_r.id;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. The member push queue (notify_members, service role only)
-- ---------------------------------------------------------------------------

-- Claims the requests whose member nobody has told yet (accepted, declined,
-- done or failed, decided within a day, gym not deleted, the member still an
-- active trainee) and answers one row per request with every push token of the
-- person. A claim is held for 10 minutes: when the sender dies the request is
-- claimed again after that; member_request_result ends it. Requests that
-- changed again to a state with no text, or that are older than a day, are
-- dropped from the queue.
create function public.member_request_claim(p_limit int default 20)
returns table (
  id uuid,
  gym_id uuid,
  gym_name text,
  kind text,
  status text,
  tokens jsonb
)
language sql
volatile
security definer
set search_path = ''
as $$
  update public.member_requests q
     set notify_pending = false
   where q.notify_pending
     and (q.updated_at < now() - interval '1 day' or q.status not in ('accepted', 'declined', 'done', 'failed'));

  with claimed as (
    update public.member_requests q
       set notify_claimed_at = now()
     where q.id in (
       select x.id from public.member_requests x
         join public.gyms g on g.id = x.gym_id and g.deleted_at is null
        where x.notify_pending
          and (x.notify_claimed_at is null or x.notify_claimed_at < now() - interval '10 minutes')
        order by x.updated_at, x.id
        limit greatest(1, least(coalesce(p_limit, 20), 100))
        for update of x skip locked)
    returning q.id, q.gym_id, q.kind, q.status, q.person_id
  )
  select c.id, c.gym_id, g.name, c.kind, c.status,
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

-- The sender is done with one request: leaves the queue, and the tokens FCM says
-- are dead are removed.
create function public.member_request_result(p_id uuid, p_dead_tokens text[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.member_requests q
     set notify_pending = false
   where q.id = p_id;
  delete from public.push_tokens t
   where t.token = any (coalesce(p_dead_tokens, '{}'::text[]));
$$;

-- ---------------------------------------------------------------------------
-- 8. Sync: apply (R8), the DK002 answer and the pull branch
-- ---------------------------------------------------------------------------

-- 0039 body + R8: a subscriptions insert with source 'app' (source_id = the
-- request), or a frozen event with a request_id, sets the request `done` when it
-- is `accepted` for the same gym, customer and kind. Any other case is a no-op
-- with a warning: a mismatch never blocks the outbox. A second apply of the same
-- request breaks a unique index and raises DK002.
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
  v_con text;
  v_ref text;
  v_cust text;
  v_kind text;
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
      if (v_table = 'subscriptions' and v_row->>'source' = 'app')
         or (v_table = 'subscription_events' and v_row->>'request_id' is not null) then
        begin
          execute format(
            'insert into public.%I select * from jsonb_populate_record(null::public.%I, $1)',
            v_mirror, v_mirror) using v_row;
        exception when unique_violation then
          get stacked diagnostics v_con = constraint_name;
          if v_con in ('desk_subscriptions_app_source_idx', 'desk_subscription_events_request_idx') then
            raise exception 'request applied' using errcode = 'DK002';
          end if;
          raise;
        end;
      else
        execute format(
          'insert into public.%I select * from jsonb_populate_record(null::public.%I, $1)',
          v_mirror, v_mirror) using v_row;
      end if;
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

    -- R8: the member request this tx answers.
    v_ref := null;
    if v_table = 'subscriptions' and v_row->>'source' = 'app' then
      v_ref := v_row->>'source_id';
      v_cust := v_row->>'customer_id';
      v_kind := 'renew';
    elsif v_table = 'subscription_events' and v_row->>'kind' = 'frozen' and v_row->>'request_id' is not null then
      v_ref := v_row->>'request_id';
      v_kind := 'freeze';
      select s.customer_id into v_cust
        from public.desk_subscriptions s
       where s.gym_id = p_gym and s.id = v_row->>'subscription_id';
    end if;
    if v_ref is not null then
      v_n := 0;
      if v_ref ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
        update public.member_requests q
           set status = 'done', done_at = now(), closed_at = now(), updated_at = now(),
               notify_pending = true, notify_claimed_at = null
         where q.id = v_ref::uuid and q.gym_id = p_gym and q.customer_id = v_cust
           and q.kind = v_kind and q.status = 'accepted';
        get diagnostics v_n = row_count;
      end if;
      if v_n = 0 then
        raise warning 'member request not marked done (no matching accepted request)';
      end if;
    end if;

    perform private.desk_row_alerts(p_gym, v_table, v_row);
  end loop;
end;
$$;

-- 0039 body + DK002.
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
    elsif v_state = 'DK002' then
      return 'rule_failed:request_applied';
    end if;
    -- The sqlstate only: the message may hold row data.
    raise warning 'desk apply failed (sqlstate %)', v_state;
    return 'rule_failed:apply';
  end;
end;
$$;

-- 0039 body + the member_requests branch: the columns the desk keeps (no
-- membership, person, push bookkeeping), times in UTC ms. From a fresh cursor
-- (0) only the requests that are not closed come; later, every request that
-- changed.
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
    'and (q.status = ''pending'' or $2 > 0)'
    ' union all select ''member_requests'', jsonb_build_object(''id'', m.id, ''customer_id'', m.customer_id, '
    '''kind'', m.kind, ''status'', m.status, '
    '''created_at'', (extract(epoch from m.created_at) * 1000)::bigint, '
    '''updated_at'', (extract(epoch from m.updated_at) * 1000)::bigint, '
    '''closed_at'', (extract(epoch from m.closed_at) * 1000)::bigint, '
    '''package_id'', m.package_id, ''package_name'', m.package_name, ''price'', m.price, ''method'', m.method, '
    '''payer'', m.payer, ''reference'', m.reference, '
    '''subscription_id'', m.subscription_id, ''reason'', m.reason, '
    '''decided_by'', m.decided_by, '
    '''decided_at'', (extract(epoch from m.decided_at) * 1000)::bigint, '
    '''decline_reason'', m.decline_reason, ''checking_note'', m.checking_note, ''fail_code'', m.fail_code, '
    '''close_note'', m.close_note, '
    '''done_at'', (extract(epoch from m.done_at) * 1000)::bigint, ''server_seq'', m.server_seq), '
    'm.server_seq, null::uuid '
    'from public.member_requests m where m.gym_id = $1 and m.server_seq > $2 '
    'and (m.closed_at is null or $2 > 0)';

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
-- 9. Cron: expiry and the stuck alerts (inside the hourly desk job)
-- ---------------------------------------------------------------------------

-- A request pending for more than 14 days expires. A request being checked for
-- more than 7 days, or accepted and not applied for more than 24 hours, raises
-- ONE more alert (refs.stuck = true; stuck_alerted_at stops a repeat).
-- No names, no payer, no reference in the alert.
create function private.member_request_check()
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
  update public.member_requests q
     set status = 'expired', closed_at = now(), updated_at = now(), notify_pending = false
   where q.status = 'pending' and q.created_at < now() - interval '14 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  for r in
    select q.id, q.gym_id, q.kind, q.price
      from public.member_requests q
     where q.stuck_alerted_at is null
       and ((q.status = 'checking' and q.created_at < now() - interval '7 days')
            or (q.status = 'accepted' and q.decided_at < now() - interval '24 hours'))
     order by q.created_at, q.id
     limit 200
     for update skip locked
  loop
    perform private.desk_alert(r.gym_id, 'member_request', null, r.price, null,
      jsonb_build_object('request_id', r.id, 'kind', r.kind, 'stuck', true));
    update public.member_requests set stuck_alerted_at = now() where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- 0047 body + the member request job.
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
  perform private.weekly_summary_run();
  perform private.member_request_check();
  return v_n;
end;
$$;

-- ---------------------------------------------------------------------------
-- 10. Retention (design R13): the 0047 purge plus the requests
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
  v_n := v_n + v_k;
  -- Weekly summaries: one year.
  delete from public.gym_weekly_summaries where week_start < current_date - 365;
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  -- Member requests: payer and reference go 90 days after the request closed (the
  -- update takes a server_seq, so the desk's copy is nulled at its next pull);
  -- the row goes after a year.
  update public.member_requests
     set payer = null, reference = null, updated_at = now()
   where closed_at < now() - interval '90 days' and (payer is not null or reference is not null);
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;
  delete from public.member_requests where closed_at < now() - interval '1 year';
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

-- ---------------------------------------------------------------------------
-- 11. Web Push: member_request alerts reach the owner only
-- ---------------------------------------------------------------------------
-- The 0047 body (same columns and weekly filter) plus the owner-only rule.
-- `summary` also carries, for a member_request alert, its kind (renew or freeze)
-- and whether it is a stuck one: no name, no payer, no reference.
create or replace function public.push_claim(p_limit int default 200)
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
  lang text,
  summary jsonb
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
         c.at, s.id, s.endpoint, s.p256dh, s.auth, s.lang,
         case c.kind
           when 'weekly_summary' then c.refs
           when 'member_request' then jsonb_build_object('kind', c.refs ->> 'kind', 'stuck', c.refs ? 'stuck')
         end
    from claimed c
    join public.gyms g on g.id = c.gym_id and g.deleted_at is null
    join public.memberships m
      on m.gym_id = c.gym_id
     and m.status = 'active'
     and m.person_id is not null
     and (m.role = 'owner' or (m.role = 'captain' and 'desk_reports' = any (m.staff_permissions)))
     and (c.kind <> 'member_request' or m.role = 'owner')
    join public.push_subscriptions s on s.membership_id = m.id
     and (c.kind <> 'weekly_summary' or s.weekly)
   order by c.at desc, c.id desc, s.id
$$;

-- ---------------------------------------------------------------------------
-- 12. Grants
-- ---------------------------------------------------------------------------

revoke all on function
  private.request_clean(text, int, int), private.card_link(uuid),
  private.desk_card_current(uuid, text, date),
  private.request_decide(uuid, uuid, text, text, text), private.member_request_check()
  from public, anon, authenticated, service_role;

revoke all on function
  public.gym_pay_options_get(uuid), public.gym_pay_options_set(uuid, text, text, text, boolean, boolean),
  public.my_gym_pay_options(uuid), public.member_request_create(uuid, text, jsonb),
  public.member_request_cancel(uuid), public.my_member_requests(uuid),
  public.member_requests_list(uuid, text, timestamptz), public.member_requests_open_count(uuid),
  public.member_request_decide(uuid, text, text), public.member_request_close(uuid, text)
  from public, anon, authenticated;
grant execute on function
  public.gym_pay_options_get(uuid), public.gym_pay_options_set(uuid, text, text, text, boolean, boolean),
  public.my_gym_pay_options(uuid), public.member_request_create(uuid, text, jsonb),
  public.member_request_cancel(uuid), public.my_member_requests(uuid),
  public.member_requests_list(uuid, text, timestamptz), public.member_requests_open_count(uuid),
  public.member_request_decide(uuid, text, text), public.member_request_close(uuid, text)
  to authenticated;

revoke all on function
  public.desk_request_decide(uuid, text, uuid, text, text), public.desk_request_failed(uuid, uuid, text),
  public.member_request_claim(int), public.member_request_result(uuid, text[])
  from public, anon, authenticated;
grant execute on function
  public.desk_request_decide(uuid, text, uuid, text, text), public.desk_request_failed(uuid, uuid, text),
  public.member_request_claim(int), public.member_request_result(uuid, text[])
  to service_role;
