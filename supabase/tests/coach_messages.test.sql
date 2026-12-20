-- Online coaching C3a: the message RPCs, the push claim, retention (pgTAP, migration 0060).
-- Run: supabase test db   (docs/designs/online_coaching.md §6.3, §7, §8, §9.1)
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

-- Fixture ---------------------------------------------------------------
--   persons: 01 coach 1, 02 coach 2, 03 A, 04 B, 05 C (coach 1 and coach 2), 06 owner of the
--   normal gym G, 07 captain of G, 08 L (left 1 day ago), 09 M (left 31 days ago),
--   10 D (paging), 11 E (unread), 12 F (alerts, real time), 13 H (push claim),
--   14 R (retention: left 31 days ago), 15 R2 (left 29 days ago), 16 R3 (old stay).
--   Memberships: e..NN = person NN in coach 1's space (C also in coach 2's: e..c5; A also in G: e..a3).
insert into auth.users (id, is_anonymous)
select ('a9600000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, false
  from generate_series(1, 16) as n;
insert into public.people (id, auth_user_id, display_name)
select ('c9600000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a9600000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'Person ' || n
  from generate_series(1, 16) as n;
insert into public.gyms (id, name, kind) values
  ('d9600000-0000-4000-8000-00000000000a', 'Gym G', 'gym'),
  ('d9600000-0000-4000-8000-00000000000b', 'Coach 1', 'coach'),
  ('d9600000-0000-4000-8000-00000000000c', 'Coach 2', 'coach');
insert into public.coach_spaces (gym_id, coach_person_id) values
  ('d9600000-0000-4000-8000-00000000000b', 'c9600000-0000-4000-8000-000000000001'),
  ('d9600000-0000-4000-8000-00000000000c', 'c9600000-0000-4000-8000-000000000002');
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at) values
  ('e9600000-0000-4000-8000-000000000006', 'd9600000-0000-4000-8000-00000000000a', 'c9600000-0000-4000-8000-000000000006', 'Owner G', 'owner', 'active', now() - interval '90 days', null),
  ('e9600000-0000-4000-8000-000000000007', 'd9600000-0000-4000-8000-00000000000a', 'c9600000-0000-4000-8000-000000000007', 'Captain G', 'captain', 'active', now() - interval '90 days', null),
  ('e9600000-0000-4000-8000-0000000000a3', 'd9600000-0000-4000-8000-00000000000a', 'c9600000-0000-4000-8000-000000000003', 'A in G', 'trainee', 'active', now() - interval '90 days', null),
  ('e9600000-0000-4000-8000-000000000001', 'd9600000-0000-4000-8000-00000000000b', 'c9600000-0000-4000-8000-000000000001', 'Coach 1', 'owner', 'active', now() - interval '90 days', null),
  ('e9600000-0000-4000-8000-000000000002', 'd9600000-0000-4000-8000-00000000000c', 'c9600000-0000-4000-8000-000000000002', 'Coach 2', 'owner', 'active', now() - interval '90 days', null),
  ('e9600000-0000-4000-8000-0000000000c5', 'd9600000-0000-4000-8000-00000000000c', 'c9600000-0000-4000-8000-000000000005', 'C in 2', 'trainee', 'active', now() - interval '90 days', null);
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at, ended_at)
select ('e9600000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'd9600000-0000-4000-8000-00000000000b',
       ('c9600000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'Client ' || n, 'trainee',
       case n when 8 then 'ended' when 9 then 'ended' when 14 then 'ended' when 15 then 'ended' else 'active' end,
       now() - interval '90 days',
       case n when 8 then now() - interval '1 day' when 9 then now() - interval '31 days'
              when 14 then now() - interval '31 days' when 15 then now() - interval '29 days' end
  from generate_series(3, 16) as n where n not in (6, 7);

create function pg_temp.m(p_n int) returns uuid language sql immutable as $$
  select ('e9600000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.cid(p_n int) returns uuid language sql immutable as $$
  select ('f9600000-0000-4000-8000-00000000' || lpad(p_n::text, 4, '0'))::uuid $$;
create function pg_temp.gid() returns uuid language sql immutable as $$
  select 'd9600000-0000-4000-8000-00000000000b'::uuid $$;
create function pg_temp.login(p_n int, p_anon boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object(
    'sub', 'a9600000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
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
create function pg_temp.svc() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
end;
$$;
create function pg_temp.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
-- What a send answered: its error word, or 'ok'.
create function pg_temp.send(p_mem uuid, p_cid uuid, p_body text) returns text language sql as $$
  select coalesce(r ->> 'error', 'ok') from (select public.send_coach_message(p_mem, p_cid, p_body) as r) x $$;
grant execute on function pg_temp.m(int), pg_temp.cid(int), pg_temp.gid(), pg_temp.login(int, boolean),
  pg_temp.anon(), pg_temp.svc(), pg_temp.back(), pg_temp.send(uuid, uuid, text) to public;

-- `supabase db start` runs no Realtime service: record the signals instead.
create temp table rt_sent (topic text, kind text);
grant insert, select, delete on rt_sent to public;
create or replace function public.realtime_signal(p_topic text, p_kind text)
returns void language sql security definer set search_path = '' as $f$
  insert into pg_temp.rt_sent values (p_topic, p_kind)
$f$;

-- Send: who may ---------------------------------------------------------------
select pg_temp.login(3);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(1), 'Hello coach'), 'ok', 'client A sends to their coach');
select is(public.send_coach_message(pg_temp.m(3), pg_temp.cid(2), 'x')->>'ok', 'true', 'the answer says ok');
select is(pg_temp.send(pg_temp.m(4), pg_temp.cid(3), 'Hi'), 'not_found', 'A cannot send on B''s thread');
select is(pg_temp.send(gen_random_uuid(), pg_temp.cid(3), 'Hi'), 'not_found', 'an unknown membership answers not_found');
select is(pg_temp.send(pg_temp.m(1), pg_temp.cid(3), 'Hi'), 'not_found', 'A cannot send on the coach''s own membership');
select pg_temp.back();
select pg_temp.login(1);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(10), 'Hello client'), 'ok', 'the coach sends to A');
select is(pg_temp.send(pg_temp.m(1), pg_temp.cid(11), 'Hi me'), 'not_found', 'the coach cannot send on their own membership');
select pg_temp.back();
select pg_temp.login(2);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(12), 'Hi'), 'not_found', 'coach 2 cannot write to coach 1''s client');
select is(pg_temp.send(pg_temp.m(5), pg_temp.cid(12), 'Hi'), 'not_found', 'coach 2 cannot use C''s coach-1 thread');
select pg_temp.back();
select pg_temp.login(5);
select is(pg_temp.send(pg_temp.m(5), pg_temp.cid(13), 'Hi coach 1'), 'ok', 'C writes in coach 1''s thread');
select is(pg_temp.send(('e9600000-0000-4000-8000-0000000000c5')::uuid, pg_temp.cid(13), 'Hi coach 2'), 'ok', 'and in coach 2''s: a separate thread, the same key is fine');
select pg_temp.back();
select pg_temp.login(7);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(14), 'Hi'), 'not_found', 'the captain of a normal gym cannot write to A''s coach thread');
select pg_temp.back();
select pg_temp.login(6);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(14), 'Hi'), 'not_found', 'nor the owner of a normal gym');
select pg_temp.back();
select pg_temp.login(8);
select is(pg_temp.send(pg_temp.m(8), pg_temp.cid(15), 'Hi'), 'not_found', 'a client who left cannot send');
select pg_temp.back();
select pg_temp.login(1, true);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(16), 'Hi'), 'not_found', 'the coach on an anonymous session cannot send');
select is(public.coach_messages_page(pg_temp.m(3))->>'error', 'not_found', 'nor read');
select pg_temp.back();
select pg_temp.anon();
select throws_ok($$ select public.send_coach_message(gen_random_uuid(), gen_random_uuid(), 'x') $$, '42501', null, 'anon cannot run send_coach_message');
select throws_ok($$ select public.coach_messages_page(gen_random_uuid()) $$, '42501', null, 'anon cannot run coach_messages_page');
select pg_temp.back();

