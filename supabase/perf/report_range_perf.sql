-- Performance check for public.report_range (docs/designs/money_reports.md §8,
-- docs/performance.md). NOT part of `supabase test db`: run it with
-- scripts/perf_reports.sh against a local database that has the migrations.
--
-- Two gyms with two years of data each (1,500 customers; per day: 250
-- payments, 300 check-ins, 60 sales with 2 lines each, 4 expenses, 25
-- subscriptions, 2 cash sessions). Runs a 366-day call with its previous
-- period as the gym's owner, three times, and fails when the median is over
-- 2000 ms. Everything happens in one transaction that is rolled back, so the
-- database is left as it was.
\set ON_ERROR_STOP on
\timing off
begin;

create temp sequence sq;
create temp table perf_times (n int, ms numeric);
grant all on perf_times to authenticated;

insert into auth.users (id, email, is_anonymous)
values ('a0000000-0000-4000-8000-0000000000f1', 'perf-owner-1@example.test', false),
       ('a0000000-0000-4000-8000-0000000000f2', 'perf-owner-2@example.test', false);
insert into public.gyms (id, name, is_demo)
values ('d0000000-0000-4000-8000-0000000000f1', 'Perf Gym One', false),
       ('d0000000-0000-4000-8000-0000000000f2', 'Perf Gym Two', false);
insert into public.people (id, auth_user_id, display_name)
values ('c0000000-0000-4000-8000-0000000000f1', 'a0000000-0000-4000-8000-0000000000f1', 'Perf 1'),
       ('c0000000-0000-4000-8000-0000000000f2', 'a0000000-0000-4000-8000-0000000000f2', 'Perf 2');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
values ('e0000000-0000-4000-8000-0000000000f1', 'd0000000-0000-4000-8000-0000000000f1', 'c0000000-0000-4000-8000-0000000000f1', 'Owner', 'owner', 'active', now()),
       ('e0000000-0000-4000-8000-0000000000f2', 'd0000000-0000-4000-8000-0000000000f2', 'c0000000-0000-4000-8000-0000000000f2', 'Owner', 'owner', 'active', now());
insert into public.gym_desks (id, gym_id, device_name, key_hash, status, last_seen_at)
values ('f0000000-0000-4000-8000-0000000000f1', 'd0000000-0000-4000-8000-0000000000f1', 'PC', repeat('b', 64), 'active', now()),
       ('f0000000-0000-4000-8000-0000000000f2', 'd0000000-0000-4000-8000-0000000000f2', 'PC', repeat('c', 64), 'active', now());

create function pg_temp.fill(g uuid, d uuid) returns void language plpgsql as $f$
declare
  t0 date := (now() at time zone 'Africa/Cairo')::date - 729;
