-- Azm Desk N3a: money reports by date range. Design: docs/designs/money_reports.md
-- (§6.1). `report_today` (0036) is not touched; pgTAP proves that today's range
-- gives the same money.
--
-- report_range(p_gym_id, p_from, p_to, p_prev_from, p_prev_to) -> jsonb, all
-- money integer piastres. Owner, or a captain with `desk_reports` (a captain's
-- reply has no `by_category` and no cash-session `note` keys). No customer
-- name, phone or id is ever in it.
--   * Money in / refunds / money out use each row's own `business_date`.
--     Money in ignores voids (it is cash collected; a void shows as a refund).
--   * Subscriptions sold and cash sessions use `created_at` in the gym's zone,
--     filtered with epoch-ms bounds worked out once (so the indexes are used).
--   * No function-level statement_timeout: the call runs under the role's
--     (authenticated: 8 s); the limits are the 366-day cap and the indexes.
create function public.report_range(
  p_gym_id uuid,
  p_from date,
  p_to date,
  p_prev_from date default null,
  p_prev_to date default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c_min constant date := date '2020-01-01';
  v_tz text;
  v_today date;
  v_owner boolean;
  v_pf date := p_prev_from;
  v_pt date := p_prev_to;
  v_has_prev boolean := true;
  v_lo bigint;
  v_hi bigint;
  v_plo bigint;
  v_phi bigint;
  v_alert bigint;
  v_desk_seen timestamptz;
  v_money jsonb;
  v_refunds jsonb;
  v_out jsonb;
  v_in_total bigint;
  v_ref_total bigint;
  v_out_total bigint;
  v_days jsonb;
  v_subs jsonb;
  v_products jsonb;
  v_sessions jsonb;
  v_truncated boolean;
  v_prev jsonb;
begin
  if p_gym_id is null or auth.uid() is null or not private.can_reports(p_gym_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  v_tz := private.desk_zone(p_gym_id);
  v_today := (now() at time zone v_tz)::date;
  v_owner := private.i_own(p_gym_id);

  -- Each NULL is checked explicitly, so one can't slip through a negated comparison.
  if p_from is null or p_to is null or p_from > p_to
     or p_to - p_from > 365
     or p_from < c_min or p_to > v_today + 1
     or (p_prev_from is null) <> (p_prev_to is null) then
    raise exception 'invalid_range' using errcode = '22023';
  end if;
  if p_prev_from is not null then
    if p_prev_from > p_prev_to or p_prev_to - p_prev_from > 365
       or p_prev_from < c_min or p_prev_to > v_today + 1
       or p_prev_to >= p_from then
      raise exception 'invalid_range' using errcode = '22023';
    end if;
  else
    -- The same number of days right before p_from, clamped to the first valid day.
    v_pt := p_from - 1;
    v_pf := greatest(c_min, v_pt - (p_to - p_from));
    v_has_prev := v_pt >= c_min;
  end if;

  -- ms bounds of each range in the gym's zone: [lo, hi).
  v_lo := (extract(epoch from (p_from::timestamp at time zone v_tz)) * 1000)::bigint;
  v_hi := (extract(epoch from ((p_to + 1)::timestamp at time zone v_tz)) * 1000)::bigint;
  if v_has_prev then
    v_plo := (extract(epoch from (v_pf::timestamp at time zone v_tz)) * 1000)::bigint;
    v_phi := (extract(epoch from ((v_pt + 1)::timestamp at time zone v_tz)) * 1000)::bigint;
  end if;

  select d.last_seen_at into v_desk_seen from public.gym_desks d
   where d.gym_id = p_gym_id and d.status = 'active';
  select s.cash_diff_alert into v_alert from public.desk_settings s
   where s.gym_id = p_gym_id and s.id = 'gym';
  v_alert := coalesce(v_alert, 0);

  -- Money in: payments by what they paid for (the desk's paymentKind, as
  -- report_today; joins instead of correlated lookups: they are much faster
  -- over a year) and by method. No void filter.
  with pay as (
    select
      p.amount,
      p.method,
      case
        when p.sale_id is not null then
          case when sa.id is not null then 'sale' else 'collection' end
        when p.subscription_id is not null and su.id is not null then 'subscription'
        else 'collection'
      end as what
    from public.desk_payments p
    left join public.desk_sales sa
      on sa.gym_id = p.gym_id and sa.id = p.sale_id and sa.tx_id = p.tx_id
    left join public.desk_subscriptions su
      on su.gym_id = p.gym_id and su.id = p.subscription_id and su.tx_id = p.tx_id
    where p.gym_id = p_gym_id and p.kind = 'payment' and p.business_date between p_from and p_to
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
      'transfer', coalesce(sum(amount) filter (where method = 'transfer'), 0)::bigint)),
    coalesce(sum(amount), 0)::bigint
    into v_money, v_in_total from pay;

  select jsonb_build_object(
    'total', coalesce(sum(p.amount), 0)::bigint,
    'by_method', jsonb_build_object(
      'cash', coalesce(sum(p.amount) filter (where p.method = 'cash'), 0)::bigint,
      'card', coalesce(sum(p.amount) filter (where p.method = 'card'), 0)::bigint,
      'wallet', coalesce(sum(p.amount) filter (where p.method = 'wallet'), 0)::bigint,
      'transfer', coalesce(sum(p.amount) filter (where p.method = 'transfer'), 0)::bigint)),
    coalesce(sum(p.amount), 0)::bigint
    into v_refunds, v_ref_total
    from public.desk_payments p
   where p.gym_id = p_gym_id and p.kind = 'refund' and p.business_date between p_from and p_to;

  -- Money out: expenses not voided (as of now), stock purchases included.
  -- Categories group by lower(trim()), shown with their most common spelling:
  -- the 12 largest, the rest as 'other'. Only the owner gets them.
  with ex as (
    select x.amount, x.category
      from public.desk_expenses x
     where x.gym_id = p_gym_id and x.kind = 'expense' and x.business_date between p_from and p_to
       and not exists (
         select 1 from public.desk_expenses v
          where v.gym_id = x.gym_id and v.kind = 'expense_void' and v.void_of = x.id)
  ), grp as (
    select mode() within group (order by trim(category)) as category,
           sum(amount)::bigint as amount
      from ex group by lower(trim(category))
  ), ranked as (
    select category, amount, row_number() over (order by amount desc, category) as rn from grp
  )
  select jsonb_build_object(
           'total', coalesce((select sum(amount) from ex), 0)::bigint,
           'stock_purchases', coalesce((select sum(amount) from ex where lower(trim(category)) = 'stock_purchase'), 0)::bigint)
         || case when v_owner then jsonb_build_object('by_category', coalesce((
              select jsonb_agg(e order by (e->>'rn')::int) from (
                select jsonb_build_object('category', category, 'amount', amount, 'rn', rn) as e
                  from ranked where rn <= 12
                union all
                select jsonb_build_object('category', 'other', 'amount', sum(amount)::bigint, 'rn', 13)
                  from ranked where rn > 12 having count(*) > 0
              ) t), '[]'::jsonb)) else '{}'::jsonb end,
         coalesce((select sum(amount) from ex), 0)::bigint
    into v_out, v_out_total;
  -- the helper key `rn` is not part of the reply
  if v_owner then
    select v_out - 'by_category' || jsonb_build_object('by_category', coalesce(
             (select jsonb_agg(e - 'rn') from jsonb_array_elements(v_out->'by_category') e), '[]'::jsonb))
      into v_out;
  end if;

  -- One row per day, zeros for gap days.
  with d as (select p_from + g as day from generate_series(0, p_to - p_from) as g),
  pin as (
    select p.business_date as day,
           sum(p.amount) filter (where p.kind = 'payment') as money_in,
           sum(p.amount) filter (where p.kind = 'refund') as refunds
      from public.desk_payments p
     where p.gym_id = p_gym_id and p.business_date between p_from and p_to
     group by p.business_date
  ), pout as (
    select x.business_date as day, sum(x.amount) as money_out
      from public.desk_expenses x
     where x.gym_id = p_gym_id and x.kind = 'expense' and x.business_date between p_from and p_to
       and not exists (
         select 1 from public.desk_expenses v
          where v.gym_id = x.gym_id and v.kind = 'expense_void' and v.void_of = x.id)
     group by x.business_date
  )
  select jsonb_agg(jsonb_build_object(
           'date', d.day,
           'in', coalesce(pin.money_in, 0)::bigint,
           'refunds', coalesce(pin.refunds, 0)::bigint,
           'out', coalesce(pout.money_out, 0)::bigint,
           'net', (coalesce(pin.money_in, 0) - coalesce(pin.refunds, 0) - coalesce(pout.money_out, 0))::bigint)
         order by d.day)
    into v_days
    from d left join pin on pin.day = d.day left join pout on pout.day = d.day;

  -- Subscriptions sold: created in the range (the gym's clock), not voided
  -- (as of now). A renewal: the customer had an earlier subscription that is
  -- not voided. value = agreed price (sold, not collected).
  with sold as (
    select s.pkg_name, s.agreed_price,
           exists (
             select 1 from public.desk_subscriptions o
              where o.gym_id = s.gym_id and o.customer_id = s.customer_id
                and (o.created_at, o.id) < (s.created_at, s.id)
                and not private.desk_sub_voided(o.gym_id, o.id)
           ) as renewal
      from public.desk_subscriptions s
     where s.gym_id = p_gym_id and s.created_at >= v_lo and s.created_at < v_hi
       and not private.desk_sub_voided(s.gym_id, s.id)
  ), pk as (
    select pkg_name, count(*)::int as n, sum(agreed_price)::bigint as v from sold group by pkg_name
  )
  select jsonb_build_object(
           'count', (select count(*) from sold)::int,
           'new', (select count(*) from sold where not renewal)::int,
           'renewals', (select count(*) from sold where renewal)::int,
           'value', coalesce((select sum(agreed_price) from sold), 0)::bigint,
           'by_package', coalesce((
             select jsonb_agg(jsonb_build_object('package', t.pkg_name, 'count', t.n, 'value', t.v)
                              order by t.n desc, t.v desc, t.pkg_name)
               from (select * from pk order by n desc, v desc, pkg_name limit 10) t), '[]'::jsonb))
    into v_subs;

  -- Top products by revenue: sale lines of sales in the range, not voided.
  select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'qty', t.qty, 'revenue', t.revenue)
                            order by t.revenue desc, t.name, t.pid), '[]'::jsonb)
    into v_products
    from (
      select pr.id as pid, pr.name, sum(l.qty)::bigint as qty, sum(l.agreed_price)::bigint as revenue
        from public.desk_sales sa
        join public.desk_sale_lines l on l.gym_id = sa.gym_id and l.sale_id = sa.id
        join public.desk_products pr on pr.gym_id = l.gym_id and pr.id = l.product_id
       where sa.gym_id = p_gym_id and sa.kind = 'sale' and sa.business_date between p_from and p_to
         and not exists (
           select 1 from public.desk_sales v
            where v.gym_id = sa.gym_id and v.kind = 'sale_void' and v.void_of = sa.id)
       group by pr.id, pr.name
       order by revenue desc, pr.name, pr.id
       limit 10
    ) t;

  -- Closed cash sessions, like the desk's pastShifts: opened in the range,
  -- newest closing first, at most 200. Null counted / expected count as 0;
  -- flagged follows the current alert setting. Only the owner gets the notes.
  with sess as (
    select o.created_at as opened_ms, c.created_at as closed_ms, s.name as staff_name,
           coalesce(c.expected, 0)::bigint as expected, coalesce(c.counted, 0)::bigint as counted,
           c.note, c.id as cid
      from public.desk_cash_session_events o
      join public.desk_cash_session_events c
        on c.gym_id = o.gym_id and c.session_id = o.id and c.kind = 'closed'
      left join public.desk_desk_staff s on s.gym_id = o.gym_id and s.id = o.staff_id
     where o.gym_id = p_gym_id and o.kind = 'opened'
       and o.created_at >= v_lo and o.created_at < v_hi
     order by c.created_at desc, c.id desc
     limit 201
  )
  select coalesce(jsonb_agg(
           jsonb_build_object(
             'opened_at', to_timestamp(opened_ms / 1000.0),
             'closed_at', to_timestamp(closed_ms / 1000.0),
             'business_date', (to_timestamp(opened_ms / 1000.0) at time zone v_tz)::date,
             'staff_name', staff_name,
             'expected', expected,
             'counted', counted,
             'difference', counted - expected,
             'flagged', abs(counted - expected) > v_alert)
           || case when v_owner then jsonb_build_object('note', note) else '{}'::jsonb end
           order by closed_ms desc, cid desc) filter (where rn <= 200), '[]'::jsonb),
         coalesce(max(rn) > 200, false)
    into v_sessions, v_truncated
    from (select sess.*, row_number() over (order by closed_ms desc, cid desc) as rn from sess) x;

  -- The previous range: the same money totals and the subscription count.
  if v_has_prev then
    select jsonb_build_object(
             'from', v_pf, 'to', v_pt,
             'money_in', coalesce((select sum(p.amount) from public.desk_payments p
                where p.gym_id = p_gym_id and p.kind = 'payment' and p.business_date between v_pf and v_pt), 0)::bigint,
             'refunds', coalesce((select sum(p.amount) from public.desk_payments p
                where p.gym_id = p_gym_id and p.kind = 'refund' and p.business_date between v_pf and v_pt), 0)::bigint,
             'money_out', coalesce((select sum(x.amount) from public.desk_expenses x
                where x.gym_id = p_gym_id and x.kind = 'expense' and x.business_date between v_pf and v_pt
                  and not exists (
                    select 1 from public.desk_expenses v
                     where v.gym_id = x.gym_id and v.kind = 'expense_void' and v.void_of = x.id)), 0)::bigint,
             'subscriptions', (select count(*) from public.desk_subscriptions s
                where s.gym_id = p_gym_id and s.created_at >= v_plo and s.created_at < v_phi
                  and not private.desk_sub_voided(s.gym_id, s.id))::int)
      into v_prev;
    v_prev := v_prev || jsonb_build_object('net',
      (v_prev->>'money_in')::bigint - (v_prev->>'refunds')::bigint - (v_prev->>'money_out')::bigint);
  end if;

  return jsonb_build_object(
    'as_of', v_desk_seen,
    'from', p_from,
    'to', p_to,
    'time_zone', v_tz,
    'money_in', v_money,
    'refunds', v_refunds,
    'money_out', v_out,
    'net', v_in_total - v_ref_total - v_out_total,
    'days', v_days,
    'subscriptions', v_subs,
    'products', v_products,
    'cash_sessions', v_sessions,
    'cash_sessions_truncated', v_truncated,
    'previous', v_prev);
end;
$$;

revoke all on function public.report_range(uuid, date, date, date, date) from public, anon;
grant execute on function public.report_range(uuid, date, date, date, date) to authenticated;