-- Hostile bodies -----------------------------------------------------------------------
select pg_temp.login(3);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), ''), 'invalid', 'an empty body is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), E'  \n  '), 'invalid', 'spaces only is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), null), 'invalid', 'a null body is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), repeat('x', 2001)), 'invalid', '2001 characters is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), 'a' || chr(7) || 'b'), 'invalid', 'a control character is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(20), 'a' || chr(8238) || 'b'), 'invalid', 'a bidi override is invalid');
select is(pg_temp.send(pg_temp.m(3), null, 'x'), 'invalid', 'a null client id is invalid');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(21), repeat('x', 2000)), 'ok', '2000 characters is fine');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(22), '<script>alert(1)</script>'), 'ok', 'HTML is plain text');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(23), $q$'; drop table public.coach_messages; --$q$), 'ok', 'SQL-looking text is plain text');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(24), ' مرحبا يا كوتش ' || chr(128170) || E'\nسطر تاني '), 'ok', 'Arabic, emoji and a new line are fine');
select pg_temp.back();
select is((select body from public.coach_messages where client_id = pg_temp.cid(22)), '<script>alert(1)</script>', 'HTML is stored as typed');
select is((select body from public.coach_messages where client_id = pg_temp.cid(23)), $q$'; drop table public.coach_messages; --$q$, 'SQL-looking text is stored as typed');
select is((select body from public.coach_messages where client_id = pg_temp.cid(24)), 'مرحبا يا كوتش ' || chr(128170) || E'\nسطر تاني', 'Arabic and emoji are stored exactly, trimmed');
select throws_ok($$ insert into public.coach_messages (gym_id, membership_id, sender, client_id, body) values (pg_temp.gid(), pg_temp.m(3), 'client', gen_random_uuid(), E'x\u0007') $$, '23514', null, 'the table check refuses a control character too');
select throws_ok($$ insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, deleted_at) values (pg_temp.gid(), pg_temp.m(3), 'client', gen_random_uuid(), 'text', now()) $$, '23514', null, 'a deleted row keeps no text');

-- Idempotency --------------------------------------------------------------------------
select pg_temp.login(3);
select is(public.send_coach_message(pg_temp.m(3), pg_temp.cid(1), 'Hello coach')->>'duplicate', 'true', 'the same client id answers duplicate');
select is(public.send_coach_message(pg_temp.m(3), pg_temp.cid(1), 'A different text')->>'id',
          public.send_coach_message(pg_temp.m(3), pg_temp.cid(1), 'Hello coach')->>'id', 'a different body for the same key still answers the stored row');
select pg_temp.back();
select is((select count(*)::int from public.coach_messages where client_id = pg_temp.cid(1) and membership_id = pg_temp.m(3)), 1, 'one row for the key');
select is((select body from public.coach_messages where client_id = pg_temp.cid(1)), 'Hello coach', 'the stored text is the first');

