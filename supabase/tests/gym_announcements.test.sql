-- Tests for Azm W8a (pgTAP, migration 0044): gym announcements to members
-- (docs/designs/gym_announcements.md §5 A2-A6, §6.1).
-- Run: supabase test db
-- The text vectors come from supabase/tests/fixtures/announce_text_cases.json
-- (embedded below; dashboard/test/announcements.test.ts fails if the copy
-- differs), the same file the dashboard's announceText.ts is tested on.
begin;
create extension if not exists pgtap with schema extensions;

-- Fixture ---------------------------------------------------------------
--   gym G1: owner (01), captain (02), guest trainee (03, anonymous session),
--           trainees 04 (running, linked), 05 (pending), 06 (ended), 09 (frozen),
--           10 (not started), 11 (expired 10 days ago), 12 (expired 40 days ago),
--           13 (expired, then renewed), 14 (link removed), 15 (customer anonymized)
--   gym G2: owner (07), trainee 16 (not linked)
--   gym G3: owner (01), trainee 18 (the gym is deleted later)
--   17: joins G1 later. 08 is an anonymous session of the owner.
insert into auth.users (id, email, is_anonymous)
select ('a1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       case when n in (3, 8) then null else 'ann-' || n || '@example.test' end,
       n = 3
  from generate_series(1, 18) as n
 where n <> 8;

insert into public.gyms (id, name, is_demo) values
  ('d1000000-0000-4000-8000-000000000001', 'Announce Gym One', false),
  ('d1000000-0000-4000-8000-000000000002', 'Announce Gym Two', false),
  ('d1000000-0000-4000-8000-000000000003', 'Announce Gym Three', false);

insert into public.people (id, auth_user_id, display_name)
select ('c1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       ('a1000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid,
       'Person ' || n
  from generate_series(1, 18) as n
 where n <> 8;

create function pg_temp.mid(p_n int) returns uuid language sql as $$
  select ('e1000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.pid(p_n int) returns uuid language sql as $$
  select ('c1000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'))::uuid $$;
create function pg_temp.gym(p_n int) returns uuid language sql as $$
  select ('d1000000-0000-4000-8000-00000000000' || p_n::text)::uuid $$;

insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
select pg_temp.mid(n),
       case when n in (7, 16) then pg_temp.gym(2) when n = 18 then pg_temp.gym(3) else pg_temp.gym(1) end,
       pg_temp.pid(n), 'Member ' || n,
       case when n in (1, 7) then 'owner' when n = 2 then 'captain' else 'trainee' end,
       case n when 5 then 'ended' when 6 then 'ended' else 'active' end,
       now()
  from generate_series(1, 18) as n
 where n not in (8, 17);
-- 05 is a trainee whose invite was not used yet: pending needs no person
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.mid(6);
delete from public.memberships where id = pg_temp.mid(5);
insert into public.memberships (id, gym_id, display_name, role, status)
values (pg_temp.mid(5), pg_temp.gym(1), 'Member 5', 'trainee', 'pending');
update public.memberships set staff_permissions = array['members_view']::text[], all_trainees = true where id = pg_temp.mid(2);
-- the owner also owns the gym that is deleted later
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
values ('e1000000-0000-4000-8000-000000000101', pg_temp.gym(3), pg_temp.pid(1), 'Owner 3', 'owner', 'active', now());

insert into public.gym_desks (id, gym_id, device_name, key_hash) values
  ('d2000000-0000-4000-8000-000000000001', pg_temp.gym(1), 'Desk PC', repeat('a', 64)),
  ('d2000000-0000-4000-8000-000000000002', pg_temp.gym(2), 'Desk PC 2', repeat('b', 64));
insert into public.desk_gym_state (gym_id, server_seq) values (pg_temp.gym(1), 100), (pg_temp.gym(2), 100);
insert into public.desk_packages (id, created_at, staff_id, tx_id, name, days, list_price, max_freeze_days, private, active, updated_at,
  gym_id, desk_id, server_seq) values
  ('pkg-1', 1, 'staff-1', 'tx-0', 'Monthly', 30, 50000, 30, 0, 1, 1, pg_temp.gym(1), 'd2000000-0000-4000-8000-000000000001', 1);

create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'Africa/Cairo')::date $$;

-- One customer per linked member: 'c4' is member 04's customer and so on.
insert into public.desk_customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at, gym_id, desk_id, server_seq)
select 'c' || n, 1, 'staff-1', 'tx-0', 'Customer ' || n, '0100000' || n, 'B' || n, 'desk', 1,
       pg_temp.gym(1), 'd2000000-0000-4000-8000-000000000001', n
  from unnest(array[4, 5, 6, 9, 10, 11, 12, 13, 14, 15]) as n;
update public.desk_customers set anonymized_at = 1 where id = 'c15';

create function pg_temp.sub(p_id text, p_cust text, p_start date, p_days int)
returns void language sql as $$
  insert into public.desk_subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions,
    start_date, list_price, discount, agreed_price, source, gym_id, desk_id, server_seq)
  values (p_id, 1000 + (select count(*) from public.desk_subscriptions), 'staff-1', 'tx-0', p_cust, 'pkg-1', 'Monthly', p_days, null,
    p_start, 50000, 0, 50000, 'desk', pg_temp.gym(1), 'd2000000-0000-4000-8000-000000000001', 1)
