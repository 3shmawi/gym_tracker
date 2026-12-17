-- Azm Desk D2a: the fourth follow-up list, `inactive` ("stopped coming"). Design:
-- docs/designs/retention_insights.md (K1-K4, 6.1).
--
-- * private.desk_followup gains the `inactive` list: a live member whose
--   running subscription (the active one ending first) has seen no visit for
--   10 days or more. days = today - greatest(coalesce(last_visit, start), start),
--   so a visit from before a renewal does not count against the new
--   subscription. A member in the `expiring` list is left out, so nobody shows
--   in both. Same columns as `expiring`; order: days desc, name, customer_id.
-- * Contacted marks for `inactive` name the row's subscription and count for 7
--   days (business_date > today - 7), like a debt mark. The `marks` CTE stays
--   limited to `expiring` and `expired`.
-- * public.followup_list accepts `inactive` in p_list, `counts`, `contacted`
--   and the template keys.
-- * desk_reminders_list_check is widened to four lists.
-- Both functions are re-created from their 0042 bodies (same signatures and
-- grants); nothing else changes.

alter table public.desk_reminders drop constraint desk_reminders_list_check,
  add constraint desk_reminders_list_check check (list in ('expiring', 'expired', 'debt', 'inactive'));

-- ---------------------------------------------------------------------------
-- 1. private.desk_followup
-- ---------------------------------------------------------------------------
-- One row per (customer, list). `seq` is the row's place inside its list
-- (expiring: end date, name; expired: newest end first, name; debt: largest
-- first, name; inactive: longest away first, name). `days`: expiring = days left
-- (0 = ends today), expired = days since it ended, inactive = days since the last
-- visit (or since the subscription started). A deleted (anonymized) customer has name '' and no phone.
-- `marked_*` is the counting contacted mark (design 6.2): the newest mark of
-- the same list and subscription, or, for `debt`, the newest debt mark of the
-- last 7 days.
create or replace function private.desk_followup(p_gym uuid, p_today date, p_customer text default null)
returns table (
  customer_id text,
  name text,
  phone text,
  list text,
  subscription_id text,
  package_name text,
  end_date date,
  days int,
  debt bigint,
  last_visit date,
  archived boolean,
  deleted boolean,
  marked_at bigint,
  marked_staff_id text,
  marked_channel text,
  seq bigint
)
language sql
stable
set search_path = ''
as $$
  with subs as (
    select s.id, s.customer_id, s.pkg_name, s.pkg_days, s.pkg_sessions, s.start_date, s.created_at, s.agreed_price
      from public.desk_subscriptions s
     where s.gym_id = p_gym and (p_customer is null or s.customer_id = p_customer)
  ), ev as (
    select e.subscription_id, e.kind, e.on_date, e.days, e.created_at, e.id
      from public.desk_subscription_events e
      join subs s on s.id = e.subscription_id
     where e.gym_id = p_gym
  ), voided as (
    select distinct e.subscription_id from ev e where e.kind = 'voided'
  ), extended as (
    select e.subscription_id, sum(coalesce(e.days, 0)) as n
      from ev e where e.kind = 'extended' group by e.subscription_id
  ),
  -- The freeze state machine of derive.ts, set-based: only the first event of
  -- a run of equal kinds counts, and an `unfrozen` with no freeze open is
  -- ignored. What is left alternates frozen / unfrozen, starting with frozen.
  fz as (
    select e.subscription_id, e.kind, e.on_date, e.created_at, e.id,
           lag(e.kind) over (partition by e.subscription_id order by e.created_at, e.id) as prev_kind
      from ev e where e.kind in ('frozen', 'unfrozen')
  ), fz_runs as (
    select f.subscription_id, f.kind, f.on_date, f.created_at, f.id
      from fz f
     where f.prev_kind is distinct from f.kind and not (f.kind = 'unfrozen' and f.prev_kind is null)
  ), fz_seq as (
    select r.subscription_id, r.kind, r.on_date,
           lag(r.on_date) over w as prev_date,
           lead(r.kind) over w as next_kind
      from fz_runs r
    window w as (partition by r.subscription_id order by r.created_at, r.id)
  ), fz_agg as (
    select q.subscription_id,
           coalesce(sum(greatest(0, q.on_date - q.prev_date)) filter (where q.kind = 'unfrozen'), 0) as closed,
           max(q.on_date) filter (where q.kind = 'frozen' and q.next_kind is null) as open_since
      from fz_seq q group by q.subscription_id
  ), counted as (
    -- Check-ins that used a session (ok or override, not voided).
    select ci.customer_id, ci.subscription_id, ci.business_date
      from public.desk_check_ins ci
     where ci.gym_id = p_gym and ci.result in ('ok', 'override')
       and (p_customer is null or ci.customer_id = p_customer)
       and not exists (
         select 1 from public.desk_check_in_voids v
          where v.gym_id = ci.gym_id and v.check_in_id = ci.id)
  ), used as (
    select c.subscription_id, count(*) as n, max(c.business_date) as last_use
      from counted c where c.subscription_id in (select id from subs) group by c.subscription_id
  ), visits as (
    select c.customer_id, max(c.business_date) as last_visit from counted c group by c.customer_id
  ), base as (
    select s.*, v.subscription_id is not null as is_voided, f.open_since,
           coalesce(u.n, 0) as used_n, u.last_use,
           case when f.open_since is null
                then s.start_date + least(s.pkg_days - 1 + coalesce(x.n, 0) + coalesce(f.closed, 0), 1000000)::int
           end as end_on
      from subs s
      left join voided v on v.subscription_id = s.id
      left join extended x on x.subscription_id = s.id
      left join fz_agg f on f.subscription_id = s.id
      left join used u on u.subscription_id = s.id
  ), sv as (
    select b.id, b.customer_id, b.pkg_name, b.start_date, b.created_at, b.agreed_price, b.end_on, b.last_use, b.is_voided,
           case when b.is_voided then 'voided'
                when b.open_since is not null then 'frozen'
                when p_today < b.start_date then 'not_started'
                when p_today > b.end_on then 'expired'
                when b.pkg_sessions is not null and b.pkg_sessions - b.used_n <= 0 then 'no_sessions'
                else 'active' end as status
      from base b
  ), live as (
    select * from sv where status <> 'voided'
  ), cust as (
    select c.id, c.name, c.phone, c.archived_at is not null as archived, c.anonymized_at is not null as deleted
      from public.desk_customers c
     where c.gym_id = p_gym and (p_customer is null or c.id = p_customer)
  ),
  -- Ending soon: the subscription a check-in would use (the active one ending
  -- first) ends in [today, today + 6] and no other live one renews it.
  cur as (
    select distinct on (l.customer_id) l.*
      from live l where l.status = 'active'
     order by l.customer_id, l.end_on, l.start_date, l.id
  ), ending as (
    select c.customer_id, c.id as sub_id, c.pkg_name, c.end_on
      from cur c
      join cust u on u.id = c.customer_id and not u.archived and not u.deleted
     where c.end_on between p_today and p_today + 6
       and not exists (
         select 1 from live o
          where o.customer_id = c.customer_id and o.id <> c.id
            and (o.status in ('not_started', 'frozen') or (o.status = 'active' and o.end_on > c.end_on)))
  ),
  -- Ended, not renewed: nothing covers; the real last day of cover (an expired
  -- subscription's end date, the day of the last session of a used-up one)
  -- is in [today - 30, today - 1].
  ended_each as (
    select l.customer_id, l.id, l.pkg_name, l.start_date,
           case l.status when 'expired' then l.end_on when 'no_sessions' then l.last_use end as ended
      from live l
  ), ended_best as (
    select distinct on (e.customer_id) e.customer_id, e.id as sub_id, e.pkg_name, e.ended
      from ended_each e
      join cust u on u.id = e.customer_id and not u.archived and not u.deleted
     where e.ended is not null
       and not exists (
         select 1 from live o
          where o.customer_id = e.customer_id and o.status in ('active', 'frozen', 'not_started'))
     order by e.customer_id, e.ended desc, e.start_date desc, e.id desc
  ), ended as (
    select b.* from ended_best b where b.ended between p_today - 30 and p_today - 1
  ),
  -- Owes money: the server rule of report_today.debts (0036). A payment
  -- belongs to the customer of the subscription or credit sale it pays.
  csales as (
    select sa.id, sa.customer_id,
           coalesce((select sum(l.agreed_price) from public.desk_sale_lines l
                      where l.gym_id = sa.gym_id and l.sale_id = sa.id), 0)::bigint as amt
      from public.desk_sales sa
     where sa.gym_id = p_gym and sa.kind = 'sale' and sa.on_credit = 1
       and sa.customer_id is not null
       and (p_customer is null or sa.customer_id = p_customer)
       and not exists (
         select 1 from public.desk_sales v
          where v.gym_id = sa.gym_id and v.kind = 'sale_void' and v.void_of = sa.id)
  ), moves as (
    select l.customer_id, l.agreed_price::bigint as amt from live l
    union all
    select cs.customer_id, cs.amt from csales cs
    union all
    select coalesce(su.customer_id, cs.customer_id),
           case p.kind when 'payment' then -p.amount else p.amount end
      from public.desk_payments p
      left join live su on su.id = p.subscription_id
      left join csales cs on cs.id = p.sale_id
     where p.gym_id = p_gym and (su.id is not null or cs.id is not null)
  ), owed as (
    select m.customer_id, sum(m.amt) as total from moves m group by m.customer_id
  ), shown as (
    select distinct on (l.customer_id) l.customer_id, l.pkg_name
      from live l order by l.customer_id, l.start_date desc, l.created_at desc, l.id desc
  ),
  -- The counting contacted marks (design 6.2).
  marks as (
    select distinct on (r.customer_id, r.list, r.subscription_id)
           r.customer_id, r.list, r.subscription_id, r.created_at, r.staff_id, r.channel
      from public.desk_reminders r
     where r.gym_id = p_gym and r.list in ('expiring', 'expired')
       and (p_customer is null or r.customer_id = p_customer)
     order by r.customer_id, r.list, r.subscription_id, r.created_at desc, r.id desc
  ), debt_marks as (
    select distinct on (r.customer_id)
           r.customer_id, r.created_at, r.staff_id, r.channel
      from public.desk_reminders r
     where r.gym_id = p_gym and r.list = 'debt' and r.business_date > p_today - 7
       and (p_customer is null or r.customer_id = p_customer)
     order by r.customer_id, r.created_at desc, r.id desc
  ),
  -- Stopped coming (design K1): the running subscription (`cur`), a live member
  -- not already in the ending list, and 10 or more days without a visit.
  inactive as (
    select c.customer_id, c.id as sub_id, c.pkg_name, c.end_on,
           p_today - greatest(coalesce(v.last_visit, c.start_date), c.start_date) as days
      from cur c
      join cust u on u.id = c.customer_id and not u.archived and not u.deleted
      left join visits v on v.customer_id = c.customer_id
     where c.start_date <= p_today - 10
       and p_today - greatest(coalesce(v.last_visit, c.start_date), c.start_date) >= 10
       and not exists (select 1 from ending e where e.customer_id = c.customer_id)
  ), inactive_marks as (
    select distinct on (r.customer_id, r.subscription_id)
           r.customer_id, r.subscription_id, r.created_at, r.staff_id, r.channel
      from public.desk_reminders r
     where r.gym_id = p_gym and r.list = 'inactive' and r.business_date > p_today - 7
       and (p_customer is null or r.customer_id = p_customer)
     order by r.customer_id, r.subscription_id, r.created_at desc, r.id desc
  ), rows_all as (
    select u.id as customer_id, u.name, u.phone, 'expiring'::text as list, e.sub_id as subscription_id,
           e.pkg_name as package_name, e.end_on as end_date, (e.end_on - p_today) as days,
           greatest(0, coalesce(o.total, 0))::bigint as debt, v.last_visit, u.archived, u.deleted,
           m.created_at as marked_at, m.staff_id as marked_staff_id, m.channel as marked_channel
      from ending e
      join cust u on u.id = e.customer_id
      left join owed o on o.customer_id = e.customer_id
      left join visits v on v.customer_id = e.customer_id
      left join marks m on m.customer_id = e.customer_id and m.list = 'expiring' and m.subscription_id = e.sub_id
    union all
    select u.id, u.name, u.phone, 'expired', x.sub_id, x.pkg_name, x.ended, (p_today - x.ended),
           greatest(0, coalesce(o.total, 0))::bigint, v.last_visit, u.archived, u.deleted,
           m.created_at, m.staff_id, m.channel
      from ended x
      join cust u on u.id = x.customer_id
      left join owed o on o.customer_id = x.customer_id
      left join visits v on v.customer_id = x.customer_id
      left join marks m on m.customer_id = x.customer_id and m.list = 'expired' and m.subscription_id = x.sub_id
    union all
    select u.id, u.name, u.phone, 'debt', null, sh.pkg_name, null, null,
           o.total::bigint, v.last_visit, u.archived, u.deleted,
           m.created_at, m.staff_id, m.channel
      from owed o
      join cust u on u.id = o.customer_id
      left join shown sh on sh.customer_id = o.customer_id
      left join visits v on v.customer_id = o.customer_id
      left join debt_marks m on m.customer_id = o.customer_id
     where o.total > 0
    union all
    select u.id, u.name, u.phone, 'inactive', i.sub_id, i.pkg_name, i.end_on, i.days,
           greatest(0, coalesce(o.total, 0))::bigint, v.last_visit, u.archived, u.deleted,
           m.created_at, m.staff_id, m.channel
      from inactive i
      join cust u on u.id = i.customer_id
      left join owed o on o.customer_id = i.customer_id
      left join visits v on v.customer_id = i.customer_id
      left join inactive_marks m on m.customer_id = i.customer_id and m.subscription_id = i.sub_id
  )
  select r.customer_id,
         case when r.deleted then '' else r.name end,
         case when r.deleted then null else r.phone end,
         r.list, r.subscription_id, r.package_name, r.end_date, r.days, r.debt, r.last_visit,
         r.archived, r.deleted, r.marked_at, r.marked_staff_id, r.marked_channel,
         row_number() over (
           partition by r.list
           order by case when r.list = 'expiring' then r.end_date end asc,
                    case when r.list = 'expired' then r.end_date end desc,
                    case when r.list = 'debt' then r.debt end desc,
                    case when r.list = 'inactive' then r.days end desc,
                    r.name, r.customer_id) as seq
    from rows_all r
$$;

-- ---------------------------------------------------------------------------
-- 2. public.followup_list
-- ---------------------------------------------------------------------------
-- Reply (jsonb):
--   date, as_of, list, counts {expiring, expired, debt, inactive}, contacted {...}
--   owner only: rows [{customer_id, name, phone, package, end_date, days, debt,
--     last_visit, archived, deleted, contacted {at, staff_name, channel} | null}]
--     (at most 500, in the list's order), total, truncated, templates
--     {expiring?, expired?, debt?, inactive?} (the strings of desk_settings.wa_templates)
-- A captain's reply has none of the owner-only keys.
create or replace function public.followup_list(p_gym_id uuid, p_list text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_cap constant int := 500;
  v_tz text;
  v_today date;
  v_owner boolean;
  v_seen timestamptz;
  v_counts jsonb;
  v_contacted jsonb;
  v_total int;
  v_rows jsonb;
  v_templates jsonb;
  v_reply jsonb;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_list is null or p_list not in ('expiring', 'expired', 'debt', 'inactive') then
    raise exception 'invalid_list' using errcode = '22023';
  end if;
  v_owner := private.i_own(p_gym_id);
  v_tz := private.desk_zone(p_gym_id);
  v_today := (now() at time zone v_tz)::date;
  select d.last_seen_at into v_seen from public.gym_desks d
   where d.gym_id = p_gym_id and d.status = 'active';

  -- One evaluation of the lists feeds the counts and the rows.
  with f as materialized (
    select * from private.desk_followup(p_gym_id, v_today)
  ), page as (
    select f.*, st.name as staff_name
      from f
      left join public.desk_desk_staff st on st.gym_id = p_gym_id and st.id = f.marked_staff_id
     where v_owner and f.list = p_list and f.seq <= c_cap
  )
  select
    jsonb_build_object(
      'expiring', (select count(*) from f where f.list = 'expiring'),
      'expired', (select count(*) from f where f.list = 'expired'),
      'debt', (select count(*) from f where f.list = 'debt'),
      'inactive', (select count(*) from f where f.list = 'inactive')),
    jsonb_build_object(
      'expiring', (select count(*) from f where f.list = 'expiring' and f.marked_at is not null),
      'expired', (select count(*) from f where f.list = 'expired' and f.marked_at is not null),
      'debt', (select count(*) from f where f.list = 'debt' and f.marked_at is not null),
      'inactive', (select count(*) from f where f.list = 'inactive' and f.marked_at is not null)),
    (select count(*)::int from f where f.list = p_list),
    coalesce((select jsonb_agg(jsonb_build_object(
        'customer_id', g.customer_id, 'name', g.name, 'phone', g.phone,
        'package', g.package_name, 'end_date', g.end_date, 'days', g.days, 'debt', g.debt,
        'last_visit', g.last_visit, 'archived', g.archived, 'deleted', g.deleted,
        'contacted', case when g.marked_at is null then null else jsonb_build_object(
          'at', to_timestamp(g.marked_at / 1000.0), 'staff_name', g.staff_name, 'channel', g.marked_channel) end)
        order by g.seq) from page g), '[]'::jsonb)
    into v_counts, v_contacted, v_total, v_rows;

  v_reply := jsonb_build_object(
    'date', v_today,
    'as_of', v_seen,
    'list', p_list,
    'counts', v_counts,
    'contacted', v_contacted);

  if v_owner then
    -- The four template keys, as stored (the desk checks their length; cut
    -- here too so a hostile desk cannot make the reply big).
    select coalesce(jsonb_object_agg(k, to_jsonb(left(s.wa_templates ->> k, 1000))), '{}'::jsonb)
      into v_templates
      from (select t.wa_templates from public.desk_settings t where t.gym_id = p_gym_id and t.id = 'gym') s,
           unnest(array['expiring', 'expired', 'debt', 'inactive']) as k
     where jsonb_typeof(s.wa_templates -> k) = 'string';
    v_reply := v_reply || jsonb_build_object(
      'rows', v_rows,
      'total', v_total,
      'truncated', v_total > c_cap,
      'templates', coalesce(v_templates, '{}'::jsonb));
  end if;
  return v_reply;
end;
$$;

-- desk_followup is for followup_list (and the tests, as the table owner) only.
revoke all on function private.desk_followup(uuid, date, text) from public, anon, authenticated, service_role;
revoke all on function public.followup_list(uuid, text) from public, anon;
grant execute on function public.followup_list(uuid, text) to authenticated;