-- Mute -------------------------------------------------------------------------------------
select pg_temp.login(2);
select is(public.set_thread_muted(pg_temp.m(3), true)->>'error', 'not_found', 'another coach cannot mute A');
select pg_temp.back();
select pg_temp.login(3);
select is(public.set_thread_muted(pg_temp.m(3), true)->>'error', 'not_found', 'a client cannot mute');
select pg_temp.back();
select pg_temp.login(1);
select is(public.set_thread_muted(pg_temp.m(3), null)->>'error', 'invalid', 'null is invalid');
select is(public.set_thread_muted(pg_temp.m(3), true)->>'ok', 'true', 'the coach mutes A');
select is(public.coach_messages_page(pg_temp.m(3))->>'muted', 'true', 'the page says muted (coach)');
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(30), 'Still can talk'), 'ok', 'the coach can still send');
select pg_temp.back();
select pg_temp.login(3);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(31), 'Hello?'), 'muted', 'the muted client gets muted');
select is(public.coach_messages_page(pg_temp.m(3))->>'can_send', 'false', 'the page says can_send false');
select is(public.send_coach_message(pg_temp.m(3), pg_temp.cid(1), 'again')->>'duplicate', 'true', 'a retry of an old send still answers the stored row');
select pg_temp.back();
select pg_temp.login(1);
select is(public.set_thread_muted(pg_temp.m(3), false)->>'ok', 'true', 'unmute');
select pg_temp.back();
select pg_temp.login(3);
select is(pg_temp.send(pg_temp.m(3), pg_temp.cid(31), 'Hello?'), 'ok', 'the client sends again');
select is(public.coach_messages_page(pg_temp.m(3))->>'can_send', 'true', 'can_send true');
select pg_temp.back();
select is((select muted_at from public.coach_threads where membership_id = pg_temp.m(4)), null, 'mute made no row for B');
select pg_temp.login(1);
select is(public.set_thread_muted(pg_temp.m(4), true)->>'ok', 'true', 'muting a client without a thread makes the row');
select pg_temp.back();
select isnt((select muted_at from public.coach_threads where membership_id = pg_temp.m(4)), null, 'B''s thread is muted');

-- Limits -------------------------------------------------------------------------------------
-- B: 60 client messages in the last hour (the thread row exists from the mute).
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at)
select pg_temp.gid(), pg_temp.m(4), 'client', gen_random_uuid(), 'm' || n, now() - interval '10 minutes'
  from generate_series(1, 60) as n;
update public.coach_threads set muted_at = null where membership_id = pg_temp.m(4);
select pg_temp.login(4);
select is(pg_temp.send(pg_temp.m(4), pg_temp.cid(40), 'one more'), 'rate_limited', 'the 61st message in an hour is rate limited');
select pg_temp.back();
select pg_temp.login(1);
select is(pg_temp.send(pg_temp.m(4), pg_temp.cid(40), 'coach side is its own count'), 'ok', 'the coach''s own count is separate');
select pg_temp.back();
-- C in coach 2's space: 60 client messages two hours ago do not count for the hour.
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at)
select 'd9600000-0000-4000-8000-00000000000c', ('e9600000-0000-4000-8000-0000000000c5')::uuid, 'client', gen_random_uuid(), 'old' || n, now() - interval '2 hours'
  from generate_series(1, 60) as n;
select pg_temp.login(5);
select is(pg_temp.send(('e9600000-0000-4000-8000-0000000000c5')::uuid, pg_temp.cid(41), 'fine'), 'ok', 'messages older than an hour do not count');
select pg_temp.back();
-- The space: 500 in 24 hours (fill to 499).
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at)
select 'd9600000-0000-4000-8000-00000000000c', ('e9600000-0000-4000-8000-0000000000c5')::uuid,
       case when n % 2 = 0 then 'coach' else 'client' end, gen_random_uuid(), 'bulk' || n, now() - interval '3 hours'
  from generate_series(1, 499 - (select count(*)::int from public.coach_messages where gym_id = 'd9600000-0000-4000-8000-00000000000c')) as n;
select is((select count(*)::int from public.coach_messages where gym_id = 'd9600000-0000-4000-8000-00000000000c'), 499, 'precondition: 499 in the space');
select pg_temp.login(5);
select is(pg_temp.send(('e9600000-0000-4000-8000-0000000000c5')::uuid, pg_temp.cid(42), 'the 500th'), 'ok', 'the 500th in a day goes');
select is(pg_temp.send(('e9600000-0000-4000-8000-0000000000c5')::uuid, pg_temp.cid(43), 'the 501st'), 'rate_limited', 'the 501st is rate limited');
select pg_temp.back();

