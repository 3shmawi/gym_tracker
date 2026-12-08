-- Review sign-in: a reusable login for App Review (docs/designs/review_sign_in.md).
--
-- One row names the review account (a trainee of the demo gym) and holds the
-- HMAC of its current code. The Edge Function `review_sign_in` (secret key
-- only) calls review_sign_in_start / review_sign_in_check; the owner of the
-- demo gym rotates or turns off the code with admin_rotate_review_code /
-- admin_disable_review_code. No code set = the path is off.
--
-- Reuses the invite machinery of 0006: the pepper-keyed HMAC
-- (private.hash_invite_code), the IP hash (private.hash_ip) and the same
-- 31-symbol alphabet. Review codes are 12 characters (~59 bits) because they
-- do not expire.

-- ---------------------------------------------------------------------------
-- Tables (RLS on, no policies: only the secret-key functions below touch them)
-- ---------------------------------------------------------------------------
create table public.review_sign_in (
  id boolean primary key default true check (id),
  user_id uuid not null references auth.users (id) on delete cascade,
  gym_id uuid not null references public.gyms (id),
  email text not null check (email = lower(btrim(email))),
  -- hex of the HMAC; null = path off
  code_hmac text check (code_hmac is null or code_hmac ~ '^[0-9a-f]{64}$'),
  rotated_at timestamptz,
  rotated_by uuid
);

create function private.review_sign_in_demo_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (select 1 from public.gyms g where g.id = new.gym_id and g.is_demo) then
    raise exception 'the review account belongs to a demo gym' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger review_sign_in_demo_guard
  before insert or update on public.review_sign_in
  for each row execute function private.review_sign_in_demo_guard();

create table public.review_sign_in_attempts (
  id bigint generated always as identity primary key,
  ip_hash text not null,
  ok boolean not null,
  at timestamptz not null default now()
);
create index review_sign_in_attempts_ip_idx on public.review_sign_in_attempts (ip_hash, at);
create index review_sign_in_attempts_fail_idx on public.review_sign_in_attempts (at) where not ok;

alter table public.review_sign_in enable row level security;
alter table public.review_sign_in_attempts enable row level security;
revoke all on table public.review_sign_in from anon, authenticated;
revoke all on table public.review_sign_in_attempts from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Code generator: 12 characters, same alphabet and unbiased sampling as
-- private.generate_invite_code (bytes >= 248 are dropped).
-- ---------------------------------------------------------------------------
create function private.generate_review_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  c_alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  v_code text := '';
  v_bytes bytea;
  v_byte int;
  i int;
begin
  while char_length(v_code) < 12 loop
    v_bytes := extensions.gen_random_bytes(16);
    for i in 0 .. 15 loop
      v_byte := get_byte(v_bytes, i);
      if v_byte < 248 and char_length(v_code) < 12 then
        v_code := v_code || substr(c_alphabet, (v_byte % 31) + 1, 1);
      end if;
    end loop;
  end loop;
  return v_code;
end;
$$;

-- The HMAC of a review code as stored: spaces and dashes removed (a pasted
-- "abcd-efgh ijkl" works), then private.hash_invite_code upper-cases it.
create function private.review_code_hmac(p_code text)
returns text
language sql
stable
set search_path = ''
as $$
  select encode(
    private.hash_invite_code(regexp_replace(btrim(coalesce(p_code, '')), '[[:space:]-]', '', 'g')),
    'hex'
  )
$$;

revoke all on function private.review_sign_in_demo_guard(), private.generate_review_code(),
  private.review_code_hmac(text) from public, anon, authenticated;
grant execute on function private.generate_review_code(), private.review_code_hmac(text)
  to service_role;

-- ---------------------------------------------------------------------------
-- Edge Function side (secret key only)
-- ---------------------------------------------------------------------------

-- True only when the email is the review email AND a code is set. Never
-- throws for odd input.
create function public.review_sign_in_start(p_email text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select r.code_hmac is not null
      from public.review_sign_in r
     where r.email = lower(btrim(coalesce(p_email, '')))
  ), false)
$$;