begin
  insert into public.desk_settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at, gym_id, desk_id, server_seq)
  values ('gym', 1, 'st1', 'tx-set', 'Africa/Cairo', 10, 500, '', '{}', 1, g, d, nextval('sq'));
  insert into public.desk_desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at, gym_id, desk_id, server_seq)
  values ('st1', 1, 'st1', 'tx-st1', 'Mona', 'owner', '[]', 1, 1, g, d, nextval('sq'));
  insert into public.desk_customers (id, created_at, staff_id, tx_id, name, barcode, source, updated_at, gym_id, desk_id, server_seq)
  select 'k' || n, 1, 'st1', 'tx-k' || n, 'Customer ' || n, 'bc' || n, 'desk', 1, g, d, nextval('sq') from generate_series(1, 1500) n;
  insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, list_price, "private", active, updated_at, gym_id, desk_id, server_seq)
  select 'pk' || n, 1, 'st1', 'tx-pk' || n, 'Package ' || n, 30, 30000, 0, 1, 1, g, d, nextval('sq') from generate_series(1, 6) n;
  insert into public.desk_products (id, created_at, staff_id, tx_id, name, price, active, updated_at, gym_id, desk_id, server_seq)
  select 'pr' || n, 1, 'st1', 'tx-pr' || n, 'Product ' || n, 1000, 1, 1, g, d, nextval('sq') from generate_series(1, 40) n;

  insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
  select 'sub' || x.day || '_' || x.i, (extract(epoch from ((t0 + x.day)::timestamp + interval '10 hours') at time zone 'Africa/Cairo') * 1000)::bigint + x.i,
         'st1', 'tx-sub' || x.day || '_' || x.i, 'k' || (1 + (x.day * 25 + x.i) % 1500), 'pk' || (1 + x.i % 6), 'Package ' || (1 + x.i % 6), 30,
         t0 + x.day, 30000, 0, 30000, 'desk', g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 25) i) x;
  insert into public.desk_sales (id, created_at, staff_id, tx_id, kind, on_credit, business_date, gym_id, desk_id, server_seq)
  select 'sa' || x.day || '_' || x.i, 1, 'st1', 'tx-sa' || x.day || '_' || x.i, 'sale', 0, t0 + x.day, g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 60) i) x;
  insert into public.desk_sale_lines (id, created_at, staff_id, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price, gym_id, desk_id, server_seq)
  select 'sl' || x.day || '_' || x.i || '_' || x.l, 1, 'st1', 'tx-sa' || x.day || '_' || x.i, 'sa' || x.day || '_' || x.i, 'pr' || (1 + (x.i + x.l) % 40), 2, 1000, 0, 2000, g, d, nextval('sq')
    from (select day, i, l from generate_series(0, 729) day, generate_series(1, 60) i, generate_series(1, 2) l) x;
  -- 250 payments a day: 60 on sales, 25 on subscriptions, 165 collections.
  insert into public.desk_payments (id, created_at, staff_id, tx_id, kind, amount, method, subscription_id, sale_id, business_date, source, gym_id, desk_id, server_seq)
  select 'pay' || x.day || '_' || x.i, 1, 'st1',
         case when x.i <= 60 then 'tx-sa' || x.day || '_' || x.i when x.i <= 85 then 'tx-sub' || x.day || '_' || (x.i - 60) else 'tx-col' || x.day || '_' || x.i end,
         'payment', 1000 + x.i, (array['cash', 'card', 'wallet', 'transfer'])[1 + x.i % 4],
         case when x.i > 60 and x.i <= 85 then 'sub' || x.day || '_' || (x.i - 60) end,
         case when x.i <= 60 then 'sa' || x.day || '_' || x.i end,
         t0 + x.day, 'desk', g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 250) i) x;
  insert into public.desk_expenses (id, created_at, staff_id, tx_id, category, amount, kind, paid_from_drawer, business_date, gym_id, desk_id, server_seq)
  select 'ex' || x.day || '_' || x.i, 1, 'st1', 'tx-ex' || x.day || '_' || x.i, (array['rent', 'cleaning', 'stock_purchase', 'utilities'])[x.i], 500 + x.i, 'expense', 0, t0 + x.day, g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 4) i) x;
  insert into public.desk_check_ins (id, created_at, staff_id, tx_id, customer_id, "at", result, business_date, gym_id, desk_id, server_seq)
  select 'ci' || x.day || '_' || x.i, 1, 'st1', 'tx-ci' || x.day || '_' || x.i, 'k' || (1 + (x.day * 300 + x.i) % 1500), 1, 'ok', t0 + x.day, g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 300) i) x;
  insert into public.desk_cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, "float", counted, expected, gym_id, desk_id, server_seq)
  select case k when 'opened' then 'cs' || x.day || '_' || x.i else 'cc' || x.day || '_' || x.i end,
         (extract(epoch from ((t0 + x.day)::timestamp + case when x.i = 1 then interval '8 hours' else interval '14 hours' end + case k when 'closed' then interval '6 hours' else interval '0' end) at time zone 'Africa/Cairo') * 1000)::bigint,
         'st1', 'tx-cs' || k || x.day || '_' || x.i, 'cs' || x.day || '_' || x.i, k,
         case k when 'opened' then 5000 end, case k when 'closed' then 50000 end, case k when 'closed' then 50100 end, g, d, nextval('sq')
    from (select day, i from generate_series(0, 729) day, generate_series(1, 2) i) x, (values ('opened'), ('closed')) as kk (k)
   order by 2;
end $f$;

select pg_temp.fill('d0000000-0000-4000-8000-0000000000f1', 'f0000000-0000-4000-8000-0000000000f1');
select pg_temp.fill('d0000000-0000-4000-8000-0000000000f2', 'f0000000-0000-4000-8000-0000000000f2');
analyze;

set local role authenticated;
set local request.jwt.claims = '{"sub":"a0000000-0000-4000-8000-0000000000f1","role":"authenticated","is_anonymous":false}';
do $do$
declare
  t timestamptz;
  v_today date := (now() at time zone 'Africa/Cairo')::date;
  v_json jsonb;
begin
  for n in 1..3 loop
    t := clock_timestamp();
    v_json := public.report_range('d0000000-0000-4000-8000-0000000000f1', v_today - 365, v_today,
                                  v_today - 731, v_today - 366);
    insert into perf_times values (n, round(extract(epoch from clock_timestamp() - t) * 1000, 1));
  end loop;
  raise notice 'report_range 366 days + previous: % rows of days, % bytes', jsonb_array_length(v_json->'days'), length(v_json::text);
end $do$;
reset role;
reset request.jwt.claims;

select 'report_range 366 days + previous period (ms, 3 runs): ' || string_agg(ms::text, ', ' order by n)
       || ' / median ' || (select percentile_cont(0.5) within group (order by ms) from perf_times) as result from perf_times;
do $do$
declare m numeric := (select percentile_cont(0.5) within group (order by ms) from perf_times);
begin
  if m > 2000 then
    raise exception 'report_range is too slow: median % ms (limit 2000 ms)', m;
  end if;
end $do$;
-- N2's followup_list (under 1 s) is timed here once N2b adds it.
rollback;