-- Paging: D (person 10), 7 messages, two with the same time -------------------------------
insert into public.coach_threads (membership_id, gym_id) values (pg_temp.m(10), pg_temp.gid());
insert into public.coach_messages (id, gym_id, membership_id, sender, client_id, body, created_at)
select ('11111111-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, pg_temp.gid(), pg_temp.m(10),
       case when n % 2 = 1 then 'client' else 'coach' end, pg_temp.cid(100 + n), 'p' || n,
       now() - interval '1 hour' + least(n, 6) * interval '1 minute'
  from generate_series(1, 7) as n;
-- n = 6 and 7 share the same time
select pg_temp.login(10);
create temp table pg1 as select public.coach_messages_page(pg_temp.m(10), null, null, 3) as r;
select is((select string_agg(x->>'body', ',' order by ord) from pg1, jsonb_array_elements(r->'messages') with ordinality as t(x, ord)), 'p7,p6,p5', 'page 1: the newest three');
select is((select r->>'more' from pg1), 'true', 'page 1: more');
select is((select r->>'role' from pg1), 'client', 'the role');
select is((select (x->>'mine')::boolean from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p7'), true, 'mine on the client''s own message');
select is((select (x->>'mine')::boolean from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p6'), false, 'not mine on the coach''s');
select is((select x ? 'client_id' from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p7'), true, 'client_id on the caller''s own message');
select is((select x ? 'client_id' from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p6'), false, 'no client_id on the other side''s message');
create temp table pg2 as
  select public.coach_messages_page(pg_temp.m(10),
    (select (x->>'created_at')::timestamptz from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p5'),
    (select (x->>'id')::uuid from pg1, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p5'), 3) as r;
select is((select string_agg(x->>'body', ',' order by ord) from pg2, jsonb_array_elements(r->'messages') with ordinality as t(x, ord)), 'p4,p3,p2', 'page 2');
select is((select r->>'more' from pg2), 'true', 'page 2: more');
create temp table pg3 as
  select public.coach_messages_page(pg_temp.m(10),
    (select (x->>'created_at')::timestamptz from pg2, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p2'),
    (select (x->>'id')::uuid from pg2, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p2'), 3) as r;
select is((select string_agg(x->>'body', ',' order by ord) from pg3, jsonb_array_elements(r->'messages') with ordinality as t(x, ord)), 'p1', 'page 3: the last one');
select is((select r->>'more' from pg3), 'false', 'page 3: no more');
select is(jsonb_array_length(public.coach_messages_page(pg_temp.m(10), null, null, 0)->'messages'), 1, 'a limit of 0 is clamped to 1');
select is(jsonb_array_length(public.coach_messages_page(pg_temp.m(10), null, null, 1000)->'messages'), 7, 'a big limit is clamped (all 7 here)');
select pg_temp.back();
select pg_temp.login(1);
create temp table pgc as select public.coach_messages_page(pg_temp.m(10), null, null, 50) as r;
select is((select r->>'role' from pgc), 'coach', 'the coach reads D''s thread');
select is((select (x->>'mine')::boolean from pgc, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p6'), true, 'mine is the coach''s side for the coach');
select is((select x ? 'client_id' from pgc, jsonb_array_elements(r->'messages') as x where x->>'body' = 'p7'), false, 'no client_id on the client''s message for the coach');
select pg_temp.back();

-- The current stay: D comes back (joined_at moves forward) --------------------------------
update public.memberships set joined_at = (select created_at from public.coach_messages where client_id = pg_temp.cid(105))
 where id = pg_temp.m(10);
select pg_temp.login(10);
select is(jsonb_array_length(public.coach_messages_page(pg_temp.m(10), null, null, 50)->'messages'), 3, 'the client sees only the current stay (p5..p7)');
select pg_temp.back();
select pg_temp.login(1);
select is(jsonb_array_length(public.coach_messages_page(pg_temp.m(10), null, null, 50)->'messages'), 3, 'the coach too');
select pg_temp.back();

-- A client who left: reads for 30 days, the coach never ------------------------------------
insert into public.coach_threads (membership_id, gym_id) values (pg_temp.m(8), pg_temp.gid()), (pg_temp.m(9), pg_temp.gid());
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(8), 'coach', pg_temp.cid(80), 'Bye L', now() - interval '2 days'),
  (pg_temp.gid(), pg_temp.m(8), 'client', pg_temp.cid(81), 'Bye coach', now() - interval '2 days'),
  (pg_temp.gid(), pg_temp.m(9), 'coach', pg_temp.cid(90), 'Bye M', now() - interval '33 days');
select pg_temp.login(8);
select is(jsonb_array_length(public.coach_messages_page(pg_temp.m(8))->'messages'), 2, 'L (left yesterday) still reads');
select is(public.coach_messages_page(pg_temp.m(8))->>'can_send', 'false', 'but cannot send');
select is(public.mark_thread_read(pg_temp.m(8))->>'ok', 'true', 'and may mark it read');
select is(public.my_thread_unread(pg_temp.m(8))->>'ok', 'true', 'my_thread_unread works in the read-only window');
select pg_temp.back();
select pg_temp.login(9);
select is(public.coach_messages_page(pg_temp.m(9))->>'error', 'not_found', 'M (left 31 days ago) reads nothing');
select pg_temp.back();
select pg_temp.login(1);
select is(public.coach_messages_page(pg_temp.m(8))->>'error', 'not_found', 'the coach reads nothing of a client who left');
select is(public.mark_thread_read(pg_temp.m(8))->>'error', 'not_found', 'nor marks it');
select pg_temp.back();

-- Unread and read markers: E (person 11) ------------------------------------------------------
insert into public.coach_threads (membership_id, gym_id) values (pg_temp.m(11), pg_temp.gid());
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at, deleted_at) values
  (pg_temp.gid(), pg_temp.m(11), 'client', pg_temp.cid(111), 'e1', now() - interval '3 hours', null),
  (pg_temp.gid(), pg_temp.m(11), 'client', pg_temp.cid(112), 'e2', now() - interval '2 hours', null),
  (pg_temp.gid(), pg_temp.m(11), 'client', pg_temp.cid(113), null, now() - interval '1 hour', now());
select pg_temp.login(1);
select is((select unread from public.coach_threads_summary(pg_temp.gid()) where membership_id = pg_temp.m(11)), 2, 'unread counts client messages, not deleted ones');
select is((select count(*)::int from public.coach_threads_summary(pg_temp.gid()) where membership_id = pg_temp.m(8)), 0, 'a client who left has no row');
select is((select count(*)::int from public.coach_threads_summary(pg_temp.gid()) where membership_id = ('e9600000-0000-4000-8000-0000000000c5')::uuid), 0, 'another space''s thread has no row');
select is((select unread from public.coach_threads_summary(pg_temp.gid()) where membership_id = pg_temp.m(10)), 2, 'D: unread counts only the current stay');
select is(public.mark_thread_read(pg_temp.m(11))->>'ok', 'true', 'the coach marks E read');
select is((select unread from public.coach_threads_summary(pg_temp.gid()) where membership_id = pg_temp.m(11)), 0, 'unread is 0');
select is(public.mark_thread_read(pg_temp.m(12))->>'ok', 'true', 'no thread yet: ok, nothing made');
select pg_temp.back();
select is((select count(*)::int from public.coach_threads where membership_id = pg_temp.m(12)), 0, 'and no row was made');
select pg_temp.login(2);
select is((select count(*)::int from public.coach_threads_summary(pg_temp.gid())), 0, 'another coach gets no rows for this space');
select is((select count(*)::int from public.coach_threads_summary('d9600000-0000-4000-8000-00000000000c')), 1, 'but sees their own');
select pg_temp.back();
select pg_temp.login(3);
select is((select count(*)::int from public.coach_threads_summary(pg_temp.gid())), 0, 'a client gets no rows');
select pg_temp.back();
select pg_temp.login(1, true);
select is((select count(*)::int from public.coach_threads_summary(pg_temp.gid())), 0, 'the coach on an anonymous session gets no rows');
select pg_temp.back();
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(11), 'coach', pg_temp.cid(114), 'c1', now() - interval '50 minutes'),
  (pg_temp.gid(), pg_temp.m(11), 'coach', pg_temp.cid(115), 'c2', now() - interval '40 minutes');
select pg_temp.login(11);
select is(public.my_thread_unread(pg_temp.m(11))->>'unread', '2', 'the client''s unread counts the coach''s messages');
select is(public.mark_thread_read(pg_temp.m(11))->>'ok', 'true', 'the client reads');
select is(public.my_thread_unread(pg_temp.m(11))->>'unread', '0', 'unread is 0');
select is(public.coach_messages_page(pg_temp.m(11))->>'other_read_at' is not null, true, 'other_read_at is the coach''s read time (for "Seen")');
select pg_temp.back();
select pg_temp.login(1);
select is(public.my_thread_unread(pg_temp.m(11))->>'error', 'not_found', 'my_thread_unread is for the client only');
select pg_temp.back();

-- Delete -----------------------------------------------------------------------------------------
insert into public.coach_messages (id, gym_id, membership_id, sender, client_id, body, created_at) values
  ('22222222-0000-4000-8000-000000000001', pg_temp.gid(), pg_temp.m(3), 'client', pg_temp.cid(200), 'old A', now() - interval '25 hours'),
  ('22222222-0000-4000-8000-000000000002', pg_temp.gid(), pg_temp.m(3), 'client', pg_temp.cid(201), 'fresh A', now() - interval '23 hours'),
  ('22222222-0000-4000-8000-000000000003', pg_temp.gid(), pg_temp.m(3), 'coach', pg_temp.cid(202), 'fresh coach', now() - interval '1 hour'),
  ('22222222-0000-4000-8000-000000000004', pg_temp.gid(), pg_temp.m(8), 'client', pg_temp.cid(203), 'L own', now() - interval '1 hour');
select pg_temp.login(3);
select is(public.delete_my_message('22222222-0000-4000-8000-000000000001')->>'error', 'too_late', 'after 24 hours: too_late');
select is(public.delete_my_message('22222222-0000-4000-8000-000000000003')->>'error', 'not_found', 'the other side''s message: not_found');
select is(public.delete_my_message('22222222-0000-4000-8000-000000000004')->>'error', 'not_found', 'another thread''s message: not_found');
select is(public.delete_my_message(gen_random_uuid())->>'error', 'not_found', 'an unknown message: not_found');
select is(public.delete_my_message('22222222-0000-4000-8000-000000000002')->>'ok', 'true', 'within 24 hours: deleted');
select is(public.delete_my_message('22222222-0000-4000-8000-000000000002')->>'ok', 'true', 'twice is fine');
select is((select x->>'deleted' from jsonb_array_elements(public.coach_messages_page(pg_temp.m(3))->'messages') x where x->>'id' = '22222222-0000-4000-8000-000000000002'), 'true', 'the page shows a stub');
select is((select x->'body' from jsonb_array_elements(public.coach_messages_page(pg_temp.m(3))->'messages') x where x->>'id' = '22222222-0000-4000-8000-000000000002'), 'null'::jsonb, 'with no body');
select pg_temp.back();
select is((select body from public.coach_messages where id = '22222222-0000-4000-8000-000000000002'), null, 'the text is gone from the table');
select pg_temp.login(1);
select is(public.delete_my_message('22222222-0000-4000-8000-000000000001')->>'error', 'not_found', 'the coach cannot delete the client''s');
select is(public.delete_my_message('22222222-0000-4000-8000-000000000003')->>'ok', 'true', 'the coach deletes their own');
select pg_temp.back();
select pg_temp.login(8);
select is(public.delete_my_message('22222222-0000-4000-8000-000000000004')->>'error', 'not_found', 'a client who left cannot delete');
select pg_temp.back();

-- Report -------------------------------------------------------------------------------------------
insert into public.coach_messages (id, gym_id, membership_id, sender, client_id, body, created_at) values
  ('33333333-0000-4000-8000-000000000001', pg_temp.gid(), pg_temp.m(3), 'coach', pg_temp.cid(300), 'rude text', now() - interval '1 hour'),
  ('33333333-0000-4000-8000-000000000002', pg_temp.gid(), pg_temp.m(3), 'coach', pg_temp.cid(301), 'second', now() - interval '1 hour'),
  ('33333333-0000-4000-8000-000000000003', pg_temp.gid(), pg_temp.m(8), 'coach', pg_temp.cid(302), 'to L', now() - interval '2 days');
select pg_temp.login(3);
select is(public.report_message('33333333-0000-4000-8000-000000000001', 'abuse', '  it was rude  ')->>'ok', 'true', 'the client reports a coach message');
select is(public.report_message('33333333-0000-4000-8000-000000000001', 'abuse')->>'duplicate', 'true', 'a second report is a duplicate');
select is(public.report_message('33333333-0000-4000-8000-000000000001', 'spam')->>'duplicate', 'true', 'even with another reason');
select is(public.report_message('33333333-0000-4000-8000-000000000002', 'nope')->>'error', 'invalid', 'a bad reason is invalid');
select is(public.report_message('33333333-0000-4000-8000-000000000002', null)->>'error', 'invalid', 'a null reason is invalid');
select is(public.report_message('33333333-0000-4000-8000-000000000002', 'other', repeat('n', 501))->>'error', 'invalid', 'a 501-character note is invalid');
select is(public.report_message('33333333-0000-4000-8000-000000000002', 'other', 'a' || chr(7))->>'error', 'invalid', 'a control character in the note is invalid');
select is(public.report_message('33333333-0000-4000-8000-000000000002', 'other', '   ')->>'ok', 'true', 'an empty note is fine (stored as null)');
select is(public.report_message('22222222-0000-4000-8000-000000000001', 'spam')->>'error', 'not_found', 'the client cannot report their own message');
select is(public.report_message('33333333-0000-4000-8000-000000000003', 'spam')->>'error', 'not_found', 'nor one on another thread');
select is(public.report_message('22222222-0000-4000-8000-000000000002', 'spam')->>'error', 'not_found', 'nor a deleted message');
select is(public.report_message(gen_random_uuid(), 'spam')->>'error', 'not_found', 'nor an unknown one');
select pg_temp.back();
select pg_temp.login(1);
select is(public.report_message('33333333-0000-4000-8000-000000000001', 'spam')->>'error', 'not_found', 'the coach cannot report');
select pg_temp.back();
select pg_temp.login(8);
select is(public.report_message('33333333-0000-4000-8000-000000000003', 'danger')->>'ok', 'true', 'a client who left (within 30 days) can report');
select pg_temp.back();
select is((select body_copy || '|' || reason || '|' || note || '|' || sender from public.content_reports where message_id = '33333333-0000-4000-8000-000000000001'), 'rude text|abuse|it was rude|coach', 'the copy is saved, the note trimmed');
select is((select count(*)::int from public.content_reports where message_id = '33333333-0000-4000-8000-000000000001'), 1, 'one report');
select is((select note from public.content_reports where message_id = '33333333-0000-4000-8000-000000000002'), null, 'the empty note is null');
delete from public.coach_messages where id = '33333333-0000-4000-8000-000000000001';
select is((select count(*)::int from public.content_reports where message_id is null and body_copy = 'rude text'), 1, 'the report survives the message (message_id null)');

-- Alerts ----------------------------------------------------------------------------------------------
select pg_temp.login(12);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(120), 'first'), 'ok', 'F sends');
select pg_temp.back();
select is((select count(*)::int from public.gym_alerts where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text), 1, 'a client message makes one alert');
select is((select refs::text from public.gym_alerts where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text), '{"membership_id": "' || pg_temp.m(12)::text || '"}', 'the alert carries ids only');
select pg_temp.login(12);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(121), 'second'), 'ok', 'F sends again');
select pg_temp.back();
select is((select count(*)::int from public.gym_alerts where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text), 1, 'a second within 5 minutes makes none');
update public.gym_alerts set at = now() - interval '6 minutes' where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text;
select pg_temp.login(12);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(122), 'third'), 'ok', 'F sends after 5 minutes');
select pg_temp.back();
select is((select count(*)::int from public.gym_alerts where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text), 2, 'one more alert');
select pg_temp.login(1);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(123), 'coach says'), 'ok', 'the coach answers');
select pg_temp.back();
select is((select count(*)::int from public.gym_alerts where kind = 'coach_message' and refs->>'membership_id' = pg_temp.m(12)::text), 2, 'the coach''s message makes no alert');

-- Real time ----------------------------------------------------------------------------------------------
delete from rt_sent;
select pg_temp.login(12);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(124), 'rt'), 'ok', 'the client sends (real time)');
select pg_temp.back();
select is((select array_agg(topic || '/' || kind) from rt_sent), array['gym:' || pg_temp.gid()::text || '/messages'], 'a client send signals the gym topic');
delete from rt_sent;
select pg_temp.login(1);
select is(pg_temp.send(pg_temp.m(12), pg_temp.cid(125), 'rt2'), 'ok', 'the coach sends (real time)');
select pg_temp.back();
select is((select array_agg(topic || '/' || kind) from rt_sent), array['person:c9600000-0000-4000-8000-000000000012/messages'], 'a coach send signals the client''s person topic');
delete from rt_sent;
select pg_temp.login(1);
select public.mark_thread_read(pg_temp.m(12));
select pg_temp.back();
select is((select array_agg(topic || '/' || kind) from rt_sent), array['gym:' || pg_temp.gid()::text || '/messages'], 'the coach reading signals the gym topic');

-- The push claim -----------------------------------------------------------------------------------------------
-- H (person 13) has two devices, one coach message; L-like left client and a client without a device.
insert into public.push_tokens (person_id, platform, token, lang) values
  ('c9600000-0000-4000-8000-000000000013', 'android', 'token-h-android-0001', 'ar'),
  ('c9600000-0000-4000-8000-000000000013', 'ios', 'token-h-ios-0000002', 'en'),
  ('c9600000-0000-4000-8000-000000000014', 'android', 'token-r-android-0001', 'en');
insert into public.coach_threads (membership_id, gym_id) values (pg_temp.m(13), pg_temp.gid()), (pg_temp.m(14), pg_temp.gid());
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(13), 'coach', pg_temp.cid(130), 'h1', '2026-12-20 11:50:00+00'),
  (pg_temp.gid(), pg_temp.m(14), 'coach', pg_temp.cid(140), 'r1', '2026-12-20 11:50:00+00');
select is((select count(*)::int from private.coach_message_due('2026-12-20 12:00:00+00') where membership_id = pg_temp.m(13)), 1, 'due after a coach message');
select is((select client_push_claimed_at from public.coach_threads where membership_id = pg_temp.m(13)), '2026-12-20 12:00:00+00'::timestamptz, 'the claim is stored');
select is((select count(*)::int from private.coach_message_due('2026-12-20 12:01:00+00') where membership_id = pg_temp.m(13)), 0, 'not again within 5 minutes');
select is((select count(*)::int from private.coach_message_due('2026-12-20 12:30:00+00') where membership_id = pg_temp.m(13)), 0, 'not again later without a newer message');
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(13), 'coach', pg_temp.cid(131), 'h2', '2026-12-20 12:02:00+00');
select is((select count(*)::int from private.coach_message_due('2026-12-20 12:03:00+00') where membership_id = pg_temp.m(13)), 0, 'a newer message inside the 5 minutes waits');
select is((select jsonb_array_length(tokens)::text || '/' || coach_name from private.coach_message_due('2026-12-20 12:06:00+00') where membership_id = pg_temp.m(13)), '2/Coach 1', 'then it is due again: both tokens and the space name');
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(13), 'coach', pg_temp.cid(132), 'h3', '2026-12-20 12:50:00+00');
update public.coach_threads set client_last_read_at = '2026-12-20 12:55:00+00' where membership_id = pg_temp.m(13);
select is((select count(*)::int from private.coach_message_due('2026-12-20 13:30:00+00') where membership_id = pg_temp.m(13)), 0, 'not once the client has read');
update public.coach_messages set deleted_at = '2026-12-20 13:00:00+00', body = null where client_id = pg_temp.cid(132);
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(13), 'coach', pg_temp.cid(133), 'h4', '2026-12-20 13:10:00+00');
update public.coach_messages set deleted_at = '2026-12-20 13:11:00+00', body = null where client_id = pg_temp.cid(133);
select is((select count(*)::int from private.coach_message_due('2026-12-20 14:00:00+00') where membership_id = pg_temp.m(13)), 0, 'a deleted message does not make a push');
select is((select count(*)::int from private.coach_message_due('2026-12-20 14:00:00+00') where membership_id = pg_temp.m(14)), 0, 'not for a client who left');
select is((select count(*)::int from private.coach_message_due('2026-12-20 14:00:00+00') where membership_id = pg_temp.m(3)), 0, 'not for a client without a device (A)');
-- a coach message in the earlier stay does not count after a return
update public.memberships set joined_at = '2026-12-20 15:00:00+00' where id = pg_temp.m(13);
update public.coach_threads set client_last_read_at = null, client_push_claimed_at = null where membership_id = pg_temp.m(13);
select is((select count(*)::int from private.coach_message_due('2026-12-20 16:00:00+00') where membership_id = pg_temp.m(13)), 0, 'a message of an old stay makes no push');
select pg_temp.anon();
select throws_ok($$ select * from public.coach_message_claim() $$, '42501', null, 'anon cannot claim');
select throws_ok($$ select public.coach_message_result(array['x']) $$, '42501', null, 'anon cannot report results');
select pg_temp.back();
select pg_temp.login(1);
select throws_ok($$ select * from public.coach_message_claim() $$, '42501', null, 'authenticated cannot claim');
select throws_ok($$ select public.coach_message_result(array['x']) $$, '42501', null, 'authenticated cannot report results');
select throws_ok($$ select * from private.coach_message_due(now()) $$, '42501', null, 'nor call the core');
select pg_temp.back();
select pg_temp.svc();
select lives_ok($$ select * from public.coach_message_claim(10) $$, 'the service role can claim');
select lives_ok($$ select public.coach_message_result(array['token-r-android-0001']) $$, 'and report dead tokens');
select pg_temp.back();
select is((select count(*)::int from public.push_tokens where token = 'token-r-android-0001'), 0, 'the dead token is gone');
select is((select count(*)::int from public.push_tokens where token = 'token-h-ios-0000002'), 1, 'the others stay');