$$;
select pg_temp.sub('s4', 'c4', pg_temp.today() - 5, 30);        -- active
select pg_temp.sub('s5', 'c5', pg_temp.today() - 5, 30);        -- active (pending member)
select pg_temp.sub('s6', 'c6', pg_temp.today() - 5, 30);        -- active (ended member)
select pg_temp.sub('s9', 'c9', pg_temp.today() - 5, 30);        -- frozen
insert into public.desk_subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date, days, gym_id, desk_id, server_seq)
values ('ev9', 2000, 'staff-1', 'tx-0', 's9', 'frozen', pg_temp.today() - 1, null, pg_temp.gym(1), 'd2000000-0000-4000-8000-000000000001', 1);
select pg_temp.sub('s10', 'c10', pg_temp.today() + 3, 30);      -- not started
select pg_temp.sub('s11', 'c11', pg_temp.today() - 40, 30);     -- ended 11 days ago
select pg_temp.sub('s12', 'c12', pg_temp.today() - 70, 30);     -- ended 41 days ago
select pg_temp.sub('s13a', 'c13', pg_temp.today() - 40, 30);    -- ended, and renewed:
select pg_temp.sub('s13b', 'c13', pg_temp.today() - 3, 30);     -- active
select pg_temp.sub('s14', 'c14', pg_temp.today() - 5, 30);      -- active, link removed
select pg_temp.sub('s15', 'c15', pg_temp.today() - 5, 30);      -- active, anonymized

insert into public.desk_customer_links (gym_id, customer_id, membership_id, linked_at, unlinked_at, server_seq)
select pg_temp.gym(1), 'c' || n, pg_temp.mid(n), now(), case when n = 14 then now() end, 100 + n
  from unnest(array[4, 5, 6, 9, 10, 11, 12, 13, 14, 15]) as n;

create function pg_temp.login(p_n int, p_anon boolean default false) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', 'a1000000-0000-4000-8000-0000000000' || lpad(p_n::text, 2, '0'),
                      'role', 'authenticated', 'is_anonymous', p_anon)::text, true)
$$;

