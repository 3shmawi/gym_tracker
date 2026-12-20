-- Online coaching C4a1: coach fees, the server (record only)
-- (docs/designs/online_coaching.md §6.4 "C4a, manual", §9.3, §11.1, D9, D10).
--
--   * coach_fees (one row per client: monthly fee, paid until) and coach_payments (what the
--     coach recorded: amount, method, date, months covered). RLS on, no grants, no policy:
--     every read and write goes through the security definer functions below.
--   * The app sells nothing and shows no way to pay (D10): the client only ever gets a date
--     (my_coach_fee). No price, amount, method or note is sent to the client.
--   * private.coach_fee_recompute: the one place `paid_until` is computed (replay of the
--     non-voided payments of the current stay), used by record, void and set fee.
--   * RPCs: set_coach_fee, record_coach_payment (idempotent by client_key, 200 a day),
--     void_coach_payment, coach_payments_page (keyset), coach_fees_summary, my_coach_fee.
--   * Realtime: kind `fees` on `person:<client>` (realtime_signal takes any kind).
--   * Retention: private.purge_coach_fees() runs from private.purge_coach_threads() (30 days
--     after a client leaves, as threads).
--
-- Docs read 2026-12-20: PostgreSQL 16 date/time functions (`date + interval 'n months'`
-- clamps to the month end: Jan 31 + 1 month = Feb 28/29; make_interval(months => n)),
-- Supabase database functions (security definer with an empty search_path).

-- ---------------------------------------------------------------------------
-- 1. Tables (functions only)
-- ---------------------------------------------------------------------------
create table public.coach_fees (
  membership_id uuid primary key,
  gym_id uuid not null,
  -- Piastres, at most 1,000,000 EGP.
  monthly_fee bigint not null check (monthly_fee between 0 and 100000000),
  currency text not null default 'EGP' check (currency = 'EGP'),
  paid_until date,
  updated_at timestamptz not null default now(),
  foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade
);
create index coach_fees_gym_idx on public.coach_fees (gym_id);

alter table public.coach_fees enable row level security;
revoke all on table public.coach_fees from anon, authenticated;

create table public.coach_payments (
  id uuid primary key default gen_random_uuid(),
  gym_id uuid not null,
  membership_id uuid not null,
  -- The coach web app's idempotency key: a retry answers the stored row.
  client_key uuid not null,
  amount bigint not null check (amount between 1 and 100000000),
  method text not null check (method in ('cash', 'instapay', 'wallet', 'bank', 'other')),
  paid_on date not null,
  covers_months smallint not null check (covers_months between 1 and 12),
  note text check (note is null or char_length(note) <= 200),
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  unique (membership_id, client_key),
  foreign key (gym_id, membership_id) references public.memberships (gym_id, id) on delete cascade
);
create index coach_payments_member_idx
  on public.coach_payments (membership_id, paid_on desc, created_at desc);
create index coach_payments_gym_idx on public.coach_payments (gym_id, created_at);

alter table public.coach_payments enable row level security;
revoke all on table public.coach_payments from anon, authenticated;

-- Both only on a trainee membership of a coaching space (like memberships_coach_only, 0054).
create function private.coach_fees_client_only()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.memberships m
     where m.id = new.membership_id and m.role = 'trainee' and private.is_coach_gym(m.gym_id)
  ) then
    raise exception 'coach_client_only' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.coach_fees_client_only() from public, anon, authenticated;

create trigger coach_fees_client_only
  before insert or update on public.coach_fees
  for each row execute function private.coach_fees_client_only();
create trigger coach_payments_client_only
  before insert or update on public.coach_payments
  for each row execute function private.coach_fees_client_only();

-- ---------------------------------------------------------------------------
-- 2. paid_until: one function for record, void and set fee
-- ---------------------------------------------------------------------------
-- Replays the non-voided payments of the current stay in the order they were made:
-- each one extends from the later of (the previous end, its own date).
create function private.coach_fee_recompute(p_membership uuid)
returns date
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_until date := null;
  p record;