-- Retention ------------------------------------------------------------------------------------------------------
insert into public.coach_threads (membership_id, gym_id) values
  (pg_temp.m(15), pg_temp.gid()), (pg_temp.m(16), pg_temp.gid()) on conflict do nothing;
update public.memberships set joined_at = now() - interval '10 days' where id = pg_temp.m(16);
insert into public.coach_messages (gym_id, membership_id, sender, client_id, body, created_at) values
  (pg_temp.gid(), pg_temp.m(14), 'client', pg_temp.cid(141), 'r old', now() - interval '40 days'),
  (pg_temp.gid(), pg_temp.m(15), 'client', pg_temp.cid(150), 'r2', now() - interval '35 days'),
  (pg_temp.gid(), pg_temp.m(16), 'client', pg_temp.cid(160), 'old stay', now() - interval '20 days'),
  (pg_temp.gid(), pg_temp.m(16), 'client', pg_temp.cid(161), 'this stay', now() - interval '5 days');
insert into public.content_reports (reason, body_copy, sender, message_created_at, created_at) values
  ('spam', 'old report', 'coach', now() - interval '100 days', now() - interval '91 days'),
  ('spam', 'recent report', 'coach', now() - interval '100 days', now() - interval '89 days');
select isnt(private.purge_coach_threads(), 0::bigint, 'the purge deleted something');
select is((select count(*)::int from public.coach_threads where membership_id = pg_temp.m(14)), 0, 'a thread ended 31 days ago is gone');
select is((select count(*)::int from public.coach_messages where membership_id = pg_temp.m(14)), 0, 'with its messages');
select is((select count(*)::int from public.coach_threads where membership_id = pg_temp.m(15)), 1, 'a thread ended 29 days ago is kept');
select is((select count(*)::int from public.coach_messages where membership_id = pg_temp.m(15)), 1, 'with its messages');
select is((select body from public.coach_messages where membership_id = pg_temp.m(16)), 'this stay', 'messages of an old stay are gone');
select is((select count(*)::int from public.content_reports where body_copy = 'old report'), 0, 'a 91-day-old report is gone');
select is((select count(*)::int from public.content_reports where body_copy = 'recent report'), 1, 'a recent one stays');
select ok(pg_get_functiondef('public.schedule_maintenance()'::regprocedure) like '%purge-coach-threads%', 'schedule_maintenance schedules the purge');
select ok(pg_get_functiondef('public.schedule_maintenance()'::regprocedure) like '%coach-checkins-alert%', 'and keeps the earlier jobs');
select is((select count(*)::int from pg_constraint where conrelid = 'public.gym_alerts'::regclass and conname = 'gym_alerts_kind_check' and pg_get_constraintdef(oid) like '%checkins_waiting%coach_message%'), 1, 'the alert kinds keep the old list and add coach_message');