create temp table fx (j jsonb);
create temp table keep (k text primary key, v jsonb);
grant all on fx, keep to authenticated, anon, service_role;
insert into fx values ($fixture$
{
 "about": "Shared by supabase/tests/gym_announcements.test.sql (private.announce_clean) and dashboard/test/announcements.test.ts (cleanAnnounce). expect is the cleaned text, or null when the text is not valid (empty, or longer than 60 / 500 code points once clean).",
 "cases": [
  {
   "name": "title_plain",
   "input": "Closed Friday",
   "is_title": true,
   "expect": "Closed Friday"
  },
  {
   "name": "title_trim",
   "input": "  Hi  ",
   "is_title": true,
   "expect": "Hi"
  },
  {
   "name": "title_inner_spaces_kept",
   "input": "a   b",
   "is_title": true,
   "expect": "a   b"
  },
  {
   "name": "title_tab_to_space",
   "input": "a\tb",
   "is_title": true,
   "expect": "a b"
  },
  {
   "name": "title_newline_to_space",
   "input": "a\nb",
   "is_title": true,
   "expect": "a b"
  },
  {
   "name": "title_crlf",
   "input": "a\r\nb",
   "is_title": true,
   "expect": "a b"
  },
  {
   "name": "title_cr_removed",
   "input": "a\rb",
   "is_title": true,
   "expect": "ab"
  },
  {
   "name": "title_leading_newline_trimmed",
   "input": "\nHi\n",
   "is_title": true,
   "expect": "Hi"
  },
  {
   "name": "title_zero_width",
   "input": "a\u200bb\u200cc\u200dd\u200ee\u200ff",
   "is_title": true,
   "expect": "abcdef"
  },
  {
   "name": "title_rtl_override",
   "input": "\u202eabc\u202c",
   "is_title": true,
   "expect": "abc"
  },
  {
   "name": "title_bidi_embeddings",
   "input": "a\u202ab\u202bc\u202dd",
   "is_title": true,
   "expect": "abcd"
  },
  {
   "name": "title_bidi_isolates",
   "input": "\u2066a\u2067b\u2068c\u2069",
   "is_title": true,
   "expect": "abc"
  },
  {
   "name": "title_arabic_letter_mark",
   "input": "a\u061cb",
   "is_title": true,
   "expect": "ab"
  },
  {
   "name": "title_word_joiner",
   "input": "a\u2060b",
   "is_title": true,
   "expect": "ab"
  },
  {
   "name": "title_bom",
   "input": "\ufeffHello",
   "is_title": true,
   "expect": "Hello"
  },
  {
   "name": "title_c0_controls",
   "input": "a\u0001b\bc\u000bd\fe\u001ff",
   "is_title": true,
   "expect": "abcdef"
  },
  {
   "name": "title_del_and_c1",
   "input": "a\u007fb\u0085c\u009fd",
   "is_title": true,
   "expect": "abcd"
  },
  {
   "name": "title_nbsp_kept",
   "input": "a\u00a0b",
   "is_title": true,
   "expect": "a\u00a0b"
  },
  {
   "name": "title_nbsp_not_trimmed",
   "input": "\u00a0hi",
   "is_title": true,
   "expect": "\u00a0hi"
  },
  {
   "name": "title_html_is_text",
   "input": "<b>Hi</b> & \"x\"",
   "is_title": true,
   "expect": "<b>Hi</b> & \"x\""
  },
  {
   "name": "title_javascript_is_text",
   "input": "javascript:alert(1)",
   "is_title": true,
   "expect": "javascript:alert(1)"
  },
  {
   "name": "title_sql_like",
   "input": "x'; drop table y; --",
   "is_title": true,
   "expect": "x'; drop table y; --"
  },
  {
   "name": "title_arabic",
   "input": "\u0625\u063a\u0644\u0627\u0642 \u064a\u0648\u0645 \u0627\u0644\u062c\u0645\u0639\u0629",
   "is_title": true,
   "expect": "\u0625\u063a\u0644\u0627\u0642 \u064a\u0648\u0645 \u0627\u0644\u062c\u0645\u0639\u0629"
  },
  {
   "name": "title_empty",
   "input": "",
   "is_title": true,
   "expect": null
  },
  {
   "name": "title_spaces_only",
   "input": "   \t  ",
   "is_title": true,
   "expect": null
  },
  {
   "name": "title_invisible_only",
   "input": "\u200b\u202e\ufeff",
   "is_title": true,
   "expect": null
  },
  {
   "name": "title_60_ok",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "is_title": true,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  },
  {
   "name": "title_61_invalid",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "is_title": true,
   "expect": null
  },
  {
   "name": "title_61_with_trailing_space_ok_after_trim",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa   ",
   "is_title": true,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  },
  {
   "name": "title_60_emoji_ok",
   "input": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00",
   "is_title": true,
   "expect": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00"
  },
  {
   "name": "title_61_emoji_invalid",
   "input": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00",
   "is_title": true,
   "expect": null
  },
  {
   "name": "title_invisible_not_counted",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\u200b\u200b",
   "is_title": true,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  },
  {
   "name": "body_plain",
   "input": "We are closed on Friday.",
   "is_title": false,
   "expect": "We are closed on Friday."
  },
  {
   "name": "body_keeps_newline",
   "input": "a\nb",
   "is_title": false,
   "expect": "a\nb"
  },
  {
   "name": "body_keeps_blank_line",
   "input": "a\n\nb",
   "is_title": false,
   "expect": "a\n\nb"
  },
  {
   "name": "body_three_newlines",
   "input": "a\n\n\nb",
   "is_title": false,
   "expect": "a\n\nb"
  },
  {
   "name": "body_many_newlines",
   "input": "a\n\n\n\n\n\nb",
   "is_title": false,
   "expect": "a\n\nb"
  },
  {
   "name": "body_trailing_spaces_per_line",
   "input": "a  \nb   ",
   "is_title": false,
   "expect": "a\nb"
  },
  {
   "name": "body_space_only_line",
   "input": "a\n   \n\n\nb",
   "is_title": false,
   "expect": "a\n\nb"
  },
  {
   "name": "body_crlf",
   "input": "a\r\nb\r\n\r\n\r\nc",
   "is_title": false,
   "expect": "a\nb\n\nc"
  },
  {
   "name": "body_trim_newlines",
   "input": "\n\nhi\n\n",
   "is_title": false,
   "expect": "hi"
  },
  {
   "name": "body_leading_spaces_of_lines_kept",
   "input": "a\n  b",
   "is_title": false,
   "expect": "a\n  b"
  },
  {
   "name": "body_tab_to_space",
   "input": "a\tb",
   "is_title": false,
   "expect": "a b"
  },
  {
   "name": "body_tab_at_line_end",
   "input": "a\t\nb",
   "is_title": false,
   "expect": "a\nb"
  },
  {
   "name": "body_zero_width_between_newlines",
   "input": "a\n\u200b\n\u200b\nb",
   "is_title": false,
   "expect": "a\n\nb"
  },
  {
   "name": "body_rtl_override",
   "input": "x\u202ey",
   "is_title": false,
   "expect": "xy"
  },
  {
   "name": "body_html_is_text",
   "input": "<script>alert(1)</script>\nhttps://example.test",
   "is_title": false,
   "expect": "<script>alert(1)</script>\nhttps://example.test"
  },
  {
   "name": "body_arabic",
   "input": "\u0645\u063a\u0644\u0642 \u0627\u0644\u062c\u0645\u0639\u0629\n\u0634\u0643\u0631\u0627",
   "is_title": false,
   "expect": "\u0645\u063a\u0644\u0642 \u0627\u0644\u062c\u0645\u0639\u0629\n\u0634\u0643\u0631\u0627"
  },
  {
   "name": "body_empty",
   "input": "",
   "is_title": false,
   "expect": null
  },
  {
   "name": "body_newlines_only",
   "input": "\n\n\n",
   "is_title": false,
   "expect": null
  },
  {
   "name": "body_500_ok",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "is_title": false,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  },
  {
   "name": "body_501_invalid",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "is_title": false,
   "expect": null
  },
  {
   "name": "body_500_plus_trailing_spaces_ok",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa          ",
   "is_title": false,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  },
  {
   "name": "body_500_emoji_ok",
   "input": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00",
   "is_title": false,
   "expect": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00"
  },
  {
   "name": "body_501_emoji_invalid",
   "input": "\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00\ud83d\ude00",
   "is_title": false,
   "expect": null
  },
  {
   "name": "body_counted_after_collapse",
   "input": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n\n\n\n\n\naaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
   "is_title": false,
   "expect": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n\naaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }
 ]
}
$fixture$::jsonb);

select plan(212);

-- Access ---------------------------------------------------------------------------
select is(
  (select count(*)::int from pg_class
    where oid in ('public.gym_announcements'::regclass, 'public.announcement_recipients'::regclass) and not relrowsecurity),
  0, 'RLS is on for both tables');
select is(
  (select count(*)::int from pg_policy
    where polrelid in ('public.gym_announcements'::regclass, 'public.announcement_recipients'::regclass)),
  0, 'the tables have no policies');
select is(
  (select count(*)::int
     from unnest(array['public.gym_announcements', 'public.announcement_recipients']) as t(name)
    where has_table_privilege('anon', t.name, 'select,insert,update,delete')
       or has_table_privilege('authenticated', t.name, 'select,insert,update,delete')),
  0, 'anon and authenticated have no privileges on the tables');
