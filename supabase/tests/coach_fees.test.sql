-- Online coaching C4a1: coach fees, the server (pgTAP, migration 0062).
-- Run: supabase test db   (docs/designs/online_coaching.md §6.4, §9.3, §11.1, D9, D10)
begin;
create extension if not exists pgtap with schema extensions;
select plan(136);

-- Fixture ---------------------------------------------------------------
--   persons: 01 coach 1, 02 coach 2, 03 A (main), 04 B (summary), 05 C (summary, no fee),
--   06 owner of the normal gym G, 07 captain of G, 08 L (left 1 day ago), 09 M (left 31 days),
--   10 R (came back: fee row from an earlier stay), 11 S (rate limit), 12 T (paging),
--   14 U (retention: left 31 days ago), 15 V (left 29 days ago), 16 W (active, retention).
--   Memberships: e..NN = person NN in coach 1's space (A also in G: e..a3).
insert into auth.users (id, is_anonymous)
select ('a9620000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, false
  from generate_series(1, 16) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9620000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9620000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 16) as n;
insert into public.gyms (id, name, kind) values
  ('d9620000-0000-4000-8000-00000000000a', 'Gym G', 'gym'),
  ('d9620000-0000-4000-8000-00000000000b', 'Coach 1', 'coach'),
  ('d9620000-0000-4000-8000-00000000000c', 'Coach 2', 'coach');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9620000-0000-4000-8000-00000000000b', 'c9620000-0000-4000-8000-000000000001'),
  ('d9620000-0000-4000-8000-00000000000c', 'c9620000-0000-4000-8000-000000000002');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at) values
  ('e9620000-0000-4000-8000-000000000006', 'd9620000-0000-4000-8000-00000000000a', 'c9620000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', now() - interval '90 days', null),
  ('e9620000-0000-4000-8000-000000000007', 'd9620000-0000-4000-8000-00000000000a', 'c9620000-0000-4000-8000-000000000007', 'Captain G', 'captain', 'active', now() - interval '90 days', null),
  ('e9620000-0000-4000-8000-0000000000a3', 'd9620000-0000-4000-8000-00000000000a', 'c9620000-0000-4000-8000-000000000003', 'A in G', 'trainee', 'active', now() - interval '90 days', null),
  ('e9620000-0000-4000-8000-000000000001', 'd9620000-0000-4000-8000-00000000000b', 'c9620000-0000-4000-8000-000000000001', 'Coach 1', 'owner', 'active', now() - interval '90 days', null),
  ('e9620000-0000-4000-8000-000000000002', 'd9620000-0000-4000-8000-00000000000c', 'c9620000-0000-4000-8000-000000000002', 'Coach 2', 'owner', 'active', now() - interval '90 days', null);
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at)
select ('e9620000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'd9620000-0000-4000-8000-00000000000b',
       ('c9620000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'Client ' || n, 'trainee',
       case when n in (8, 9, 14, 15) then 'ended' else 'active' end,
       case n when 10 then now() - interval '1 hour' else now() - interval '90 days' end,
       case n when 8 then now() - interval '1 day' when 9 then now() - interval '31 days'
              when 14 then now() - interval '31 days' when 15 then now() - interval '29 days' end
  from generate_series(3, 16) as n where n not in (6, 7, 13);

create function pg_temp.m(p_n int) returns uuid language sql immutable as $$
  select ('e9620000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.key(p_n int) returns uuid language sql immutable as $$
  select ('f9620000-0000-4000-8000-00000000' || lpad(p_n::text, 4, '0'))::uuid $$;
create function pg_temp.gid() returns uuid language sql immutable as $$
  select 'd9620000-0000-4000-8000-00000000000b'::uuid $$;
create function pg_temp.today() returns date language sql stable security definer as $$
  select (now() at time zone private.coach_zone(pg_temp.gid()))::date $$;
create function pg_temp.login(p_n int, p_anon boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9620000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
    'role', 'authenticated', 'is_anonymous', p_anon)::text, true);
  set local role authenticated;
end;
$$;
create function pg_temp.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
end;
$$;
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
-- Record a payment: the full answer.
create function pg_temp.rec(p_mem uuid, p_key uuid, p_amount bigint, p_method text, p_on date,
                            p_months int, p_note text default null)
returns jsonb language sql as $$
  select public.record_coach_payment(p_mem, p_key, p_amount, p_method, p_on, p_months, p_note) $$;
-- Its error word, or 'ok'.
create function pg_temp.recw(p_mem uuid, p_key uuid, p_amount bigint, p_method text, p_on date,
                             p_months int, p_note text default null)
returns text language sql as $$
  select coalesce(pg_temp.rec(p_mem, p_key, p_amount, p_method, p_on, p_months, p_note) ->> 'error', 'ok') $$;
grant execute on function pg_temp.m(int), pg_temp.key(int), pg_temp.gid(), pg_temp.today(),
  pg_temp.login(int, boolean), pg_temp.anon(), pg_temp.back(),
  pg_temp.rec(uuid, uuid, bigint, text, date, int, text),
  pg_temp.recw(uuid, uuid, bigint, text, date, int, text) to public;

create function pg_temp.payid(p_k int) returns uuid language sql stable security definer as $$
  select id from public.coach_payments where client_key = pg_temp.key(p_k) $$;
create function pg_temp.paycreated(p_k int) returns timestamptz language sql stable security definer as $$
  select created_at from public.coach_payments where client_key = pg_temp.key(p_k) $$;
create function pg_temp.paynote(p_k int) returns text language sql stable security definer as $$
  select note from public.coach_payments where client_key = pg_temp.key(p_k) $$;
create function pg_temp.paycount(p_k int) returns int language sql stable security definer as $$
  select count(*)::int from public.coach_payments where client_key = pg_temp.key(p_k) $$;
grant execute on function pg_temp.payid(int), pg_temp.paycreated(int), pg_temp.paynote(int), pg_temp.paycount(int) to public;

-- `supabase db start` runs no Realtime service: record the signals instead.
create temp table rt_sent (topic text, kind text);
grant insert, select, delete on rt_sent to public;
create or replace function public.realtime_signal(p_topic text, p_kind text)
returns void language sql security definer set search_path = '' as $f$
  insert into pg_temp.rt_sent values (p_topic, p_kind)
$f$;

-- Set the fee ---------------------------------------------------------------
select pg_temp.login(1);
select is(public.set_coach_fee(pg_temp.m(3), 150000)->>'ok', 'true', 'the coach sets A''s fee');
select is((public.coach_payments_page(pg_temp.m(3))->'fee'->>'monthly_fee')::bigint, 150000::bigint, 'the page shows the fee');
select is(public.coach_payments_page(pg_temp.m(3))->'fee'->>'currency', 'EGP', 'in EGP');
select is(public.set_coach_fee(pg_temp.m(3), 200000)->>'ok', 'true', 'the fee can change');
select is((public.coach_payments_page(pg_temp.m(3))->'fee'->>'monthly_fee')::bigint, 200000::bigint, 'the new fee is stored');
select is(public.set_coach_fee(pg_temp.m(3), 0)->>'ok', 'true', 'a fee of 0 is allowed');
select is(public.set_coach_fee(pg_temp.m(3), -1)->>'error', 'invalid', 'a negative fee is invalid');
select is(public.set_coach_fee(pg_temp.m(3), 100000001)->>'error', 'invalid', 'a fee over 1,000,000 EGP is invalid');
select is(public.set_coach_fee(pg_temp.m(3), null)->>'error', 'invalid', 'a null fee is invalid');
select is(public.set_coach_fee(null, 100)->>'error', 'not_found', 'a null membership is not_found');
select is(public.set_coach_fee(gen_random_uuid(), 100)->>'error', 'not_found', 'an unknown membership is not_found');
select is(public.set_coach_fee(pg_temp.m(1), 100)->>'error', 'not_found', 'the coach''s own membership is not_found');
select public.set_coach_fee(pg_temp.m(3), 150000);

-- Record: paid_until ----------------------------------------------------------
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(1), 150000, 'cash', pg_temp.today() - 100, 1)->>'paid_until',
          (pg_temp.today() - 100 + interval '1 month')::date::text, 'the first payment: paid_until = paid_on + 1 month');
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(2), 150000, 'instapay', pg_temp.today() - 90, 1, 'second')->>'paid_until',
          (pg_temp.today() - 100 + interval '2 months')::date::text,
          'a payment before the end extends from paid_until (a gap-free renew)');
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(3), 300000, 'wallet', pg_temp.today() - 10, 2)->>'paid_until',
          (pg_temp.today() - 10 + interval '2 months')::date::text,
          'a late payment after a gap starts from its own paid_on');
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(4), 1000000, 'bank', pg_temp.today() - 5, 12)->>'paid_until',
          (pg_temp.today() - 10 + interval '14 months')::date::text, '12 months extend by a year');
