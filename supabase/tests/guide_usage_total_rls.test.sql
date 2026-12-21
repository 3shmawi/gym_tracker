-- In-app guide total quota table (pgTAP, migration 0063): RLS and grants.
-- The counting logic is proved in guide_usage_rls.test.sql.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, is_anonymous) values ('a6310000-0000-4000-8000-000000000001', false);
insert into public.guide_usage_total (day, count) values ((now() at time zone 'utc')::date, 5);

select ok((select relrowsecurity from pg_class where oid = 'public.guide_usage_total'::regclass), 'RLS is on');
select is((select count(*)::int from pg_policies where tablename = 'guide_usage_total'), 0, 'with no policy');

select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
select throws_ok($$ select * from public.guide_usage_total $$, '42501', null, 'anon cannot read it');
select throws_ok($$ insert into public.guide_usage_total (day) values (current_date + 1) $$, '42501', null, 'anon cannot insert');
select throws_ok($$ update public.guide_usage_total set count = 0 $$, '42501', null, 'anon cannot update');
select throws_ok($$ delete from public.guide_usage_total $$, '42501', null, 'anon cannot delete');
reset role;

select set_config('request.jwt.claims', '{"sub":"a6310000-0000-4000-8000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select * from public.guide_usage_total $$, '42501', null, 'authenticated cannot read it');
select throws_ok($$ insert into public.guide_usage_total (day) values (current_date + 1) $$, '42501', null, 'authenticated cannot insert');
select throws_ok($$ update public.guide_usage_total set count = 0 $$, '42501', null, 'authenticated cannot update');
select throws_ok($$ delete from public.guide_usage_total $$, '42501', null, 'authenticated cannot delete');
reset role;

select is((select count from public.guide_usage_total where day = (now() at time zone 'utc')::date), 5, 'and the count was never touched');

select * from finish();
rollback;
