-- Azm Desk W4a: the `desk_reports` permission (5th captain permission), the
-- report and alert RPCs for the dashboard. Design: docs/designs/gym_desk.md
-- §6.4 ("`desk_reports` permission", "Report RPCs"), §6.8, Appendix C.
--
-- * `desk_reports` is independent of the four training permissions. There is
--   no backfill: existing captains keep exactly what they have.
-- * `private.memberships_staff_shape` is NOT redefined: its default stays the
--   four training permissions (the 0031 body has no list that needs the 5th).
-- * The report RPCs read the desk_* mirror tables inside security definer
--   functions. The tables stay closed to `authenticated` (0035).
-- * A captain never gets a customer's name, phone or photo from these RPCs.

-- ---------------------------------------------------------------------------
-- 1. The 5th permission
-- ---------------------------------------------------------------------------
alter table public.memberships drop constraint memberships_staff_shape_ok;

alter table public.memberships
  add constraint memberships_staff_shape_ok check (
    coalesce(
      case when role = 'captain' then
        staff_permissions is not null
        and all_trainees is not null
        and coalesce(array_ndims(staff_permissions), 1) = 1
        and cardinality(staff_permissions) <= 5
        and staff_permissions <@ array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports']::text[]
        and (not ('members_plans' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
        and (not ('members_manage' = any (staff_permissions)) or 'members_view' = any (staff_permissions))
      else
        staff_permissions is null and all_trainees is null
      end,
      false)
  );

-- 0028 definition + the 5th value.
create or replace function private.can(p_gym uuid, p_perm text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports') then
    raise exception 'invalid_permission' using errcode = '22023';
  end if;
  if p_gym is null or not private.is_permanent() then
    return false;
  end if;
  return coalesce((
    select case m.role
             when 'owner' then true
             when 'captain' then p_perm = any (m.staff_permissions)
             else false
           end
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
    where m.gym_id = p_gym
      and m.person_id = private.current_person_id()
      and m.status = 'active'
      and g.deleted_at is null
  ), false);
end;
$$;

-- 0028 definition + the 5th value.
create or replace function private.can_for(p_perm text, p_target uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_role text;
  v_me public.memberships;
begin
  if p_perm is null or p_perm not in
     ('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports') then
    raise exception 'invalid_permission' using errcode = '22023';
  end if;
  if p_target is null or not private.is_permanent() then
    return false;
  end if;
  select m.gym_id, m.role into v_gym, v_role from public.memberships m where m.id = p_target;
  if not found then
    return false;
  end if;
  select m.* into v_me
    from public.memberships m
    join public.gyms g on g.id = m.gym_id
   where m.gym_id = v_gym
     and m.person_id = private.current_person_id()
     and m.status = 'active'
     and g.deleted_at is null;
  if not found then
    return false;
  end if;
  if v_me.role = 'owner' then
    return true;
  end if;
  if v_me.role <> 'captain' or v_role <> 'trainee' or not (p_perm = any (v_me.staff_permissions)) then
    return false;
  end if;
  return v_me.all_trainees
    or exists (
      select 1 from public.captain_trainees ct
      where ct.captain_membership_id = v_me.id and ct.trainee_membership_id = p_target
    );
end;
$$;

-- 0030 definition + the 5th value.
create or replace function private.clean_staff_permissions(p_permissions text[])
returns text[]
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_all constant text[] :=
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'];
  v_perms text[];
begin
  if p_permissions is null
     or coalesce(array_ndims(p_permissions), 1) <> 1
     or array_position(p_permissions, null) is not null
     or not (p_permissions <@ v_all) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  -- Canonical order, no duplicates.
  select coalesce(array_agg(x order by array_position(v_all, x)), '{}'::text[])
    into v_perms from unnest(v_all) as x where x = any (p_permissions);
  if ('members_plans' = any (v_perms) or 'members_manage' = any (v_perms))
     and not ('members_view' = any (v_perms)) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  return v_perms;
end;
$$;

-- 0031 definition + the 5th value.
create or replace function public.set_staff_access(
  p_membership uuid,
  p_permissions text[],
  p_all_trainees boolean,
  p_trainees uuid[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
  v_all constant text[] :=
    array['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'];
  v_perms text[];
  v_trainees uuid[];
  v_added int;
  v_removed int;
begin
  select * into v_m from public.memberships where id = p_membership for update;
  if not found or not private.i_own(v_m.gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if v_m.role <> 'captain' then
    raise exception 'invalid_membership' using errcode = '22023';
  end if;

  if p_permissions is null or p_all_trainees is null
     or coalesce(array_ndims(p_permissions), 1) <> 1
     or array_position(p_permissions, null) is not null
     or not (p_permissions <@ v_all) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;
  -- Canonical order, no duplicates.
  select coalesce(array_agg(x order by array_position(v_all, x)), '{}'::text[])
    into v_perms from unnest(v_all) as x where x = any (p_permissions);
  if ('members_plans' = any (v_perms) or 'members_manage' = any (v_perms))
     and not ('members_view' = any (v_perms)) then
    raise exception 'invalid_permissions' using errcode = '22023';
  end if;

  if p_all_trainees then
    v_trainees := '{}'::uuid[];
  else
    if p_trainees is null or coalesce(array_ndims(p_trainees), 1) <> 1
       or array_position(p_trainees, null) is not null then
      raise exception 'invalid_trainees' using errcode = '22023';
    end if;
    select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_trainees from unnest(p_trainees) as x;
    if cardinality(v_trainees) > 500 or exists (
      select 1 from unnest(v_trainees) as t(id)
      where not exists (
        select 1 from public.memberships m
        where m.id = t.id and m.gym_id = v_m.gym_id and m.role = 'trainee'
      )
    ) then
      raise exception 'invalid_trainees' using errcode = '22023';
    end if;
  end if;

  select count(*) into v_added from unnest(v_trainees) as t
   where not exists (
     select 1 from public.captain_trainees c
     where c.captain_membership_id = v_m.id and c.trainee_membership_id = t
   );
  select count(*) into v_removed from public.captain_trainees c
   where c.captain_membership_id = v_m.id and c.trainee_membership_id <> all (v_trainees);

  perform set_config('azm.activity_suppress', 'on', true);
  update public.memberships
     set staff_permissions = v_perms, all_trainees = p_all_trainees
   where id = v_m.id;

  delete from public.captain_trainees
   where captain_membership_id = v_m.id and trainee_membership_id <> all (v_trainees);
  insert into public.captain_trainees (gym_id, captain_membership_id, trainee_membership_id)
  select v_m.gym_id, v_m.id, t from unnest(v_trainees) as t
  on conflict do nothing;
  perform set_config('azm.activity_suppress', 'off', true);
  perform private.log_activity(v_m.gym_id, 'staff_access_changed', v_m.id, jsonb_build_object(
    'permissions', cardinality(v_perms), 'all_trainees', p_all_trainees,
    'trainees_added', v_added, 'trainees_removed', v_removed
  ));
end;
$$;

revoke all on function public.set_staff_access(uuid, text[], boolean, uuid[]) from public, anon;
grant execute on function public.set_staff_access(uuid, text[], boolean, uuid[]) to authenticated;

-- May the caller read the gym's money reports and alerts? An active owner,
-- or an active captain with `desk_reports`.
create function private.can_reports(p_gym uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.can(p_gym, 'desk_reports')
$$;

-- ---------------------------------------------------------------------------
-- 2. Private helpers (the desk's derive.ts / cash.ts rules, in SQL)
-- ---------------------------------------------------------------------------

-- The gym's clock: desk_settings.time_zone, Africa/Cairo until the desk
-- syncs (or when the stored name is not a known zone).
create function private.desk_zone(p_gym uuid)
returns text
language sql
stable
set search_path = ''
as $$
  select coalesce(
    (select n.name
       from public.desk_settings s
       join pg_catalog.pg_timezone_names n on n.name = s.time_zone
      where s.gym_id = p_gym and s.id = 'gym'),
    'Africa/Cairo')
$$;

-- A subscription with a `voided` event.
create function private.desk_sub_voided(p_gym uuid, p_sub text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.desk_subscription_events e
     where e.gym_id = p_gym and e.subscription_id = p_sub and e.kind = 'voided')
$$;

-- The end date (inclusive) of a subscription, like derive.ts:
--   start + pkg_days - 1 + extended days + closed frozen spans.
-- A frozen span is the freeze date up to the unfreeze date. NULL while a
-- freeze is open, or when the subscription does not exist.
create function private.desk_sub_end(p_gym uuid, p_sub text)
returns date
language plpgsql
stable
set search_path = ''
as $$
declare
  v_start date;
  v_days bigint;
  v_ext bigint := 0;
  v_closed bigint := 0;
  v_open date;
  e record;
begin
  select s.start_date, s.pkg_days into v_start, v_days
    from public.desk_subscriptions s
   where s.gym_id = p_gym and s.id = p_sub;
  if not found then
    return null;
  end if;
  for e in
    select ev.kind, ev.on_date, ev.days
      from public.desk_subscription_events ev
     where ev.gym_id = p_gym and ev.subscription_id = p_sub
     order by ev.created_at, ev.id
  loop
    if e.kind = 'extended' then
      v_ext := v_ext + coalesce(e.days, 0);
    elsif e.kind = 'frozen' then
      v_open := coalesce(v_open, e.on_date);
    elsif e.kind = 'unfrozen' and v_open is not null then
      v_closed := v_closed + greatest(0, e.on_date - v_open);
      v_open := null;
    end if;
  end loop;
  if v_open is not null then
    return null;
  end if;
  return v_start + (v_days - 1 + v_ext + v_closed)::int;
end;
$$;

revoke all on function private.can_reports(uuid) from public, anon;
grant execute on function private.can_reports(uuid) to authenticated, service_role;
-- Only the definer RPCs below call these.
revoke all on function private.desk_zone(uuid), private.desk_sub_voided(uuid, text),
  private.desk_sub_end(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. report_today
-- ---------------------------------------------------------------------------
-- "Today" is the business date in the gym's time zone. Money uses the rows'
-- own business_date. All money is integer piastres. Output (jsonb):
--   as_of, desk {state, device_name, last_seen_at}, date,
--   money_in {total, subscriptions, sales, collections, by_method{cash,card,wallet,transfer}},
--   refunds, money_out, cash {open, expected, opened_at, staff_name},
--   check_ins {today, yesterday, by_hour[24]}, new_subscriptions {total, renewals, new},
--   expiring_week, debts {total, customers},
--   attention [{id, kind, at, staff_name, amount, reason}] (up to 3, unseen, today)
-- No customer name, phone or photo is ever in it.
create function public.report_today(p_gym_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tz text;
  v_today date;
  v_desk public.gym_desks;
  v_money jsonb;
  v_refunds bigint;
  v_out bigint;
  v_sess record;
  v_expected bigint;
  v_cash jsonb;
  v_ci_today int;
  v_ci_yesterday int;
  v_hours jsonb;
  v_new jsonb;
  v_expiring int;
  v_debts jsonb;
  v_attention jsonb;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  v_tz := private.desk_zone(p_gym_id);
  v_today := (now() at time zone v_tz)::date;

  select * into v_desk from public.gym_desks d
   where d.gym_id = p_gym_id and d.status = 'active';

  -- Money in: payments of today by what they paid for and by method. The
  -- type is the desk's paymentKind: a sale_id payment in the sale's own tx
  -- is a sale, in another tx a collection; a payment in its subscription's
  -- tx is a subscription; everything else is a collection.
  with pay as (
    select
      p.amount,
      p.method,
      case
        when p.sale_id is not null then
          case when exists (
            select 1 from public.desk_sales s
             where s.gym_id = p.gym_id and s.id = p.sale_id and s.tx_id = p.tx_id
          ) then 'sale' else 'collection' end
        when p.subscription_id is not null and exists (
          select 1 from public.desk_subscriptions s
           where s.gym_id = p.gym_id and s.id = p.subscription_id and s.tx_id = p.tx_id
        ) then 'subscription'
        else 'collection'
      end as what
    from public.desk_payments p
    where p.gym_id = p_gym_id and p.kind = 'payment' and p.business_date = v_today
  )
  select jsonb_build_object(
    'total', coalesce(sum(amount), 0)::bigint,
    'subscriptions', coalesce(sum(amount) filter (where what = 'subscription'), 0)::bigint,
    'sales', coalesce(sum(amount) filter (where what = 'sale'), 0)::bigint,
    'collections', coalesce(sum(amount) filter (where what = 'collection'), 0)::bigint,
    'by_method', jsonb_build_object(
      'cash', coalesce(sum(amount) filter (where method = 'cash'), 0)::bigint,
      'card', coalesce(sum(amount) filter (where method = 'card'), 0)::bigint,
      'wallet', coalesce(sum(amount) filter (where method = 'wallet'), 0)::bigint,
      'transfer', coalesce(sum(amount) filter (where method = 'transfer'), 0)::bigint
    ))
    into v_money from pay;

  select coalesce(sum(p.amount), 0)::bigint into v_refunds
    from public.desk_payments p
   where p.gym_id = p_gym_id and p.kind = 'refund' and p.business_date = v_today;

  -- Money out: today's expenses that were not voided (stock purchases too).
  select coalesce(sum(x.amount), 0)::bigint into v_out
    from public.desk_expenses x
   where x.gym_id = p_gym_id and x.kind = 'expense' and x.business_date = v_today
     and not exists (
       select 1 from public.desk_expenses v
        where v.gym_id = x.gym_id and v.kind = 'expense_void' and v.void_of = x.id);

  -- The open cash session and what the drawer should hold (cash.ts shiftReport).
  select o.id, o.created_at, o."float" as float_amt, s.name as staff_name into v_sess
    from public.desk_cash_session_events o
    left join public.desk_desk_staff s on s.gym_id = o.gym_id and s.id = o.staff_id
   where o.gym_id = p_gym_id and o.kind = 'opened'
     and not exists (
       select 1 from public.desk_cash_session_events c
        where c.gym_id = o.gym_id and c.kind = 'closed' and c.session_id = o.id)
   order by o.created_at desc, o.id desc
   limit 1;
  if v_sess.id is null then
    v_cash := jsonb_build_object('open', false, 'expected', null, 'opened_at', null, 'staff_name', null);
  else
    v_expected := coalesce(v_sess.float_amt, 0)
      + (select coalesce(sum(case p.kind when 'payment' then p.amount else -p.amount end), 0)
           from public.desk_payments p
          where p.gym_id = p_gym_id and p.cash_session_id = v_sess.id and p.method = 'cash')
      - (select coalesce(sum(case x.kind when 'expense' then x.amount else -x.amount end), 0)
           from public.desk_expenses x
          where x.gym_id = p_gym_id and x.cash_session_id = v_sess.id and x.paid_from_drawer = 1);
    v_cash := jsonb_build_object(
      'open', true,
      'expected', v_expected,
      'opened_at', to_timestamp(v_sess.created_at / 1000.0),
      'staff_name', v_sess.staff_name);
  end if;

  -- Check-ins: ok or override, not voided, one per customer per business date.
  with ci as (
    select c.customer_id, c.business_date
      from public.desk_check_ins c
     where c.gym_id = p_gym_id
       and c.business_date in (v_today, v_today - 1)
       and c.result in ('ok', 'override')
       and not exists (
         select 1 from public.desk_check_in_voids v
          where v.gym_id = c.gym_id and v.check_in_id = c.id)
     group by c.customer_id, c.business_date
  )
  select
    count(*) filter (where business_date = v_today)::int,
    count(*) filter (where business_date = v_today - 1)::int
    into v_ci_today, v_ci_yesterday from ci;

  select coalesce(jsonb_agg(coalesce(h.n, 0) order by g.hr), '[]'::jsonb) into v_hours
    from generate_series(0, 23) as g(hr)
    left join (
      select extract(hour from to_timestamp(t.at_ms / 1000.0) at time zone v_tz)::int as hr, count(*)::int as n
        from (
          select min(c."at") as at_ms
            from public.desk_check_ins c
           where c.gym_id = p_gym_id and c.business_date = v_today
             and c.result in ('ok', 'override')
             and not exists (
               select 1 from public.desk_check_in_voids v
                where v.gym_id = c.gym_id and v.check_in_id = c.id)
           group by c.customer_id
        ) t
       group by 1
    ) h on h.hr = g.hr;

  -- Subscriptions created today (the gym's date of created_at), not voided.
  -- A renewal: the customer had an earlier subscription that is not voided.
  select jsonb_build_object(
    'total', count(*)::int,
    'renewals', count(*) filter (where x.renewal)::int,
    'new', count(*) filter (where not x.renewal)::int)
    into v_new
    from (
      select exists (
        select 1 from public.desk_subscriptions o
         where o.gym_id = s.gym_id and o.customer_id = s.customer_id
           and (o.created_at, o.id) < (s.created_at, s.id)
           and not private.desk_sub_voided(o.gym_id, o.id)
      ) as renewal
      from public.desk_subscriptions s
     where s.gym_id = p_gym_id
       and (to_timestamp(s.created_at / 1000.0) at time zone v_tz)::date = v_today
       and not private.desk_sub_voided(s.gym_id, s.id)
    ) x;

  -- Expiring this week: the customer's latest non-voided subscription is
  -- active (started, sessions left, no open freeze) and ends in [today, today + 6].
  select count(*)::int into v_expiring
    from (
      select distinct on (s.customer_id) s.gym_id, s.id, s.pkg_sessions, s.start_date
        from public.desk_subscriptions s
        join public.desk_customers c on c.gym_id = s.gym_id and c.id = s.customer_id
       where s.gym_id = p_gym_id
         and c.archived_at is null and c.anonymized_at is null
         and not private.desk_sub_voided(s.gym_id, s.id)
       order by s.customer_id, s.start_date desc, s.created_at desc, s.id desc
    ) l
   where l.start_date <= v_today
     and private.desk_sub_end(l.gym_id, l.id) between v_today and v_today + 6
     and (l.pkg_sessions is null or l.pkg_sessions > (
       select count(*) from public.desk_check_ins ci
        where ci.gym_id = l.gym_id and ci.subscription_id = l.id
          and ci.result in ('ok', 'override')
          and not exists (
            select 1 from public.desk_check_in_voids v
             where v.gym_id = ci.gym_id and v.check_in_id = ci.id)));

  -- Debts: derive.ts customerDebt per customer, summed over the positive ones.
  with subs as (
    select s.id, s.customer_id, s.agreed_price::bigint as amt
      from public.desk_subscriptions s
     where s.gym_id = p_gym_id and not private.desk_sub_voided(s.gym_id, s.id)
  ), csales as (
    select sa.id, sa.customer_id,
           coalesce((select sum(l.agreed_price) from public.desk_sale_lines l
                      where l.gym_id = sa.gym_id and l.sale_id = sa.id), 0)::bigint as amt
      from public.desk_sales sa
     where sa.gym_id = p_gym_id and sa.kind = 'sale' and sa.on_credit = 1
       and sa.customer_id is not null
       and not exists (
         select 1 from public.desk_sales v
          where v.gym_id = sa.gym_id and v.kind = 'sale_void' and v.void_of = sa.id)
  ), moves as (
    select customer_id, amt from subs
    union all
    select customer_id, amt from csales
    union all
    select coalesce(su.customer_id, cs.customer_id),
           case p.kind when 'payment' then -p.amount else p.amount end
      from public.desk_payments p
      left join subs su on su.id = p.subscription_id
      left join csales cs on cs.id = p.sale_id
     where p.gym_id = p_gym_id and (su.id is not null or cs.id is not null)
  ), per as (
    select customer_id, sum(amt) as debt from moves group by customer_id
  )
  select jsonb_build_object(
    'total', coalesce(sum(debt) filter (where debt > 0), 0)::bigint,
    'customers', count(*) filter (where debt > 0)::int)
    into v_debts from per;

  -- Today's unseen alerts, newest first: staff names only.
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'kind', a.kind, 'at', a.at, 'staff_name', a.staff_name,
           'amount', a.amount, 'reason', a.reason) order by a.at desc, a.id desc), '[]'::jsonb)
    into v_attention
    from (
      select * from public.gym_alerts g
       where g.gym_id = p_gym_id and g.seen_at is null
         and (g.at at time zone v_tz)::date = v_today
       order by g.at desc, g.id desc
       limit 3
    ) a;

  return jsonb_build_object(
    'as_of', v_desk.last_seen_at,
    'desk', jsonb_build_object(
      'state', case when v_desk.id is null then 'none' else 'active' end,
      'device_name', v_desk.device_name,
      'last_seen_at', v_desk.last_seen_at),
    'date', v_today,
    'money_in', v_money,
    'refunds', v_refunds,
    'money_out', v_out,
    'cash', v_cash,
    'check_ins', jsonb_build_object(
      'today', v_ci_today, 'yesterday', v_ci_yesterday, 'by_hour', v_hours),
    'new_subscriptions', v_new,
    'expiring_week', v_expiring,
    'debts', v_debts,
    'attention', v_attention);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. gym_alerts_list, gym_alert_seen
-- ---------------------------------------------------------------------------
-- Newest first, keyset pagination (`p_before` = the smallest id of the last
-- page). Output: {alerts: [{id, kind, at, staff_name, amount, reason, refs,
-- seen}], has_more, unseen, held}. `held` (records from the old PC waiting
-- for the owner) is 0 for a captain. Captains get `refs` without any key that
-- could name a customer or member.
create function public.gym_alerts_list(p_gym_id uuid, p_before bigint default null, p_limit int default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_owner boolean;
  v_rows jsonb;
  v_more boolean;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  v_owner := private.i_own(p_gym_id);

  with page as (
    select a.*, row_number() over (order by a.id desc) as rn
      from public.gym_alerts a
     where a.gym_id = p_gym_id and (p_before is null or a.id < p_before)
     order by a.id desc
     limit v_limit + 1
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'kind', r.kind, 'at', r.at, 'staff_name', r.staff_name,
           'amount', r.amount, 'reason', r.reason,
           'refs', case when v_owner then r.refs
                        else r.refs - 'customer_id' - 'member_id' - 'membership_id' end,
           'seen', r.seen_at is not null) order by r.id desc) filter (where r.rn <= v_limit), '[]'::jsonb),
         coalesce(max(r.rn) > v_limit, false)
    into v_rows, v_more
    from page r;

  return jsonb_build_object(
    'alerts', v_rows,
    'has_more', v_more,
    'unseen', (select count(*)::int from public.gym_alerts a
                where a.gym_id = p_gym_id and a.seen_at is null),
    'held', case when v_owner then (
      select count(*)::int
        from public.desk_txs t
        join public.gym_desks d on d.id = t.desk_id
       where t.gym_id = p_gym_id and t.status = 'held'
    ) else 0 end);
end;
$$;

-- Marks alerts of this gym as seen. Returns how many changed.
create function public.gym_alert_seen(p_gym_id uuid, p_ids bigint[])
returns int
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_n int;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_ids is null or coalesce(array_ndims(p_ids), 1) <> 1
     or cardinality(p_ids) > 200 or array_position(p_ids, null) is not null then
    raise exception 'invalid_ids' using errcode = '22023';
  end if;
  with u as (
    update public.gym_alerts a
       set seen_at = now()
     where a.gym_id = p_gym_id and a.id = any (p_ids) and a.seen_at is null
    returning 1
  )
  select count(*)::int into v_n from u;
  return v_n;
end;
$$;

revoke all on function
  public.report_today(uuid), public.gym_alerts_list(uuid, bigint, int),
  public.gym_alert_seen(uuid, bigint[])
  from public, anon;
grant execute on function
  public.report_today(uuid), public.gym_alerts_list(uuid, bigint, int),
  public.gym_alert_seen(uuid, bigint[])
  to authenticated;