select pg_temp.back();
select is((select paid_until from public.coach_fees where membership_id = pg_temp.m(3)),
          (pg_temp.today() - 10 + interval '14 months')::date, 'coach_fees.paid_until is stored');
select is((select monthly_fee from public.coach_fees where membership_id = pg_temp.m(3)), 150000::bigint, 'recording keeps the fee');

-- Idempotency -------------------------------------------------------------------
select pg_temp.login(1);
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(2), 150000, 'instapay', pg_temp.today() - 90, 1, 'second')->>'duplicate', 'true', 'the same client_key answers duplicate');
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(2), 999, 'cash', pg_temp.today(), 3)->>'id',
          pg_temp.payid(2)::text,
          'with the stored row''s id, even if the retry differs');
select pg_temp.back();
select is((select count(*)::int from public.coach_payments where membership_id = pg_temp.m(3)), 4, 'no second row');

-- Void recomputes (void the middle one) ----------------------------------------------
select pg_temp.login(1);
select is(public.void_coach_payment(pg_temp.payid(3))->>'paid_until',
          (pg_temp.today() - 5 + interval '12 months')::date::text, 'void of the 3rd: the 4th starts from its own date');
select is(public.void_coach_payment(pg_temp.payid(3))->>'duplicate', 'true', 'void twice answers duplicate');
select is(public.void_coach_payment(pg_temp.payid(3))->>'paid_until',
          (pg_temp.today() - 5 + interval '12 months')::date::text, 'and the same date');
