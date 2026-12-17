-- The door check-in QR on the desk (docs/designs/desk_door_code.md, docs/designs/gym_desk.md §6.14).
--
-- The owner's web makes the gym's check-in code (checkin_code_rotate) and shows it
-- once; the server keeps only its HMAC. The desk may show the same QR on its
-- check-in screen when nothing is printed at the door, so it needs to (a) learn
-- the code and (b) check that the code it saved is still the current one:
--   * desk_checkin_code_check(desk, code): ok | mismatch | none | not_active | throttled.
--     Only the HMAC of the typed or scanned code is compared with the stored one.
--     10 mismatches in 10 minutes for a gym stop the checks for the rest of the
--     window (guessing), counted in desk_door_code_attempts.
--   * desk_checkin_code_rotate(desk): a new code like the owner's web makes it, so
--     the printed one stops working. Raises the owner alert door_code_changed.
-- Both are for the service role only (desk_api routes door_code_check and
-- door_code_rotate), like desk_link_code_create.

-- ---------------------------------------------------------------------------
-- 1. Table: the mismatch counter (no policies, no grants: service role only)
-- ---------------------------------------------------------------------------

create table public.desk_door_code_attempts (
  id bigint generated always as identity primary key,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  at timestamptz not null default now()
);
create index desk_door_code_attempts_gym_idx on public.desk_door_code_attempts (gym_id, at);
alter table public.desk_door_code_attempts enable row level security;
revoke all on table public.desk_door_code_attempts from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. The alert kind (all 22 kinds of 0048 plus `door_code_changed`)
-- ---------------------------------------------------------------------------

alter table public.gym_alerts drop constraint gym_alerts_kind_check;
alter table public.gym_alerts add constraint gym_alerts_kind_check check (kind in (
  'void', 'refund', 'check_in_void', 'override', 'discount_over_limit',
  'extended', 'owner_pin_used', 'pin_lockout', 'cash_difference',
  'ops_gap', 'ops_break', 'ops_rollback', 'restore_from_local',
  'desk_conflict', 'late_ops', 'clock_wrong', 'desk_silent', 'desk_paired',
  'app_checkin_pending', 'app_checkin_far', 'weekly_summary', 'member_request',
  'door_code_changed'
));

-- ---------------------------------------------------------------------------
-- 3. RPCs (desk_api, service_role only)
-- ---------------------------------------------------------------------------

-- {result:'ok'} the code is the gym's current one | {result:'mismatch'} it is not (or is
-- not shaped like a code) | {result:'none'} the gym has no check-in code | {result:'not_active'}
-- | {result:'throttled'} 10 mismatches in the last 10 minutes.
-- The code is trimmed and upper-cased (as private.hash_invite_code does) and must be 16
-- characters of the code alphabet (private.generate_code) before it is hashed.
create function public.desk_checkin_code_check(p_desk_id uuid, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_code text := upper(btrim(coalesce(p_code, '')));
  v_stored bytea;
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    return jsonb_build_object('result', 'not_active');
  end if;
  perform private.lock_gym(v_gym);

  if (select count(*) from public.desk_door_code_attempts a
       where a.gym_id = v_gym and a.at > now() - interval '10 minutes') >= 10 then
    return jsonb_build_object('result', 'throttled');
  end if;

  -- Not shaped like a code: it cannot be the code, and nothing is hashed or counted.
  if v_code !~ '^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$' then
    return jsonb_build_object('result', 'mismatch');
  end if;

  select c.code_hash into v_stored from public.gym_checkin_codes c where c.gym_id = v_gym;
  if not found or v_stored is null then
    return jsonb_build_object('result', 'none');
  end if;

  if v_stored = private.hash_invite_code(v_code) then
    return jsonb_build_object('result', 'ok');
  end if;

  delete from public.desk_door_code_attempts a where a.gym_id = v_gym and a.at < now() - interval '1 day';
  insert into public.desk_door_code_attempts (gym_id) values (v_gym);
  return jsonb_build_object('result', 'mismatch');
end;
$$;

-- {result:'ok', code, rotated_at} | {result:'not_active'}. A new 16-character code like
-- public.checkin_code_rotate makes: the old one (and the QR printed with it) stops working
-- at once; the code is in the answer, once, and only its HMAC is stored. The owner gets a
-- `door_code_changed` alert.
create function public.desk_checkin_code_rotate(p_desk_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_gym uuid;
  v_code text;
  v_hash bytea;
  v_at timestamptz := now();
begin
  select d.gym_id into v_gym from public.gym_desks d where d.id = p_desk_id and d.status = 'active';
  if not found then
    return jsonb_build_object('result', 'not_active');
  end if;
  perform private.lock_gym(v_gym);

  loop
    v_code := private.generate_code(16);
    v_hash := private.hash_invite_code(v_code);
    exit when not exists (select 1 from public.gym_checkin_codes c where c.code_hash = v_hash);
  end loop;
  insert into public.gym_checkin_codes (gym_id, code_hash, rotated_at)
  values (v_gym, v_hash, v_at)
  on conflict (gym_id) do update set code_hash = excluded.code_hash, rotated_at = excluded.rotated_at;

  perform private.desk_alert(v_gym, 'door_code_changed', null, null, null,
    jsonb_build_object('desk_id', p_desk_id));
  return jsonb_build_object('result', 'ok', 'code', v_code, 'rotated_at', v_at);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Grants
-- ---------------------------------------------------------------------------

revoke all on function
  public.desk_checkin_code_check(uuid, text), public.desk_checkin_code_rotate(uuid)
  from public, anon, authenticated;
grant execute on function
  public.desk_checkin_code_check(uuid, text), public.desk_checkin_code_rotate(uuid)
  to service_role;