select is(
  (select count(*)::int
     from unnest(array['public.gym_announce(uuid,text,text,text)', 'public.announce_reach(uuid)',
                       'public.gym_announcements_list(uuid,timestamptz,uuid)', 'public.my_announcements(uuid)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('public', f.sig, 'execute')
       or not has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the RPCs run for authenticated, never for anon');
select is(
  (select count(*)::int
     from unnest(array['private.announce_clean(text,boolean)', 'private.announce_members(uuid,text)', 'private.desk_purge()']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute') or has_function_privilege('authenticated', f.sig, 'execute')),
  0, 'the private helpers and the purge are not callable by anon or authenticated');
select is(
  (select count(*)::int from pg_proc p
    where p.oid in ('public.gym_announce(uuid,text,text,text)'::regprocedure, 'public.announce_reach(uuid)'::regprocedure,
                    'public.gym_announcements_list(uuid,timestamptz,uuid)'::regprocedure, 'public.my_announcements(uuid)'::regprocedure)
      and p.prosecdef and p.proconfig = array['search_path=""']),
  4, 'the RPCs are definers with an empty search_path');

-- anon -------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'anon cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot list');
select throws_ok($$ select public.my_announcements('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot read the news');
select throws_ok($$ select * from public.gym_announcements $$, '42501', null, 'anon cannot read announcements');
select throws_ok($$ select * from public.announcement_recipients $$, '42501', null, 'anon cannot read recipients');
reset role;

-- The text rules: the shared vectors (A4) -----------------------------------------------
select is(private.announce_clean(c->>'input', (c->>'is_title')::boolean), c->>'expect', 'text vector ' || (c->>'name'))
  from fx, jsonb_array_elements(fx.j->'cases') as c;
select is(private.announce_clean(null, true), null, 'a null title is invalid');
select is(private.announce_clean(null, false), null, 'a null body is invalid');
select is(private.announce_clean(repeat('x', 10000), false), null, 'a body of 10000 characters is invalid');
select is(private.announce_clean(E'<img src=x onerror=alert(1)>\njavascript:alert(1)', false), E'<img src=x onerror=alert(1)>\njavascript:alert(1)',
  'markup and javascript: stay as plain text');
select throws_ok($$ select private.announce_clean('a' || chr(0), true) $$, null, null, 'a NUL character cannot even be built');

-- Every other persona is refused (42501) --------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
select throws_ok($$ select * from public.gym_announcements $$, '42501', null, 'the owner cannot read the table directly');
select throws_ok($$ select * from public.announcement_recipients $$, '42501', null, 'the owner cannot read the recipients directly');
select throws_ok($$ insert into public.gym_announcements (gym_id, title, body, audience, recipients)
  values ('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all', 1) $$, '42501', null, 'the owner cannot insert directly');
select throws_ok($$ select public.gym_announce(null, 'T', 'B', 'all') $$, '42501', null, 'a null gym is refused');
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-0000000000ff', 'T', 'B', 'all') $$, '42501', null, 'a missing gym is refused');
select throws_ok($$ select public.announce_reach(null) $$, '42501', null, 'the reach of a null gym is refused');
reset role;

select pg_temp.login(4);
set local role authenticated;
select throws_ok($$ select * from public.gym_announcements $$, '42501', null, 'a trainee cannot read the table directly');
reset role;

select pg_temp.login(3, true);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'a guest trainee cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a guest trainee cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a guest trainee cannot list');
reset role;
select pg_temp.login(4);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'a trainee cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a trainee cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a trainee cannot list');
reset role;
select pg_temp.login(5);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'a pending seat has no account to send with');
reset role;
select pg_temp.login(6);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'an ended trainee cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'an ended trainee cannot read the reach');
reset role;
select pg_temp.login(2);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'a captain cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'a captain cannot list');
reset role;
select pg_temp.login(7);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'the owner of another gym cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner of another gym cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner of another gym cannot list');
reset role;
select pg_temp.login(1, true);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'B', 'all') $$, '42501', null, 'an anonymous session of the owner cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'an anonymous session of the owner cannot read the reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000001') $$, '42501', null, 'an anonymous session of the owner cannot list');
reset role;
select is((select count(*)::int from public.gym_announcements), 0, 'nothing was stored by the refused calls');

-- Audiences (A2) ---------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'reach', public.announce_reach('d1000000-0000-4000-8000-000000000001');
reset role;
select is((select v->>'all' from keep where k = 'reach'), '9',
  'all: every active trainee (guest, linked or not), not the owner, captain, pending or ended');
select is((select v->>'running' from keep where k = 'reach'), '4',
  'running: active, frozen, not started and renewed; not expired, unlinked or anonymized, pending or ended members');
select is((select v->>'ended' from keep where k = 'reach'), '1',
  'ended: expired 11 days ago and not renewed; not 41 days ago, not renewed');
select is((select v->>'linked' from keep where k = 'reach'), '6',
  'linked: active trainees with a link to a customer that is not anonymized');
select is((select v->>'time_zone' from keep where k = 'reach'), 'Africa/Cairo', 'the reach names the gym zone');
select is(
  (select array_agg(x order by x) from private.announce_members(pg_temp.gym(1), 'running') as x),
  array[pg_temp.mid(4), pg_temp.mid(9), pg_temp.mid(10), pg_temp.mid(13)] ,
  'running members are 04, 09, 10 and 13');
select is(
  (select array_agg(x order by x) from private.announce_members(pg_temp.gym(1), 'ended') as x),
  array[pg_temp.mid(11)], 'the ended member is 11');
select is((select count(*)::int from private.announce_members(pg_temp.gym(1), 'nothing')), 0, 'an unknown audience reaches nobody');
select is((select count(*)::int from private.announce_members(pg_temp.gym(3), 'all')), 1, 'a live gym reaches its trainee');

-- Bad input (nothing stored, nothing counted) -----------------------------------------------
set local role authenticated;
select is(public.gym_announce(pg_temp.gym(1), 'Title', 'Body', 'everyone'), '{"ok":false,"error":"invalid_audience"}'::jsonb, 'an unknown audience is invalid');
select is(public.gym_announce(pg_temp.gym(1), 'Title', 'Body', 'ALL'), '{"ok":false,"error":"invalid_audience"}'::jsonb, 'audience names are case sensitive');
select is(public.gym_announce(pg_temp.gym(1), 'Title', 'Body', null), '{"ok":false,"error":"invalid_audience"}'::jsonb, 'a null audience is invalid');
select is(public.gym_announce(pg_temp.gym(1), '', 'Body', 'all'), '{"ok":false,"error":"invalid_text","field":"title"}'::jsonb, 'an empty title is invalid');
select is(public.gym_announce(pg_temp.gym(1), null, 'Body', 'all'), '{"ok":false,"error":"invalid_text","field":"title"}'::jsonb, 'a null title is invalid');
select is(public.gym_announce(pg_temp.gym(1), E'\u202E\u200B  ', 'Body', 'all'), '{"ok":false,"error":"invalid_text","field":"title"}'::jsonb, 'a title of invisible characters is invalid');
select is(public.gym_announce(pg_temp.gym(1), repeat('x', 10000), 'Body', 'all'), '{"ok":false,"error":"invalid_text","field":"title"}'::jsonb, 'a title of 10000 characters is invalid');
select is(public.gym_announce(pg_temp.gym(1), 'Title', '', 'all'), '{"ok":false,"error":"invalid_text","field":"body"}'::jsonb, 'an empty body is invalid');
select is(public.gym_announce(pg_temp.gym(1), 'Title', null, 'all'), '{"ok":false,"error":"invalid_text","field":"body"}'::jsonb, 'a null body is invalid');
select is(public.gym_announce(pg_temp.gym(1), 'Title', repeat('x', 10000), 'all'), '{"ok":false,"error":"invalid_text","field":"body"}'::jsonb, 'a body of 10000 characters is invalid');
select is(public.gym_announce(pg_temp.gym(1), 'Title', repeat(E'\n', 400), 'all'), '{"ok":false,"error":"invalid_text","field":"body"}'::jsonb, 'a body of newlines is invalid');
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000001', 'T', 'a' || chr(0), 'all') $$, null, null, 'a NUL character is refused');
reset role;
select is((select count(*)::int from public.gym_announcements), 0, 'the invalid sends stored nothing');

-- No recipients: another gym with an audience nobody is in --------------------------------------
select pg_temp.login(7);
set local role authenticated;
select is(public.gym_announce(pg_temp.gym(2), 'Hours', 'New hours', 'running'), '{"ok":false,"error":"no_recipients"}'::jsonb, 'running with nobody linked is no_recipients');
select is(public.gym_announce(pg_temp.gym(2), 'Hours', 'New hours', 'ended'), '{"ok":false,"error":"no_recipients"}'::jsonb, 'ended with nobody linked is no_recipients');
reset role;
select is((select count(*)::int from public.gym_announcements), 0, 'no_recipients stores nothing and counts nothing');

-- Sending: the ended audience, then everybody (A3, A5) -----------------------------------------------
select pg_temp.login(1);
set local role authenticated;
insert into keep select 's1', public.gym_announce(pg_temp.gym(1), '  Renew  now ', E'Come back.  \r\n\r\n\r\n\r\nWe miss you.', 'ended');
select is((select v->>'ok' from keep where k = 's1'), 'true', 'the owner sends to the ended audience');
select is((select v->>'recipients' from keep where k = 's1'), '1', 'one recipient');
reset role;
select is((select title || '|' || body from public.gym_announcements where id = (select (v->>'id')::uuid from keep where k = 's1')),
  E'Renew  now|Come back.\n\nWe miss you.', 'the text is stored clean');
select is((select author_id from public.gym_announcements where id = (select (v->>'id')::uuid from keep where k = 's1')), pg_temp.pid(1), 'the author is the owner');
select is((select array_agg(membership_id) from public.announcement_recipients where announcement_id = (select (v->>'id')::uuid from keep where k = 's1')),
  array[pg_temp.mid(11)], 'the recipient is member 11');
select is((select push_claimed_at is null and push_sent is null and push_failed is null from public.gym_announcements limit 1), true, 'nothing is claimed for push in W8a');

set local role authenticated;
insert into keep select 's2', public.gym_announce(pg_temp.gym(1), E'<b>Closed</b> \u202Efriday', E'<script>alert(1)</script> javascript:alert(1)\nhttps://example.test/x', 'all');
select is((select v->>'recipients' from keep where k = 's2'), '9', 'all reaches the 9 active trainees');
reset role;
select is((select title from public.gym_announcements where id = (select (v->>'id')::uuid from keep where k = 's2')), '<b>Closed</b> friday',
  'markup stays as plain text, the override character goes');
select is((select count(*)::int from public.announcement_recipients where announcement_id = (select (v->>'id')::uuid from keep where k = 's2')), 9, 'nine recipient rows');
select is((select count(*)::int from public.announcement_recipients r join public.memberships m on m.id = r.membership_id
            where r.announcement_id = (select (v->>'id')::uuid from keep where k = 's2') and (m.role <> 'trainee' or m.status <> 'active')), 0,
  'no owner, captain, pending or ended member is a recipient');

-- The limit: 5 in a rolling 24 hours (A3) --------------------------------------------------------------
-- (now() is the start of the test transaction, so the rows get their own times)
-- s1 is the oldest of the window, s2 the newest of the two real sends; two rows
-- added directly (x1, x2) fill the window to four, so the fifth send is the last one allowed.
update public.gym_announcements set created_at = now() - interval '5 hours' where id = (select (v->>'id')::uuid from keep where k = 's1');
update public.gym_announcements set created_at = now() - interval '1 hour' where id = (select (v->>'id')::uuid from keep where k = 's2');
insert into public.gym_announcements (id, gym_id, title, body, audience, recipients, created_at) values
  ('f2000000-0000-4000-8000-000000000001', pg_temp.gym(1), 'Filler 1', 'x', 'all', 1, now() - interval '4 hours'),
  ('f2000000-0000-4000-8000-000000000002', pg_temp.gym(1), 'Filler 2', 'x', 'all', 1, now() - interval '3 hours');
set local role authenticated;
insert into keep select 's5', public.gym_announce(pg_temp.gym(1), 'Fifth', 'Last one', 'all');
insert into keep select 's6', public.gym_announce(pg_temp.gym(1), 'Sixth', 'Too soon', 'all');
reset role;
select is((select v->>'ok' from keep where k = 's5'), 'true', 'the fifth in 24 hours is allowed');
select is((select v->>'error' from keep where k = 's6'), 'too_many', 'the sixth in 24 hours is too_many');
select is((select (v->>'retry_at')::timestamptz from keep where k = 's6'),
  (select created_at + interval '24 hours' from public.gym_announcements where id = (select (v->>'id')::uuid from keep where k = 's1')),
  'retry_at is 24 hours after the oldest of the five');
update public.gym_announcements set created_at = now() - interval '23 hours 59 minutes' where id = (select (v->>'id')::uuid from keep where k = 's1');
set local role authenticated;
select is(public.gym_announce(pg_temp.gym(1), 'Sixth', 'Too soon', 'all')->>'error', 'too_many', 'still too_many at 23 hours 59 minutes');
reset role;
update public.gym_announcements set created_at = now() - interval '24 hours 1 minute' where id = (select (v->>'id')::uuid from keep where k = 's1');
set local role authenticated;
insert into keep select 's3b', public.gym_announce(pg_temp.gym(1), 'Third', 'Now fine', 'running');
insert into keep select 's4', public.gym_announce(pg_temp.gym(1), 'Fourth', 'No', 'all');
reset role;
select is((select v->>'ok' from keep where k = 's3b'), 'true', 'once the oldest is older than 24 hours the owner can send again');
select is((select v->>'recipients' from keep where k = 's3b'), '4', 'running reaches 4');
select is((select v->>'error' from keep where k = 's4'), 'too_many', 'and then the limit holds again');
select is((select (v->>'retry_at')::timestamptz from keep where k = 's4'),
  (select created_at + interval '24 hours' from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000001'),
  'retry_at follows the fifth newest');
-- Back to the two sends the rest of the file expects (s1 and s2 plus s3b).
delete from public.gym_announcements where id = 'f2000000-0000-4000-8000-000000000001' or id = 'f2000000-0000-4000-8000-000000000002'
  or id = (select (v->>'id')::uuid from keep where k = 's5');
select pg_temp.login(7);
set local role authenticated;
select is(public.gym_announce(pg_temp.gym(2), 'Hours', 'New hours', 'all')->>'ok', 'true', 'the limit is per gym: the other gym can send');
reset role;

-- What members read (A5, §6.1) ------------------------------------------------------------------------
select pg_temp.login(4);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 2, 'a running member sees the all and the running news, not the ended one');
select is((select public.my_announcements(pg_temp.gym(1))->'items'->0->>'title'), 'Third', 'newest first');
select is((select public.my_announcements(pg_temp.gym(1))->'items'->0 ? 'recipients'), false, 'a member never sees the reach');
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(2))->'items')), 0, 'another gym gives nothing');
select is((select jsonb_array_length(public.my_announcements(null)->'items')), 0, 'a null gym gives nothing');
reset role;
select pg_temp.login(11);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 2, 'the ended-audience member sees the ended and the all news');
reset role;
select pg_temp.login(3, true);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 1, 'a guest trainee reads the all news');
reset role;
select pg_temp.login(2);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 0, 'a captain gets an empty list, not an error');
reset role;
select pg_temp.login(1);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 0, 'the owner gets an empty list, not an error');
reset role;
select pg_temp.login(16);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 0, 'a trainee of another gym sees nothing here');
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(2))->'items')), 1, 'and their own gym news there');
reset role;