begin
  select * into v_m from public.memberships where id = p_membership;
  if not found then
    return null;
  end if;
  for p in
    select pay.paid_on, pay.covers_months
      from public.coach_payments pay
     where pay.membership_id = p_membership
       and pay.voided_at is null
       and pay.created_at >= v_m.joined_at
     order by pay.paid_on, pay.created_at, pay.id
  loop
    v_until := (greatest(coalesce(v_until, p.paid_on), p.paid_on)
                + make_interval(months => p.covers_months))::date;
  end loop;
  insert into public.coach_fees (membership_id, gym_id, monthly_fee, paid_until)
  values (v_m.id, v_m.gym_id, 0, v_until)
  on conflict (membership_id) do update
    set paid_until = excluded.paid_until, updated_at = now();
  return v_until;
end;
$$;

revoke all on function private.coach_fee_recompute(uuid)
  from public, anon, authenticated, service_role;

-- A fee row written in an earlier stay of a client who came back says nothing about the
-- new stay (its updated_at is older than joined_at): reads treat its date as empty.
create function private.coach_fee_until(p_membership uuid)
returns date
language sql
stable
security definer
set search_path = ''
as $$
  select case when f.updated_at >= m.joined_at then f.paid_until end
    from public.memberships m
    left join public.coach_fees f on f.membership_id = m.id
   where m.id = p_membership
$$;

revoke all on function private.coach_fee_until(uuid)
  from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. set_coach_fee