-- Account deletion: the person's thread and messages cascade, the report keeps its copy -------
select is((select count(*)::int from public.content_reports where body_copy = 'rude text' and reporter_person_id is not null), 1, 'precondition: A''s report names A');
-- (a report made in this same transaction would be re-checked by the FK; production rows are older)
delete from public.coach_messages where id = '33333333-0000-4000-8000-000000000002';
delete from public.people where id = 'c9600000-0000-4000-8000-000000000003';
select is((select reporter_person_id from public.content_reports where body_copy = 'rude text'), null, 'the report survives the reporter''s deletion');
select is((select count(*)::int from public.coach_messages where membership_id = pg_temp.m(3)), 0, 'the deleted person''s messages cascade away');
select is((select count(*)::int from public.coach_threads where membership_id = pg_temp.m(3)), 0, 'and the thread');

-- Grants -------------------------------------------------------------------------------------------------------
select is((select bool_and(has_function_privilege('authenticated', f, 'execute')) from unnest(array[
  'public.send_coach_message(uuid,uuid,text)', 'public.coach_messages_page(uuid,timestamptz,uuid,int)',
  'public.mark_thread_read(uuid)', 'public.delete_my_message(uuid)', 'public.set_thread_muted(uuid,boolean)',
  'public.report_message(uuid,text,text)', 'public.coach_threads_summary(uuid)', 'public.my_thread_unread(uuid)']) f), true, 'authenticated runs every RPC');