-- Recipients over time ---------------------------------------------------------------------------------
insert into public.memberships (id, gym_id, person_id, display_name, role, status, joined_at)
values (pg_temp.mid(17), pg_temp.gym(1), pg_temp.pid(17), 'Member 17', 'trainee', 'active', now());
select pg_temp.login(17);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 0, 'a member who joins later sees nothing sent before');
reset role;
update public.memberships set status = 'ended', ended_at = now() where id = pg_temp.mid(4);
select pg_temp.login(4);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 0, 'a member who becomes ended sees nothing');
reset role;
update public.memberships set status = 'active', ended_at = null where id = pg_temp.mid(4);
select pg_temp.login(4);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(1))->'items')), 2, 'and sees the news again when the membership is active again');
reset role;

-- The 30 days and the 50 (rows added directly) --------------------------------------------------------------
insert into public.gym_announcements (id, gym_id, title, body, audience, recipients, created_at)
select ('f1000000-0000-4000-8000-0000000000' || lpad(i::text, 2, '0'))::uuid, pg_temp.gym(2), 'Old ' || i, 'Body ' || i, 'all', 1,
       now() - interval '2 days' - i * interval '1 minute'
  from generate_series(1, 60) as i;
insert into public.gym_announcements (id, gym_id, title, body, audience, recipients, created_at) values
  ('f1000000-0000-4000-8000-000000000101', pg_temp.gym(2), 'Month old', 'x', 'all', 1, now() - interval '31 days'),
  ('f1000000-0000-4000-8000-000000000102', pg_temp.gym(2), 'Too old to keep', 'x', 'all', 1, now() - interval '91 days'),
  ('f1000000-0000-4000-8000-000000000103', pg_temp.gym(1), 'Too old to keep too', 'x', 'all', 1, now() - interval '100 days');
