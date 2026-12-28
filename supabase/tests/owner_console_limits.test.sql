-- Owner console: the limits of migration 0075 (pgTAP).
-- Run: supabase test db   (pgTAP; docs/security.md)
-- One transaction, so now() never moves: time is travelled by changing rows.
begin;
create extension if not exists pgtap with schema extensions;

select no_plan();

create function pg_temp.h(t text) returns bytea language sql as $$ select sha256(convert_to(t, 'UTF8')) $$;
create function pg_temp.audits(p_action text) returns int language sql as $$
  select count(*)::int from private.owner_audit where action = p_action
$$;
create function pg_temp.mails() returns int language sql as $$
  select count(*)::int from private.owner_outbox where kind = 'sign_in'
$$;
create function pg_temp.pk(p_cred text) returns uuid language sql as $$
  select id from private.owner_passkeys where credential_id = pg_temp.h(p_cred)
$$;
create function pg_temp.sign_in(p_token text, p_cred text, p_ip text) returns text language plpgsql as $$
declare v_ch bytea := pg_temp.h(gen_random_uuid()::text);
begin
  perform public.owner_console_sign_in_challenge(v_ch, p_ip);
  return public.owner_console_sign_in(v_ch, pg_temp.h(p_cred), 0, false, pg_temp.h(p_token), p_ip) ->> 'status';
end $$;
create function pg_temp.refuse(p_token text, p_times int) returns void language sql as $$
  select public.owner_console_failure('session', '192.0.2.1', null, pg_temp.h(p_token)) from generate_series(1, p_times)
$$;
create function pg_temp.open(p_token text) returns boolean language sql as $$
  select closed_at is null from private.owner_sessions where token_hash = pg_temp.h(p_token)
$$;

insert into private.owner_admins (email) values ('admin@example.com');
insert into private.owner_passkeys (admin_id, credential_id, public_key, label, activated_at)
select a.id, pg_temp.h(c), pg_temp.h('key of ' || c), c, now()
  from private.owner_admins a, unnest(array['a', 'b']) c;

-- ---------------------------------------------------------------------------
-- 1. Sign-in challenges are cleaned up by age, through an index
-- ---------------------------------------------------------------------------
select ok(exists (select 1 from pg_indexes where schemaname = 'private' and indexname = 'owner_challenges_sign_in_age'
  and indexdef like '%(created_at)%purpose = ''sign_in''%'), 'old sign-in challenges are found by an index');
insert into private.owner_challenges (challenge_hash, purpose, ip_hash, created_at)
select pg_temp.h('old' || n), 'sign_in', pg_temp.h('x'), now() - interval '11 minutes' from generate_series(1, 501) n;
select public.owner_console_sign_in_challenge(pg_temp.h('fresh'), '192.0.2.9');
select is((select count(*)::int from private.owner_challenges where created_at < now()), 1, 'a call clears 500 old ones');
select is((select count(*)::int from private.owner_challenges where challenge_hash = pg_temp.h('fresh')), 1, 'and keeps the new one');

-- ---------------------------------------------------------------------------
-- 2. Refusals are counted over the sessions of a passkey
-- ---------------------------------------------------------------------------
select is(pg_temp.sign_in('a' || n, 'a', '192.0.2.' || n), 'ok', 'session ' || n) from generate_series(1, 5) n;
select pg_temp.refuse('a1', 20), pg_temp.refuse('a2', 20), pg_temp.refuse('a3', 19);
select is(pg_temp.audits('confirmation'), 59, 'up to 60 refusals an hour are each written down');
select ok(pg_temp.open('a3'), 'and a session has its own 20');
select pg_temp.refuse('a4', 1);
select is(pg_temp.audits('confirmation'), 60, 'the 60th too');
select ok(pg_temp.open('a4'), 'which closes nothing');
select is(pg_temp.audits('session_closed'), 2, 'two sessions closed so far');
select pg_temp.refuse('a5', 3);
select is(pg_temp.audits('confirmation'), 60, 'after 60 no refusal is written');
select ok(not pg_temp.open('a5'), 'the session closes at its first one');
select is(pg_temp.audits('session_closed'), 3, 'and only its closing is written, once');

select is(pg_temp.sign_in('b1', 'b', '192.0.2.30'), 'ok', 'the other passkey still signs in');
select pg_temp.refuse('b1', 1);
select ok(pg_temp.open('b1'), 'and has a count of its own');
select is(pg_temp.sign_in('a6', 'a', '192.0.2.31'), 'ok', 'nobody is locked out: the first passkey signs in too');

update private.owner_sessions set last_seen_at = now() - interval '61 minutes' where token_hash <> pg_temp.h('a6');
select pg_temp.refuse('a6', 1);
select ok(pg_temp.open('a6'), 'an hour later the count starts again');
select is(pg_temp.audits('confirmation'), 62, 'and refusals are written again');

-- ---------------------------------------------------------------------------
-- 3. Ten sign-in emails an hour, every sign-in in the log
-- ---------------------------------------------------------------------------
select is(pg_temp.mails(), 7, 'every sign-in so far was mailed');
select is(pg_temp.sign_in('m' || n, 'b', '198.51.100.' || n), 'ok', 'one more sign-in, ' || n) from generate_series(1, 5) n;
select is(pg_temp.mails(), 10, 'ten an hour at most');
select is(pg_temp.audits('sign_in'), 12, 'the log has them all');
update private.owner_outbox set created_at = now() - interval '61 minutes';
select is(pg_temp.sign_in('late', 'b', '198.51.100.99'), 'ok', 'an hour later');
select is(pg_temp.mails(), 11, 'they are mailed again');

-- ---------------------------------------------------------------------------
-- 4. Rows cut from the end of the log are noticed
-- ---------------------------------------------------------------------------
select public.owner_console_mail_prepare();
select is((select broken_at from private.owner_audit_verify()), null, 'a log that grew since the last email is whole');
select private.owner_log('sign_out', 'ok', null, null, null);
select is((select broken_at from private.owner_audit_verify()), null, 'and stays whole');
create temp table mailed as select (data ->> 'last_id')::bigint as id from private.owner_outbox where kind = 'daily';
alter table private.owner_audit disable trigger user;
delete from private.owner_audit where id >= (select id from mailed);
select is((select broken_at from private.owner_audit_verify()), (select id from mailed), 'the mailed row is missing');
alter table private.owner_audit enable trigger user;
select private.owner_log('sign_out', 'ok', null, null, null);
select is((select broken_at from private.owner_audit_verify()), (select id from mailed), 'another row in its place does not hide it');
update private.owner_outbox set created_at = date_trunc('day', now(), 'UTC') - interval '1 second' where kind = 'daily';
select public.owner_console_mail_prepare();
select is((select (data ->> 'broken_at')::bigint from private.owner_outbox where kind = 'daily' order by id desc limit 1),
  (select id from mailed), 'and the next daily email says so');

select * from finish();
rollback;