select is((select bool_or(has_function_privilege('anon', f, 'execute')) from unnest(array[
  'public.send_coach_message(uuid,uuid,text)', 'public.coach_messages_page(uuid,timestamptz,uuid,int)',
  'public.mark_thread_read(uuid)', 'public.delete_my_message(uuid)', 'public.set_thread_muted(uuid,boolean)',
  'public.report_message(uuid,text,text)', 'public.coach_threads_summary(uuid)', 'public.my_thread_unread(uuid)',
  'public.coach_message_claim(int)', 'public.coach_message_result(text[])', 'private.thread_role(uuid)',
  'private.purge_coach_threads()', 'private.coach_message_due(timestamptz,int)']) f), false, 'anon runs none');
select is((select bool_or(has_function_privilege('authenticated', f, 'execute')) from unnest(array[
  'public.coach_message_claim(int)', 'public.coach_message_result(text[])',
  'private.purge_coach_threads()', 'private.coach_message_due(timestamptz,int)']) f), false, 'authenticated cannot run the sender or purge functions');
select is((select bool_and(has_function_privilege('service_role', f, 'execute')) from unnest(array[
  'public.coach_message_claim(int)', 'public.coach_message_result(text[])']) f), true, 'service_role runs the claim and the result');
select is(has_function_privilege('service_role', 'private.purge_coach_threads()', 'execute'), false, 'service_role cannot run the purge');

select * from finish();
rollback;