insert into public.announcement_recipients (announcement_id, membership_id)
select id, pg_temp.mid(16) from public.gym_announcements where id::text like 'f1000000-0000-4000-8000-0000000000%' and gym_id = pg_temp.gym(2);
select pg_temp.login(16);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(2))->'items')), 50, 'at most 50 items');
select is((select count(*)::int from jsonb_array_elements(public.my_announcements(pg_temp.gym(2))->'items') as i where i->>'title' = 'Month old'), 0, 'nothing older than 30 days');
select is((select public.my_announcements(pg_temp.gym(2))->'items'->0->>'title'), 'Hours', 'the newest is first');
reset role;

-- The owner's list (20 a page, a cursor) -------------------------------------------------------------------------
select pg_temp.login(7);
set local role authenticated;
insert into keep select 'p1', public.gym_announcements_list(pg_temp.gym(2));
select is((select jsonb_array_length(v->'items') from keep where k = 'p1'), 20, 'the first page has 20 items');
select is((select v->>'more' from keep where k = 'p1'), 'true', 'there is more');
select is((select v->'items'->0->>'title' from keep where k = 'p1'), 'Hours', 'newest first');
select is((select v->'items'->0->'push'->>'state' from keep where k = 'p1'), 'none', 'push is none in W8a');
select is((select (v->'items'->0 ?& array['id', 'title', 'body', 'audience', 'recipients', 'created_at', 'push']) from keep where k = 'p1'), true, 'an item has its fields');
insert into keep select 'p2', public.gym_announcements_list(pg_temp.gym(2),
  (select (v->'items'->19->>'created_at')::timestamptz from keep where k = 'p1'), (select (v->'items'->19->>'id')::uuid from keep where k = 'p1'));