select is(public.void_coach_payment(pg_temp.payid(4))->>'paid_until',
          (pg_temp.today() - 100 + interval '2 months')::date::text, 'void of the last: back to the first two');
select is(public.void_coach_payment(pg_temp.payid(1))->>'paid_until',
          (pg_temp.today() - 90 + interval '1 month')::date::text, 'void of the first: the second alone');
select is(public.void_coach_payment(pg_temp.payid(2))->>'ok', 'true', 'void the last live one');
select pg_temp.back();
select is((select paid_until from public.coach_fees where membership_id = pg_temp.m(3)), null::date, 'no live payment: paid_until is null');
select pg_temp.login(1);
select is(public.void_coach_payment(gen_random_uuid())->>'error', 'not_found', 'an unknown payment is not_found');
select is(public.void_coach_payment(null)->>'error', 'not_found', 'a null payment is not_found');

-- Month-end dates ----------------------------------------------------------------------
-- The latest Jan 31 that is not in the future.
create function pg_temp.jan31() returns date language sql stable as $$
  select case when make_date(extract(year from pg_temp.today())::int, 1, 31) <= pg_temp.today()
              then make_date(extract(year from pg_temp.today())::int, 1, 31)
              else make_date(extract(year from pg_temp.today())::int - 1, 1, 31) end $$;
grant execute on function pg_temp.jan31() to public;
select is(extract(day from (pg_temp.rec(pg_temp.m(4), pg_temp.key(20), 100, 'cash', pg_temp.jan31(), 1)->>'paid_until')::date)::int >= 28
          and extract(day from (pg_temp.jan31() + interval '1 month')::date) in (28, 29), true,
          'Jan 31 + 1 month is the end of February (28 or 29)');
