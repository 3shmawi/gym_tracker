-- Tests for Azm member requests D1a (pgTAP, migration 0048): the pay options of a
-- gym, set by the owner (docs/designs/member_requests.md R2). The members' side
-- and the requests are in member_requests.test.sql.
-- Run: supabase test db
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain (02), trainee (03); gym G2: owner (04);
--   gym G3 (deleted): owner (05)
insert into auth.users (id, email, is_anonymous)
select ('a7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'pay-' || n || '@example.test', false
  from generate_series(1, 5) as n;
insert into public.gyms (id, name, is_demo) values
  ('d7000000-0000-4000-8000-000000000001', 'Pay Gym One', false),
  ('d7000000-0000-4000-8000-000000000002', 'Pay Gym Two', false),
  ('d7000000-0000-4000-8000-000000000003', 'Pay Gym Three', false);
update public.gyms set deleted_at = now() where id = 'd7000000-0000-4000-8000-000000000003';
insert into public.people (id, auth_user_id, display_name)
select ('c7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 5) as n;
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select ('e7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case n when 4 then 'd7000000-0000-4000-8000-000000000002'::uuid when 5 then 'd7000000-0000-4000-8000-000000000003'::uuid
              else 'd7000000-0000-4000-8000-000000000001'::uuid end,
       ('c7000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Member ' || n,
       case when n in (1, 4, 5) then 'owner' when n = 2 then 'captain' else 'trainee' end, 'active', now()
  from generate_series(1, 5) as n;
update public.memberships set staff_permissions = array['desk_reports']::text[], all_trainees = true
 where id = 'e7000000-0000-4000-8000-000000000002';

create function pg_temp.login(p_n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'a7000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
                      'role', 'authenticated', 'is_anonymous', false)::text, true)
$$;
create function pg_temp.set_opts(p_instapay text, p_wallet text, p_note text, p_renew boolean, p_freeze boolean)
returns jsonb language sql as $$
  select public.gym_pay_options_set('d7000000-0000-4000-8000-000000000001', p_instapay, p_wallet, p_note, p_renew, p_freeze)
$$;

select plan(50);

-- The table's own checks (a definer bug could not store a bad value) ------------------------------
select lives_ok($$ insert into public.gym_pay_options (gym_id, instapay, wallet, note) values
  ('d7000000-0000-4000-8000-000000000002', 'azm.gym@instapay', '01012345678', 'Thanks') $$, 'a good row is stored');
select throws_ok($$ insert into public.gym_pay_options (gym_id, instapay) values ('d7000000-0000-4000-8000-000000000003', 'https://evil.example/x') $$,
  '23514', null, 'the table refuses a link to another host');
select throws_ok($$ insert into public.gym_pay_options (gym_id, wallet) values ('d7000000-0000-4000-8000-000000000003', '12345') $$,
  '23514', null, 'the table refuses a bad wallet number');
select throws_ok($$ insert into public.gym_pay_options (gym_id, note) values ('d7000000-0000-4000-8000-000000000003', repeat('n', 201)) $$,
  '23514', null, 'the table refuses a long note');
select throws_ok($$ insert into public.gym_pay_options (gym_id) values (gen_random_uuid()) $$, '23503', null, 'a row needs a real gym');
select throws_ok($$ insert into public.gym_pay_options (gym_id) values ('d7000000-0000-4000-8000-000000000002') $$, '23505', null, 'one row per gym');
select is((select renew_enabled or freeze_enabled from public.gym_pay_options), false, 'both switches default to off');
delete from public.gym_pay_options;

-- Who may call ---------------------------------------------------------------------------------------
select pg_temp.login(3);
set local role authenticated;
select throws_ok($$ select pg_temp.set_opts('x@y', null, null, true, true) $$, '42501', null, 'a trainee cannot set the options');
reset role;
select pg_temp.login(2);
set local role authenticated;
select throws_ok($$ select public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot read the options');
reset role;
select pg_temp.login(4);
set local role authenticated;
select throws_ok($$ select pg_temp.set_opts('x@y', null, null, true, true) $$, '42501', null, 'the owner of another gym cannot set the options');
select throws_ok($$ select public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001') $$, '42501', null, 'nor read them');
reset role;
select pg_temp.login(5);
set local role authenticated;
select throws_ok($$ select public.gym_pay_options_get('d7000000-0000-4000-8000-000000000003') $$, '42501', null, 'the owner of a deleted gym cannot read the options');
select throws_ok($$ select public.gym_pay_options_set('d7000000-0000-4000-8000-000000000003', 'x@y', null, null, true, true) $$, '42501', null, 'nor set them');
reset role;
select throws_ok($$ select public.gym_pay_options_get(null) $$, '42501', null, 'a null gym is refused');

-- The handle or link ------------------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select is(pg_temp.set_opts('abc', null, null, true, true)->>'ok', 'true', 'a 3-character handle is the shortest');
select is(pg_temp.set_opts(repeat('a', 80), null, null, true, true)->>'ok', 'true', 'and 80 the longest');
select is(pg_temp.set_opts('a.b_c-d@bank', null, null, true, true)->>'ok', 'true', 'dots, underscores, dashes and @ are fine');
select is(pg_temp.set_opts('https://ipn.eg/S/azm/instapay', null, null, true, true)->>'ok', 'true', 'an InstaPay link');
select is(pg_temp.set_opts('https://ipn.eg/' || repeat('a', 65), null, null, true, true)->>'ok', 'true', 'a link of exactly 80 characters');
select is(pg_temp.set_opts('https://ipn.eg/' || repeat('a', 66), null, null, true, true)->>'error', 'bad_instapay', 'a link of 81 characters is refused');
select is(pg_temp.set_opts('HTTPS://ipn.eg/x', null, null, true, true)->>'error', 'bad_instapay', 'an upper-case scheme is refused');
select is(pg_temp.set_opts('https://ipn.eg/x y', null, null, true, true)->>'error', 'bad_instapay', 'a link with a space is refused');
select is(pg_temp.set_opts('https://ipn.eg/<script>', null, null, true, true)->>'error', 'bad_instapay', 'a link with markup is refused');
select is(pg_temp.set_opts('javascript:alert(1)', null, null, true, true)->>'error', 'bad_instapay', 'a javascript link is refused');
select is(pg_temp.set_opts('ab' || chr(8238) || 'cd', null, null, true, true)->>'error', 'bad_instapay', 'a handle with a bidi character is refused');
select is(pg_temp.set_opts('ab' || chr(10) || 'cd', null, null, true, true)->>'error', 'bad_instapay', 'a handle with a line break is refused');
select is(pg_temp.set_opts('   ', '   ', '   ', false, false)->>'ok', 'true', 'blank text means not set');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->'instapay', 'null'::jsonb, 'so nothing is stored');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->'wallet', 'null'::jsonb, 'for the wallet');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->'note', 'null'::jsonb, 'and the note');

-- Wallet and note ---------------------------------------------------------------------------------------
select is(pg_temp.set_opts(null, '01512345678', null, true, true)->>'ok', 'true', 'a Vodafone, Orange, Etisalat or WE number');
select is(pg_temp.set_opts(null, ' 01012345678 ', null, true, true)->>'ok', 'true', 'is trimmed');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->>'wallet', '01012345678', 'and stored without spaces');
select is(pg_temp.set_opts(null, '0101234 5678', null, true, true)->>'error', 'bad_wallet', 'a number with a space inside is refused');
select is(pg_temp.set_opts(null, '+201012345678', null, true, true)->>'error', 'bad_wallet', 'an international number is refused');
select is(pg_temp.set_opts(null, E'01012345678\n01012345679', null, true, true)->>'error', 'bad_wallet', 'two numbers are refused');
select is(pg_temp.set_opts(null, E'01012345678\'; --', null, true, true)->>'error', 'bad_wallet', 'an injection-like number is refused');
select is(pg_temp.set_opts(null, null, repeat('n', 200), true, true)->>'ok', 'true', 'a 200-character note');
select is(pg_temp.set_opts(null, null, repeat('n', 201), true, true)->>'error', 'bad_note', 'and 201 is too many');
select is(pg_temp.set_opts(null, null, chr(8238) || 'a' || chr(8203) || 'b' || chr(1) || E'\tc' || E'\nd', true, true)->>'ok', 'true', 'control, bidi and zero-width characters are cleaned from a note');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->>'note', 'ab c d', 'tabs and line breaks become spaces');
select is(pg_temp.set_opts(null, null, E'<b>x</b>\'; drop table gym_pay_options; --', true, true)->>'ok', 'true', 'markup and SQL stay literal text');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->>'note', E'<b>x</b>\'; drop table gym_pay_options; --', 'as typed');
select is(pg_temp.set_opts(null, null, chr(8238) || chr(8203), true, true)->>'ok', 'true', 'a note of only invisible characters is just empty');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->'note', 'null'::jsonb, 'and stores none');

-- Saving again replaces everything; the time moves ---------------------------------------------------------
select is(pg_temp.set_opts('first@bank', '01011111111', 'one', true, false)->>'ok', 'true', 'the first save');
reset role;
update public.gym_pay_options set updated_at = now() - interval '1 day';
select pg_temp.login(1);
set local role authenticated;
select is(pg_temp.set_opts('second@bank', null, null, false, true)->>'ok', 'true', 'the second save replaces it');
select is(public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001') - 'updated_at',
  '{"note": null, "wallet": null, "instapay": "second@bank", "renew_enabled": false, "freeze_enabled": true}'::jsonb, 'every field follows the last save');
select ok((public.gym_pay_options_get('d7000000-0000-4000-8000-000000000001')->>'updated_at')::timestamptz > now() - interval '1 minute', 'the time moved');
reset role;
select is((select count(*)::int from public.gym_pay_options where gym_id = 'd7000000-0000-4000-8000-000000000001'), 1, 'still one row');

select * from finish();
rollback;