select is((select jsonb_array_length(v->'items') from keep where k = 'p2'), 20, 'the second page has 20 items');
select isnt((select v->'items'->0->>'id' from keep where k = 'p2'), (select v->'items'->19->>'id' from keep where k = 'p1'), 'the cursor item is not repeated');
insert into keep select 'p3', public.gym_announcements_list(pg_temp.gym(2),
  (select (v->'items'->19->>'created_at')::timestamptz from keep where k = 'p2'), (select (v->'items'->19->>'id')::uuid from keep where k = 'p2'));
insert into keep select 'p4', public.gym_announcements_list(pg_temp.gym(2),
  (select (v->'items'->19->>'created_at')::timestamptz from keep where k = 'p3'), (select (v->'items'->19->>'id')::uuid from keep where k = 'p3'));
select is((select jsonb_array_length(v->'items') || '/' || (v->>'more') from keep where k = 'p3'), '20/true', 'the third page is full and has more');
select is((select jsonb_array_length(v->'items') || '/' || (v->>'more') from keep where k = 'p4'), '3/false', 'the last page has the rest and no more (64 rows)');
reset role;

-- The push state words (nothing writes them in W8a) -------------------------------------------------------------------
update public.gym_announcements set push_claimed_at = now() where id = 'f1000000-0000-4000-8000-000000000001';
update public.gym_announcements set push_claimed_at = now() - interval '20 minutes' where id = 'f1000000-0000-4000-8000-000000000002';
update public.gym_announcements set push_claimed_at = now() - interval '20 minutes', push_sent = 3, push_failed = 1 where id = 'f1000000-0000-4000-8000-000000000003';
select pg_temp.login(7);
set local role authenticated;
select is((select i->'push' from jsonb_array_elements(public.gym_announcements_list(pg_temp.gym(2))->'items') i where i->>'title' = 'Old 1'),
  '{"state":"sending","sent":null,"failed":null}'::jsonb, 'claimed and waiting is sending');
select is((select i->'push'->>'state' from jsonb_array_elements(public.gym_announcements_list(pg_temp.gym(2))->'items') i where i->>'title' = 'Old 2'),
  'failed', 'claimed 20 minutes ago with no result is failed');
select is((select i->'push' from jsonb_array_elements(public.gym_announcements_list(pg_temp.gym(2))->'items') i where i->>'title' = 'Old 3'),
  '{"state":"sent","sent":3,"failed":1}'::jsonb, 'a result is sent with its counts');
reset role;

-- The owner of a deleted gym ----------------------------------------------------------------------------------------------
select pg_temp.login(1);
set local role authenticated;
insert into keep select 'g3', public.gym_announce(pg_temp.gym(3), 'Gym three', 'News', 'all');
select is((select v->>'ok' from keep where k = 'g3'), 'true', 'the owner sends in a second gym');
reset role;
update public.gyms set deleted_at = now() where id = pg_temp.gym(3);
select pg_temp.login(18);
set local role authenticated;
select is((select jsonb_array_length(public.my_announcements(pg_temp.gym(3))->'items')), 0, 'the news of a deleted gym is hidden at once');
reset role;
select pg_temp.login(1);
set local role authenticated;
select throws_ok($$ select public.gym_announce('d1000000-0000-4000-8000-000000000003', 'T', 'B', 'all') $$, '42501', null, 'a deleted gym cannot send');
select throws_ok($$ select public.announce_reach('d1000000-0000-4000-8000-000000000003') $$, '42501', null, 'a deleted gym has no reach');
select throws_ok($$ select public.gym_announcements_list('d1000000-0000-4000-8000-000000000003') $$, '42501', null, 'a deleted gym has no list');
reset role;
-- The test send (migration 0051): announce_test_tokens, service role only ---------------------------------------------
insert into public.push_tokens (person_id, platform, token, lang, updated_at) values
  (pg_temp.pid(1), 'android', 'test-token-android-0001', 'en', now() - interval '2 days'),
  (pg_temp.pid(1), 'ios', 'test-token-ios-0002', 'ar', now() - interval '1 day');