-- {result: 'ok', user_id} | {result: 'wrong' | 'off' | 'throttled'}.
-- The attempt row is inserted in the same call (same transaction). Only
-- failures count toward the throttle, and a throttled call records nothing,
-- so the real reviewer is never locked out by their own retries.
create function public.review_sign_in_check(p_email text, p_code text, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.review_sign_in;
  -- Hashed here with the database-side pepper, like redeem_invite_core.
  v_ip text := private.hash_ip(coalesce(nullif(left(p_ip, 64), ''), 'unknown'));
  v_match boolean;
begin
  -- One check at a time: the counters below stay exact.
  perform pg_advisory_xact_lock(hashtextextended('review_sign_in', 0));

  if (select count(*) from public.review_sign_in_attempts
       where ip_hash = v_ip and not ok and at > now() - interval '1 hour') >= 5
     or (select count(*) from public.review_sign_in_attempts
          where not ok and at > now() - interval '1 hour') >= 100 then
    return jsonb_build_object('result', 'throttled');
  end if;

  select * into v_row from public.review_sign_in;
  if not found or v_row.code_hmac is null then
    return jsonb_build_object('result', 'off');
  end if;

  if v_row.email <> lower(btrim(coalesce(p_email, ''))) then
    -- A set code and somebody else's email: counts as a failure so probing throttles.
    insert into public.review_sign_in_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'off');
  end if;

  v_match := v_row.code_hmac = private.review_code_hmac(p_code);
  insert into public.review_sign_in_attempts (ip_hash, ok) values (v_ip, v_match);
  if not v_match then
    return jsonb_build_object('result', 'wrong');
  end if;
  return jsonb_build_object('result', 'ok', 'user_id', v_row.user_id);
end;
$$;

revoke all on function public.review_sign_in_start(text),
  public.review_sign_in_check(text, text, text) from public, anon, authenticated;
grant execute on function public.review_sign_in_start(text),
  public.review_sign_in_check(text, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- Owner side (dashboard): rotate, turn off, status
-- ---------------------------------------------------------------------------

-- Signs the review account out everywhere and removes its personal backup
-- data (solo workouts, plan, state, notes). Its demo-gym data is wiped by
-- the nightly wipe_demo_data(). Internal: called by the two functions below.
create function private.reset_review_account(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid;
begin
  delete from auth.refresh_tokens where user_id = p_user_id::text;
  delete from auth.sessions where user_id = p_user_id;

  select id into v_person from public.people where auth_user_id = p_user_id;
  if v_person is not null then
    delete from public.workout_sessions where person_id = v_person and gym_id is null;
    delete from public.personal_plans where person_id = v_person;
    delete from public.personal_state where person_id = v_person;
    delete from public.personal_notes where person_id = v_person;
  end if;
end;
$$;

-- The caller must own p_gym_id (permanent session), p_gym_id must be the
-- review gym, and the caller must not be the review account itself.
create function private.can_manage_review_sign_in(p_gym_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_gym_id is not null
     and auth.uid() is not null
     and private.i_own(p_gym_id)
     and exists (
       select 1 from public.review_sign_in r
        where r.gym_id = p_gym_id and r.user_id <> auth.uid()
     )
$$;

revoke all on function private.reset_review_account(uuid) from public, anon, authenticated;
revoke all on function private.can_manage_review_sign_in(uuid) from public, anon;
grant execute on function private.can_manage_review_sign_in(uuid) to authenticated, service_role;

-- Returns the new code once; only its HMAC is stored.
create function public.admin_rotate_review_code(p_gym_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_user uuid;
begin
  if not private.can_manage_review_sign_in(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  v_code := private.generate_review_code();
  update public.review_sign_in
     set code_hmac = private.review_code_hmac(v_code),
         rotated_at = now(),
         rotated_by = auth.uid()
   where gym_id = p_gym_id
  returning user_id into v_user;
  perform private.reset_review_account(v_user);
  return v_code;
end;
$$;

create function public.admin_disable_review_code(p_gym_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  if not private.can_manage_review_sign_in(p_gym_id) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update public.review_sign_in
     set code_hmac = null,
         rotated_at = now(),
         rotated_by = auth.uid()
   where gym_id = p_gym_id
  returning user_id into v_user;
  perform private.reset_review_account(v_user);
end;
$$;

-- {email, rotated_at, enabled}, or null for anyone who may not manage it.
create function public.review_sign_in_status(p_gym_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
           'email', r.email,
           'rotated_at', r.rotated_at,
           'enabled', r.code_hmac is not null
         )
    from public.review_sign_in r
   where private.can_manage_review_sign_in(p_gym_id) and r.gym_id = p_gym_id
$$;

revoke all on function public.admin_rotate_review_code(uuid),
  public.admin_disable_review_code(uuid), public.review_sign_in_status(uuid)
  from public, anon;
grant execute on function public.admin_rotate_review_code(uuid),
  public.admin_disable_review_code(uuid), public.review_sign_in_status(uuid)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Purge: the same job also clears review attempts older than 30 days.
-- Same name, same bigint result (now the total of both tables).
-- ---------------------------------------------------------------------------
create or replace function public.purge_invite_attempts()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_deleted bigint;
  v_review bigint;
begin
  delete from public.invite_attempts where at < now() - interval '30 days';
  get diagnostics v_deleted = row_count;
  delete from public.review_sign_in_attempts where at < now() - interval '30 days';
  get diagnostics v_review = row_count;
  return v_deleted + v_review;
end;
$$;

revoke all on function public.purge_invite_attempts() from public, anon, authenticated;
grant execute on function public.purge_invite_attempts() to service_role;