-- ---------------------------------------------------------------------------
create function public.set_coach_fee(p_membership uuid, p_monthly_fee bigint)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  select * into v_m from public.memberships where id = p_membership;
  if not found or not private.i_own_coach(v_m.gym_id) or not private.coach_can_read(v_m.id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_monthly_fee is null or p_monthly_fee not between 0 and 100000000 then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  insert into public.coach_fees (membership_id, gym_id, monthly_fee)
  values (v_m.id, v_m.gym_id, p_monthly_fee)
  on conflict (membership_id) do update
    set monthly_fee = excluded.monthly_fee, updated_at = now();
  -- Also clears a date left from an earlier stay.
  perform private.coach_fee_recompute(v_m.id);
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. record_coach_payment
-- ---------------------------------------------------------------------------
create function public.record_coach_payment(
  p_membership uuid,
  p_client_key uuid,
  p_amount bigint,
  p_method text,
  p_paid_on date,
  p_covers_months int,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_today date;
  v_note text;
  v_pay public.coach_payments;
  v_id uuid;
  v_until date;
begin
  -- Locks the client's row: one record at a time, so the duplicate check and the limit
  -- count real rows.
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own_coach(v_m.gym_id) or not private.coach_can_read(v_m.id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_today := (now() at time zone private.coach_zone(v_m.gym_id))::date;
  v_note := nullif(regexp_replace(coalesce(p_note, ''), '^\s+|\s+$', '', 'g'), '');
  if p_client_key is null
     or p_amount is null or p_amount not between 1 and 100000000
     or p_method is null or p_method not in ('cash', 'instapay', 'wallet', 'bank', 'other')
     or p_paid_on is null or p_paid_on < v_today - 366 or p_paid_on > v_today + 1
     or p_covers_months is null or p_covers_months not between 1 and 12
     or (v_note is not null and not private.plain_text_ok(v_note, 200)) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;

  select * into v_pay from public.coach_payments
   where membership_id = v_m.id and client_key = p_client_key;
  if found then
    return jsonb_build_object('ok', true, 'id', v_pay.id,
                              'paid_until', private.coach_fee_until(v_m.id), 'duplicate', true);
  end if;

  if (select count(*) from public.coach_payments c
       where c.gym_id = v_m.gym_id and c.created_at > now() - interval '24 hours') >= 200 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  insert into public.coach_payments (
    gym_id, membership_id, client_key, amount, method, paid_on, covers_months, note)
  values (v_m.gym_id, v_m.id, p_client_key, p_amount, p_method, p_paid_on, p_covers_months, v_note)
  returning id into v_id;

  v_until := private.coach_fee_recompute(v_m.id);
  perform public.realtime_signal('person:' || v_m.person_id::text, 'fees');
  return jsonb_build_object('ok', true, 'id', v_id, 'paid_until', v_until);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. void_coach_payment
-- ---------------------------------------------------------------------------
create function public.void_coach_payment(p_payment uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_pay public.coach_payments;
  v_m public.memberships;
  v_until date;
begin
  select * into v_pay from public.coach_payments where id = p_payment for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into v_m from public.memberships where id = v_pay.membership_id;
  if not private.i_own_coach(v_m.gym_id) or not private.coach_can_read(v_m.id)
     or v_pay.created_at < v_m.joined_at then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_pay.voided_at is not null then
    return jsonb_build_object('ok', true, 'duplicate', true,
                              'paid_until', private.coach_fee_until(v_m.id));
  end if;
  update public.coach_payments set voided_at = now() where id = v_pay.id;
  v_until := private.coach_fee_recompute(v_m.id);
  perform public.realtime_signal('person:' || v_m.person_id::text, 'fees');
  return jsonb_build_object('ok', true, 'paid_until', v_until);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. coach_payments_page (keyset, newest first, current stay)
-- ---------------------------------------------------------------------------
create function public.coach_payments_page(
  p_membership uuid,
  p_before_paid_on date default null,
  p_before_created timestamptz default null,
  p_limit int default 50
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_f public.coach_fees;
  v_limit int := greatest(1, least(coalesce(p_limit, 50), 50));
  v_rows jsonb;
  v_n int;
  v_fee jsonb := null;
begin
  select * into v_m from public.memberships where id = p_membership;
  if not found or not private.i_own_coach(v_m.gym_id) or not private.coach_can_read(v_m.id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if (p_before_paid_on is null) <> (p_before_created is null) then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  select * into v_f from public.coach_fees where membership_id = v_m.id;
  if found then
    v_fee := jsonb_build_object('monthly_fee', v_f.monthly_fee,
                                'paid_until', private.coach_fee_until(v_m.id),
                                'currency', v_f.currency);
  end if;

  with page as (
    select c.*
      from public.coach_payments c
     where c.membership_id = v_m.id
       and c.created_at >= v_m.joined_at
       and (p_before_paid_on is null
            or (c.paid_on, c.created_at) < (p_before_paid_on, p_before_created))
     order by c.paid_on desc, c.created_at desc, c.id desc
     limit v_limit + 1
  ), numbered as (
    select p.*, row_number() over (order by p.paid_on desc, p.created_at desc, p.id desc) as rn
      from page p
  )
  select count(*),
         coalesce(jsonb_agg(
           jsonb_build_object(
             'id', n.id, 'amount', n.amount, 'method', n.method, 'paid_on', n.paid_on,
             'covers_months', n.covers_months, 'note', n.note, 'created_at', n.created_at,
             'voided', n.voided_at is not null)
           order by n.rn) filter (where n.rn <= v_limit), '[]'::jsonb)
    into v_n, v_rows
    from numbered n;

  return jsonb_build_object('ok', true, 'fee', v_fee, 'payments', v_rows, 'more', v_n > v_limit);
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. coach_fees_summary (the coach's Payments tab and "Due to renew")
-- ---------------------------------------------------------------------------
create function public.coach_fees_summary(p_gym uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today date;
  v_month_start date;
  v_total bigint;
  v_clients jsonb;
begin
  if p_gym is null or not private.i_own_coach(p_gym) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_today := (now() at time zone private.coach_zone(p_gym))::date;
  v_month_start := date_trunc('month', v_today)::date;

  select coalesce(sum(c.amount), 0) into v_total
    from public.coach_payments c
    join public.memberships m on m.id = c.membership_id
   where c.gym_id = p_gym and c.voided_at is null
     and m.role = 'trainee' and m.status = 'active' and c.created_at >= m.joined_at
     and c.paid_on >= v_month_start
     and c.paid_on < (v_month_start + interval '1 month')::date;

  select coalesce(jsonb_agg(jsonb_build_object(
           'membership_id', x.id, 'monthly_fee', x.monthly_fee, 'paid_until', x.until,
           'state', case when x.until is null then 'none'
                         when x.until < v_today then 'due'
                         when x.until <= v_today + 7 then 'due_soon'
                         else 'paid' end)
           order by x.id), '[]'::jsonb)
    into v_clients
    from (
      select m.id, f.monthly_fee,
             case when f.updated_at >= m.joined_at then f.paid_until end as until
        from public.memberships m
        left join public.coach_fees f on f.membership_id = m.id
       where m.gym_id = p_gym and m.role = 'trainee' and m.status = 'active'
    ) x;

  return jsonb_build_object('ok', true, 'today', v_today, 'month_total', v_total,
                            'clients', v_clients);
end;
$$;

-- ---------------------------------------------------------------------------
-- 8. my_coach_fee (the client: a date and nothing else, D10)
-- ---------------------------------------------------------------------------
create function public.my_coach_fee(p_membership uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  select * into v_m from public.memberships where id = p_membership;
  if not found or v_m.person_id is null
     or v_m.person_id is distinct from private.current_person_id()
     or v_m.role <> 'trainee' or v_m.status <> 'active'
     or not private.is_coach_gym(v_m.gym_id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'paid_until', private.coach_fee_until(v_m.id));
end;
$$;

revoke all on function
  public.set_coach_fee(uuid, bigint),
  public.record_coach_payment(uuid, uuid, bigint, text, date, int, text),
  public.void_coach_payment(uuid),
  public.coach_payments_page(uuid, date, timestamptz, int),
  public.coach_fees_summary(uuid), public.my_coach_fee(uuid)
  from public, anon, authenticated;
grant execute on function
  public.set_coach_fee(uuid, bigint),
  public.record_coach_payment(uuid, uuid, bigint, text, date, int, text),
  public.void_coach_payment(uuid),
  public.coach_payments_page(uuid, date, timestamptz, int),
  public.coach_fees_summary(uuid), public.my_coach_fee(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- 9. Retention
-- ---------------------------------------------------------------------------
-- Fees and payments of a client who left more than 30 days ago (as threads, §9.1, §9.3).
create function private.purge_coach_fees()
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  delete from public.coach_payments p
   using public.memberships m
   where m.id = p.membership_id and m.status <> 'active'
     and m.ended_at < now() - interval '30 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.coach_fees f
   using public.memberships m
   where m.id = f.membership_id and m.status <> 'active'
     and m.ended_at < now() - interval '30 days';
  get diagnostics v_k = row_count;
  return v_n + v_k;
end;
$$;

revoke all on function private.purge_coach_fees()
  from public, anon, authenticated, service_role;

-- 0060 body + the call to purge_coach_fees at its end.
create or replace function private.purge_coach_threads()
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n bigint := 0;
  v_k bigint;
begin
  delete from public.coach_threads t
   using public.memberships m
   where m.id = t.membership_id and m.status <> 'active'
     and m.ended_at < now() - interval '30 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.coach_messages c
   using public.memberships m
   where m.id = c.membership_id and m.status = 'active' and c.created_at < m.joined_at;
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  delete from public.content_reports r where r.created_at < now() - interval '90 days';
  get diagnostics v_k = row_count;
  v_n := v_n + v_k;

  return v_n + private.purge_coach_fees();
end;
$$;

revoke all on function private.purge_coach_threads()
  from public, anon, authenticated, service_role;