select is(
  (select count(*)::int
     from unnest(array['public.announce_test_tokens(uuid,uuid)']) as f(sig)
    where has_function_privilege('anon', f.sig, 'execute')
       or has_function_privilege('authenticated', f.sig, 'execute')
       or has_function_privilege('public', f.sig, 'execute')
       or not has_function_privilege('service_role', f.sig, 'execute')),
  0, 'announce_test_tokens runs for the service role only');
select is(
  (select count(*)::int from pg_proc p
    where p.oid = 'public.announce_test_tokens(uuid,uuid)'::regprocedure and p.prosecdef and p.proconfig = array['search_path=""']),
  1, 'announce_test_tokens is a definer with an empty search_path');
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$ select public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001') $$, '42501', null, 'anon cannot run announce_test_tokens');
reset role;
select pg_temp.login(1);
set local role authenticated;
select throws_ok($$ select public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000001') $$, '42501', null, 'the owner cannot run announce_test_tokens from the app');
reset role;

set local role service_role;
insert into keep select 't1', public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', pg_temp.gym(1));
reset role;
select is((select v->>'result' from keep where k = 't1'), 'ok', 'the owner gets their own tokens');
select is((select jsonb_array_length(v->'tokens') from keep where k = 't1'), 2, 'both phones of the owner');
select is((select v->'tokens'->0->>'platform' from keep where k = 't1'), 'ios', 'the newest phone first');
select is((select v->>'lang' from keep where k = 't1'), 'ar', 'the language of the newest phone');
select is((select v->>'gym_name' from keep where k = 't1'), 'Announce Gym One', 'the gym name, for the notification title');
select is((select count(*)::int from public.announce_test_sends where person_id = pg_temp.pid(1)), 1, 'the test send is recorded');
select is((select count(*)::int from public.gym_announcements where title like 'Test%'), 0, 'a test send is not an announcement');

set local role service_role;
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000004', pg_temp.gym(1))->>'result', 'forbidden', 'a trainee is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000002', pg_temp.gym(1))->>'result', 'forbidden', 'a captain is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000007', pg_temp.gym(1))->>'result', 'forbidden', 'the owner of another gym is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000003', pg_temp.gym(1))->>'result', 'forbidden', 'a guest session is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', pg_temp.gym(3))->>'result', 'forbidden', 'the owner of a deleted gym is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-0000000000ff', pg_temp.gym(1))->>'result', 'forbidden', 'an unknown user is forbidden');
select is(public.announce_test_tokens(null, pg_temp.gym(1))->>'result', 'forbidden', 'a null user is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', null)->>'result', 'forbidden', 'a null gym is forbidden');
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000007', pg_temp.gym(2))->>'result', 'no_devices', 'an owner with no phone gets no_devices');
reset role;
select is((select count(*)::int from public.announce_test_sends where person_id <> pg_temp.pid(1)), 0, 'refusals and no_devices record nothing');

-- 10 an hour: the first one above is the 1st, nine more fill the hour, the 11th is throttled.
set local role service_role;
do $$
begin
  for i in 1..9 loop
    insert into keep select 'loop' || i, public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', pg_temp.gym(1));
  end loop;
end
$$;
select is((select count(*)::int from keep where k like 'loop%' and v->>'result' = 'ok'), 9, 'ten test sends in an hour are allowed');
insert into keep select 't11', public.announce_test_tokens('a1000000-0000-4000-8000-000000000001', pg_temp.gym(1));
reset role;
select is((select v->>'result' from keep where k = 't11'), 'throttled', 'the eleventh in an hour is throttled');
select is((select (v->>'retry_at')::timestamptz from keep where k = 't11'), now() + interval '1 hour', 'retry_at is an hour after the tenth newest');
select is((select count(*)::int from public.announce_test_sends where person_id = pg_temp.pid(1)), 10, 'the throttled one is not recorded');
select is((select count(*)::int from public.gym_announcements where gym_id = pg_temp.gym(1) and title not like 'Too old%'), 3, 'test sends add no announcement and use no part of the daily limit');

insert into public.announce_test_sends (person_id, gym_id, at) values (pg_temp.pid(7), pg_temp.gym(2), now() - interval '2 days');
set local role service_role;
select is(public.announce_test_tokens('a1000000-0000-4000-8000-000000000007', pg_temp.gym(2))->>'result', 'no_devices', 'the other owner is not throttled by the first');
reset role;
select is((select count(*)::int from public.announce_test_sends where person_id = pg_temp.pid(7)), 0, 'rows older than a day are deleted');


-- Retention (A6) ------------------------------------------------------------------------------------------------------------------
select ok(private.desk_purge() >= 3, 'the purge reports its work');
select is((select count(*)::int from public.gym_announcements where id in
  ('f1000000-0000-4000-8000-000000000102', 'f1000000-0000-4000-8000-000000000103')), 0, 'announcements older than 90 days are deleted');
select is((select count(*)::int from public.gym_announcements where gym_id = pg_temp.gym(3)), 0, 'the announcements of a deleted gym are deleted');
select is((select count(*)::int from public.announcement_recipients r where not exists (select 1 from public.gym_announcements a where a.id = r.announcement_id)), 0, 'their recipient rows are gone');
select is((select count(*)::int from public.gym_announcements where gym_id = pg_temp.gym(1)), 3, 'the live announcements of a gym are kept');
select is((select count(*)::int from public.gym_announcements where id = 'f1000000-0000-4000-8000-000000000101'), 1, 'one that is 31 days old is kept (the 90-day rule)');
select is((select count(*)::int from public.announcement_recipients where membership_id = pg_temp.mid(16)), 61, 'the recipient rows of kept announcements stay');

select * from finish();
rollback;