select is(pg_temp.rec(pg_temp.m(4), pg_temp.key(21), 100, 'cash', pg_temp.jan31(), 1)->>'duplicate', null, 'a new key on the same date is a new payment');
select pg_temp.back();
select is((select paid_until from public.coach_fees where membership_id = pg_temp.m(4)),
          (pg_temp.jan31() + interval '1 month' + interval '1 month')::date,
          'two payments on Jan 31: Feb end + 1 month');
select pg_temp.login(1);

-- Validation -------------------------------------------------------------------------------
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(30), 0, 'cash', pg_temp.today(), 1), 'invalid', 'amount 0 is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(30), -5, 'cash', pg_temp.today(), 1), 'invalid', 'a negative amount is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(30), 100000001, 'cash', pg_temp.today(), 1), 'invalid', 'an amount over the cap is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(30), 100000000, 'cash', pg_temp.today(), 1), 'ok', 'the cap itself is fine');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'paypal', pg_temp.today(), 1), 'invalid', 'a bad method is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'CASH', pg_temp.today(), 1), 'invalid', 'the method is case-sensitive');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), 0), 'invalid', 'covers 0 is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), 13), 'invalid', 'covers 13 is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today() - 367, 1), 'invalid', 'a date older than 366 days is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(32), 100, 'other', pg_temp.today() - 366, 1), 'ok', '366 days ago is fine');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today() + 2, 1), 'invalid', 'a date 2 days ahead is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(33), 100, 'other', pg_temp.today() + 1, 1), 'ok', 'tomorrow (zone difference) is fine');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), 1, repeat('x', 201)), 'invalid', 'a note of 201 characters is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(34), 100, 'other', pg_temp.today(), 1, repeat('x', 200)), 'ok', 'a note of 200 is fine');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), 1, 'a' || chr(7) || 'b'), 'invalid', 'a control character in the note is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), 1, 'a' || chr(8238) || 'b'), 'invalid', 'a bidi control in the note is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(35), 100, 'other', pg_temp.today(), 1, '   '), 'ok', 'a blank note is stored as null');
select is(pg_temp.paynote(35), null, 'the stored note is null');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(36), 100, 'other', pg_temp.today(), 1, '  hi  '), 'ok', 'a note is trimmed');
select is(pg_temp.paynote(36), 'hi', 'the stored note is trimmed');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(37), 100, 'other', pg_temp.today(), 1, '''); drop table public.coach_fees; --'), 'ok', 'an injection-like note is plain text');
select is((select count(*)::int from pg_class where oid = 'public.coach_fees'::regclass), 1, 'and nothing was dropped');
select is(pg_temp.recw(pg_temp.m(3), null, 100, 'other', pg_temp.today(), 1), 'invalid', 'a null key is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), null, 'other', pg_temp.today(), 1), 'invalid', 'a null amount is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, null, pg_temp.today(), 1), 'invalid', 'a null method is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', null, 1), 'invalid', 'a null date is invalid');
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(31), 100, 'other', pg_temp.today(), null), 'invalid', 'a null covers is invalid');
select pg_temp.back();
select is(pg_temp.paycount(31), 0, 'no invalid call stored a row');

-- Who may ------------------------------------------------------------------------------------
create function pg_temp.pid() returns uuid language sql stable security definer as $$
  select id from public.coach_payments where membership_id = pg_temp.m(3) and client_key = pg_temp.key(32) $$;
grant execute on function pg_temp.pid() to public;
select pg_temp.login(2);
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'another coach cannot record');
select is(public.set_coach_fee(pg_temp.m(3), 5)->>'error', 'not_found', 'another coach cannot set a fee');
select is(public.void_coach_payment(pg_temp.pid())->>'error', 'not_found', 'another coach cannot void');
select is(public.coach_payments_page(pg_temp.m(3))->>'error', 'not_found', 'another coach cannot read the page');
select is(public.coach_fees_summary(pg_temp.gid())->>'error', 'not_found', 'another coach cannot read the summary');
select pg_temp.back();
select pg_temp.login(7);
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'a captain of a normal gym cannot record');
select is(public.coach_fees_summary(pg_temp.gid())->>'error', 'not_found', 'nor read the summary');
select pg_temp.back();
select pg_temp.login(6);
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'the owner of a normal gym cannot record');
select is(public.coach_payments_page(pg_temp.m(3))->>'error', 'not_found', 'nor read the page');
select is(public.coach_fees_summary(pg_temp.gid())->>'error', 'not_found', 'nor the summary');
select pg_temp.back();
select pg_temp.login(3);
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'the client cannot record');
select is(public.set_coach_fee(pg_temp.m(3), 5)->>'error', 'not_found', 'the client cannot set a fee');
select is(public.void_coach_payment(pg_temp.pid())->>'error', 'not_found', 'the client cannot void');
select is(public.coach_payments_page(pg_temp.m(3))->>'error', 'not_found', 'the client cannot read the page');
select is(public.coach_fees_summary(pg_temp.gid())->>'error', 'not_found', 'the client cannot read the summary');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.record_coach_payment(gen_random_uuid(), gen_random_uuid(), 1, 'cash', current_date, 1) $$, '42501', null, 'anon cannot call record');
select throws_ok($$ select public.my_coach_fee(gen_random_uuid()) $$, '42501', null, 'anon cannot call my_coach_fee');
select pg_temp.back();
select pg_temp.login(1, true);
select is(pg_temp.recw(pg_temp.m(3), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'an anonymous session of the coach cannot record');
select pg_temp.back();
select pg_temp.login(1);
select is(pg_temp.recw(pg_temp.m(8), pg_temp.key(40), 100, 'cash', pg_temp.today(), 1), 'not_found', 'an ended client: record is not_found');
select is(public.set_coach_fee(pg_temp.m(8), 5)->>'error', 'not_found', 'an ended client: set fee is not_found');
select is(public.coach_payments_page(pg_temp.m(8))->>'error', 'not_found', 'an ended client: the page is not_found');
select pg_temp.back();
-- A payment of an ended client cannot be voided by the coach.
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months)
values (pg_temp.gid(), pg_temp.m(8), pg_temp.key(41), 100, 'cash', current_date, 1);
select pg_temp.login(1);
select is(public.void_coach_payment(pg_temp.payid(41))->>'error', 'not_found', 'an ended client: void is not_found');
select pg_temp.back();

-- Tables are for trainees of a coach space only ------------------------------------------------
select throws_ok($$ insert into public.coach_fees (membership_id, gym_id, monthly_fee)
  values ('e9620000-0000-4000-8000-0000000000a3', 'd9620000-0000-4000-8000-00000000000a', 100) $$,
  '22023', 'coach_client_only', 'a fee on a normal gym membership is refused');
select throws_ok($$ insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months)
  values ('d9620000-0000-4000-8000-00000000000a', 'e9620000-0000-4000-8000-0000000000a3', gen_random_uuid(), 100, 'cash', current_date, 1) $$,
  '22023', 'coach_client_only', 'a payment on a normal gym membership is refused');
select throws_ok($$ insert into public.coach_fees (membership_id, gym_id, monthly_fee)
  values ('e9620000-0000-4000-8000-000000000001', 'd9620000-0000-4000-8000-00000000000b', 100) $$,
  '22023', 'coach_client_only', 'a fee on the coach''s own (owner) membership is refused');
select throws_ok($$ insert into public.coach_fees (membership_id, gym_id, monthly_fee, currency)
  values ('e9620000-0000-4000-8000-000000000011', 'd9620000-0000-4000-8000-00000000000b', 100, 'USD') $$,
  '23514', null, 'a currency other than EGP is refused');

-- Rate limit: 200 payments a day per space -------------------------------------------------------
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months)
select pg_temp.gid(), pg_temp.m(11), gen_random_uuid(), 100, 'cash', current_date, 1
  from generate_series(1, 200 - (select count(*)::int from public.coach_payments
                                  where gym_id = pg_temp.gid() and created_at > now() - interval '24 hours'));
select is((select count(*)::int from public.coach_payments where gym_id = pg_temp.gid() and created_at > now() - interval '24 hours'), 200, 'the space is at 200 payments today');
select pg_temp.login(1);
select is(pg_temp.recw(pg_temp.m(11), pg_temp.key(50), 100, 'cash', pg_temp.today(), 1), 'rate_limited', 'the 201st is rate limited');
select is(pg_temp.rec(pg_temp.m(3), pg_temp.key(2), 1, 'cash', pg_temp.today(), 1)->>'duplicate', 'true', 'a retry of a stored key still answers duplicate at the limit');
select pg_temp.back();
update public.coach_payments set created_at = now() - interval '25 hours' where membership_id = pg_temp.m(11);
select pg_temp.login(1);
select is(pg_temp.recw(pg_temp.m(11), pg_temp.key(50), 100, 'cash', pg_temp.today(), 1), 'ok', 'a day later it works again');
select pg_temp.back();

-- Signals ------------------------------------------------------------------------------------------
delete from rt_sent;
select pg_temp.login(1);
select pg_temp.rec(pg_temp.m(12), pg_temp.key(60), 100, 'cash', pg_temp.today(), 1);
select is((select count(*)::int from rt_sent where topic = 'person:c9620000-0000-4000-8000-000000000012' and kind = 'fees'), 1, 'record signals the client with kind fees');
select pg_temp.rec(pg_temp.m(12), pg_temp.key(60), 100, 'cash', pg_temp.today(), 1);
select is((select count(*)::int from rt_sent), 1, 'a duplicate sends no second signal');
select public.void_coach_payment(pg_temp.payid(60));
select is((select count(*)::int from rt_sent where kind = 'fees'), 2, 'void signals again');
select pg_temp.back();

-- Page: keyset, newest first, voided flag, current stay ------------------------------------------------
select pg_temp.login(1);
select pg_temp.rec(pg_temp.m(12), pg_temp.key(61 + n), 1000 + n, 'cash', pg_temp.today() - n, 1) from generate_series(0, 5) as n;
select pg_temp.back();
-- Inside one transaction every row has the same now(): give them distinct creation times.
update public.coach_payments
   set created_at = now() - (pg_temp.today() - paid_on) * interval '1 minute'
                    - case when voided_at is not null then interval '30 seconds' else interval '0' end
 where membership_id = pg_temp.m(12);
select pg_temp.login(1);
select is(jsonb_array_length(public.coach_payments_page(pg_temp.m(12), null, null, 3)->'payments'), 3, 'the page returns the limit');
select is(public.coach_payments_page(pg_temp.m(12), null, null, 3)->>'more', 'true', 'and says there is more');
select is((public.coach_payments_page(pg_temp.m(12), null, null, 3)->'payments'->0->>'amount')::int, 1000, 'newest paid_on first');
select is(jsonb_array_length(public.coach_payments_page(pg_temp.m(12), pg_temp.today() - 2, pg_temp.paycreated(63), 50)->'payments'), 3,
          'the keyset continues after the 4th row (3 older ones)');
select is(public.coach_payments_page(pg_temp.m(12), pg_temp.today() - 2, pg_temp.paycreated(63), 50)->>'more', 'false', 'the last page has no more');
select is(public.coach_payments_page(pg_temp.m(12), pg_temp.today(), null)->>'error', 'invalid', 'half a cursor is invalid');
select is(jsonb_array_length(public.coach_payments_page(pg_temp.m(12), null, null, 0)->'payments'), 1, 'a limit of 0 is clamped to 1');
select is(jsonb_array_length(public.coach_payments_page(pg_temp.m(12), null, null, 1000)->'payments'), 7, 'a big limit is clamped (all 7 here)');
select is((select count(*)::int from jsonb_array_elements(public.coach_payments_page(pg_temp.m(12), null, null, 50)->'payments') e where (e->>'voided')::boolean), 1, 'the voided one is shown flagged');
select is((public.coach_payments_page(pg_temp.m(5))->'fee'), 'null'::jsonb, 'no fee row: fee is null');
select pg_temp.back();

-- A client who came back: the old stay says nothing ------------------------------------------------------
insert into public.coach_fees (membership_id, gym_id, monthly_fee, paid_until, updated_at)
values (pg_temp.m(10), pg_temp.gid(), 50000, current_date + 100, now() - interval '30 days');
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months, created_at)
values (pg_temp.gid(), pg_temp.m(10), pg_temp.key(70), 50000, 'cash', current_date - 30, 3, now() - interval '30 days');
select pg_temp.login(1);
select is(jsonb_array_length(public.coach_payments_page(pg_temp.m(10))->'payments'), 0, 'the page hides the earlier stay''s payments');
select is(public.coach_payments_page(pg_temp.m(10))->'fee'->>'paid_until', null, 'and its date');
select is(public.void_coach_payment(pg_temp.payid(70))->>'error', 'not_found', 'an earlier stay''s payment cannot be voided');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(10)::text), 'none', 'the summary says none for it');
select pg_temp.back();
select pg_temp.login(10);
select is(public.my_coach_fee(pg_temp.m(10))->>'paid_until', null, 'the client sees no date from the earlier stay');
select pg_temp.back();
select pg_temp.login(1);
select is(public.set_coach_fee(pg_temp.m(10), 70000)->>'ok', 'true', 'set fee in the new stay');
select pg_temp.back();
select is((select paid_until from public.coach_fees where membership_id = pg_temp.m(10)), null::date, 'and it clears the old date');
select pg_temp.login(1);

-- Summary ------------------------------------------------------------------------------------------------
-- Clients: 03 A (voided all: none), 04 B, 05 C, 10 R, 11 S, 12 T, 16 W; ended ones are not listed.
select is(public.coach_fees_summary(pg_temp.gid())->>'today', pg_temp.today()::text, 'today is the coach-local date');
select is(jsonb_array_length(public.coach_fees_summary(pg_temp.gid())->'clients'), 7, 'only active clients are listed');
select is((select c ->> 'membership_id' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(8)::text), null, 'an ended client is not listed');
select pg_temp.back();
-- Controlled states by writing the rows directly.
insert into public.coach_fees (membership_id, gym_id, monthly_fee, paid_until) values
  (pg_temp.m(5), pg_temp.gid(), 1, pg_temp.today() - 1),
  (pg_temp.m(16), pg_temp.gid(), 1, pg_temp.today() + 8);
update public.coach_fees set paid_until = null where membership_id = pg_temp.m(3);
update public.coach_fees set paid_until = pg_temp.today() + 200 where membership_id = pg_temp.m(4);
update public.coach_fees set paid_until = pg_temp.today() where membership_id = pg_temp.m(12);
update public.coach_fees set paid_until = pg_temp.today() + 7 where membership_id = pg_temp.m(11);
select pg_temp.login(1);
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(3)::text), 'none', 'null paid_until: none');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(5)::text), 'due', 'paid_until yesterday: due');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(12)::text), 'due_soon', 'paid_until today: due_soon');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(11)::text), 'due_soon', 'paid_until today + 7: due_soon');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(16)::text), 'paid', 'paid_until today + 8: paid');
select is((select c ->> 'state' from jsonb_array_elements(public.coach_fees_summary(pg_temp.gid())->'clients') c where c ->> 'membership_id' = pg_temp.m(4)::text), 'paid', 'a long paid_until: paid');
select pg_temp.back();
-- month_total: only live payments of the current coach-local month, current stays, active clients.
delete from public.coach_payments;
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months, voided_at, created_at) values
  (pg_temp.gid(), pg_temp.m(3), pg_temp.key(80), 1000, 'cash', date_trunc('month', pg_temp.today())::date, 1, null, now()),
  (pg_temp.gid(), pg_temp.m(4), pg_temp.key(81), 2000, 'cash', pg_temp.today(), 1, null, now()),
  (pg_temp.gid(), pg_temp.m(4), pg_temp.key(82), 4000, 'cash', pg_temp.today(), 1, now(), now()),
  (pg_temp.gid(), pg_temp.m(5), pg_temp.key(83), 8000, 'cash', date_trunc('month', pg_temp.today())::date - 1, 1, null, now()),
  (pg_temp.gid(), pg_temp.m(10), pg_temp.key(84), 16000, 'cash', pg_temp.today(), 1, null, now() - interval '30 days'),
  (pg_temp.gid(), pg_temp.m(8), pg_temp.key(85), 32000, 'cash', pg_temp.today(), 1, null, now() - interval '30 days');
select pg_temp.login(1);
select is((public.coach_fees_summary(pg_temp.gid())->>'month_total')::bigint, 3000::bigint,
          'month_total: live, this month, current stay, active clients only');
select pg_temp.back();

-- my_coach_fee: a date and nothing else ------------------------------------------------------------------------
update public.coach_fees set paid_until = pg_temp.today() + 30, updated_at = now() where membership_id = pg_temp.m(4);
select pg_temp.login(4);
select is(public.my_coach_fee(pg_temp.m(4)), jsonb_build_object('ok', true, 'paid_until', pg_temp.today() + 30), 'the client gets {ok, paid_until} and nothing else');
select is(public.my_coach_fee(pg_temp.m(3))->>'error', 'not_found', 'another client''s membership is not_found');
select pg_temp.back();
select pg_temp.login(5);
select is(public.my_coach_fee(pg_temp.m(5))->>'paid_until', (pg_temp.today() - 1)::text, 'an overdue date is still just a date');
select is(public.my_coach_fee(null)->>'error', 'not_found', 'null is not_found');
select pg_temp.back();
select pg_temp.login(8);
select is(public.my_coach_fee(pg_temp.m(8))->>'error', 'not_found', 'an ended client is not_found');
select pg_temp.back();
select pg_temp.login(1);
select is(public.my_coach_fee(pg_temp.m(4))->>'error', 'not_found', 'the coach cannot use my_coach_fee');
select pg_temp.back();
select pg_temp.login(3);
select is(public.my_coach_fee(('e9620000-0000-4000-8000-0000000000a3')::uuid)->>'error', 'not_found', 'a normal gym membership is not_found');
select pg_temp.back();

-- Retention -----------------------------------------------------------------------------------------------------
delete from public.coach_payments;
delete from public.coach_fees;
insert into public.coach_fees (membership_id, gym_id, monthly_fee) values
  (pg_temp.m(14), pg_temp.gid(), 1), (pg_temp.m(15), pg_temp.gid(), 1), (pg_temp.m(16), pg_temp.gid(), 1);
insert into public.coach_payments (gym_id, membership_id, client_key, amount, method, paid_on, covers_months) values
  (pg_temp.gid(), pg_temp.m(14), pg_temp.key(90), 1, 'cash', current_date, 1),
  (pg_temp.gid(), pg_temp.m(15), pg_temp.key(91), 1, 'cash', current_date, 1),
  (pg_temp.gid(), pg_temp.m(16), pg_temp.key(92), 1, 'cash', current_date, 1);
select is(private.purge_coach_threads(), 2::bigint, 'the purge counts what it deleted (a fee and a payment of the 31-day client)');
select is((select count(*)::int from public.coach_fees where membership_id = pg_temp.m(14)), 0, 'ended 31 days ago: the fee is removed');
select is((select count(*)::int from public.coach_payments where membership_id = pg_temp.m(14)), 0, 'ended 31 days ago: the payments are removed');
select is((select count(*)::int from public.coach_fees where membership_id = pg_temp.m(15)), 1, 'ended 29 days ago: the fee is kept');
select is((select count(*)::int from public.coach_payments where membership_id = pg_temp.m(15)), 1, 'ended 29 days ago: the payment is kept');
select is((select count(*)::int from public.coach_fees where membership_id = pg_temp.m(16)), 1, 'active: the fee is kept');
select is((select count(*)::int from public.coach_payments where membership_id = pg_temp.m(16)), 1, 'active: the payment is kept');

-- Account deletion: the person goes, the rows go -----------------------------------------------------------------
delete from public.memberships where id = pg_temp.m(16);
select is((select count(*)::int from public.coach_payments where membership_id = pg_temp.m(16))
        + (select count(*)::int from public.coach_fees where membership_id = pg_temp.m(16)), 0, 'deleting the membership cascades to fees and payments');

select * from finish();
rollback;
