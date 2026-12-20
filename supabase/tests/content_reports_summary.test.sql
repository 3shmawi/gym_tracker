-- content_reports_summary and content_report_handled (pgTAP, migration 0061).
-- Run: supabase test db   (docs/designs/online_coaching.md C3a2)
begin;
create extension if not exists pgtap with schema extensions;

select plan(14);

create function pg_temp.as_role(p_role text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', p_role)::text, true);
  execute 'set local role ' || p_role;
end;
$$;
grant execute on function pg_temp.as_role(text) to public;

-- Empty table: zeros and null, all five reason keys.
select pg_temp.as_role('service_role');
select is(public.content_reports_summary(now() - interval '25 hours'),
  '{"open":0,"new":0,"oldest_open_at":null,"reasons":{"spam":0,"abuse":0,"sexual":0,"danger":0,"other":0}}'::jsonb,
  'no report: zeros, null, all reason keys');
reset role;

insert into public.content_reports (id, reason, body_copy, sender, message_created_at, created_at) values
  ('d1000000-0000-4000-8000-000000000001', 'spam', 'a', 'coach', now() - interval '3 days', '2026-12-10 07:45:00+00'),
  ('d1000000-0000-4000-8000-000000000002', 'abuse', 'b', 'coach', now() - interval '2 hours', now() - interval '1 hour'),
  ('d1000000-0000-4000-8000-000000000003', 'abuse', 'c', 'client', now() - interval '2 hours', now() - interval '2 hours'),
  ('d1000000-0000-4000-8000-000000000004', 'other', 'd', 'client', now() - interval '2 hours', now() - interval '30 minutes');

select pg_temp.as_role('service_role');
select is((public.content_reports_summary(now() - interval '25 hours')->>'open')::int, 4, 'open counts every unhandled report');
select is((public.content_reports_summary(now() - interval '25 hours')->>'new')::int, 3, 'new counts only those inside the window');
select is((public.content_reports_summary(now() + interval '1 hour')->>'new')::int, 0, 'a later window has no new report');
select is(public.content_reports_summary(now() - interval '25 hours')->>'oldest_open_at', '2026-12-10T07:00:00Z', 'oldest open is truncated to the hour');
select is(public.content_reports_summary(now() - interval '25 hours')->'reasons',
  '{"spam":1,"abuse":2,"sexual":0,"danger":0,"other":1}'::jsonb, 'reasons count the open reports, all five keys');

select lives_ok($$ select public.content_report_handled('d1000000-0000-4000-8000-000000000001') $$, 'service_role can close a report');
select is((public.content_reports_summary(now() - interval '25 hours')->>'open')::int, 3, 'a handled report leaves open');
select is(public.content_reports_summary(now() - interval '25 hours')->'reasons'->>'spam', '0', 'and leaves the reason count');
select ok(public.content_reports_summary(now() - interval '25 hours')->>'oldest_open_at' > '2026-12-10T08', 'the oldest open moves on');
reset role;

select pg_temp.as_role('anon');
select throws_ok($$ select public.content_reports_summary(now()) $$, '42501', null, 'anon cannot run the summary');
select throws_ok($$ select public.content_report_handled(gen_random_uuid()) $$, '42501', null, 'anon cannot close a report');
reset role;

select pg_temp.as_role('authenticated');
select throws_ok($$ select public.content_reports_summary(now()) $$, '42501', null, 'authenticated cannot run the summary');
select throws_ok($$ select public.content_report_handled(gen_random_uuid()) $$, '42501', null, 'authenticated cannot close a report');
reset role;

select * from finish();
rollback;
