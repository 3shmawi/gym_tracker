-- Online coaching, part C1c (the apps): two small server additions
-- (docs/designs/online_coaching.md §6.1, §10).
--
--   * A membership's role never changes inside a coaching space (a pending
--     owner becoming the active owner keeps the role, so accepting works).
--   * my_coaching(p_membership): what the client of a coach sees about their
--     own coaching: since when solo workouts are shared and the phone the
--     coach saved. contact_phone is in no grant; this definer function is the
--     only way the member reads it, and only their own.
--
-- Docs read 2026-12-18: PostgreSQL 16 CREATE TRIGGER (BEFORE UPDATE row
-- triggers) and Supabase "Database Functions" (security definer with an empty
-- search_path).

-- ---------------------------------------------------------------------------
-- 1. No role change in a coaching space
-- ---------------------------------------------------------------------------
create function private.memberships_coach_role_fixed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.role is distinct from old.role and private.is_coach_gym(new.gym_id) then
    raise exception 'not_supported' using errcode = '22023';
  end if;
  return new;
end;
$$;

revoke all on function private.memberships_coach_role_fixed() from public, anon, authenticated;

create trigger memberships_coach_role_fixed
  before update on public.memberships
  for each row execute function private.memberships_coach_role_fixed();

-- ---------------------------------------------------------------------------
-- 2. my_coaching
-- ---------------------------------------------------------------------------
create function public.my_coaching(p_membership uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m public.memberships;
begin
  select * into v_m from public.memberships where id = p_membership;
  if not found
     or v_m.person_id is distinct from private.current_person_id()
     or v_m.status <> 'active' or v_m.role <> 'trainee'
     or not private.is_coach_gym(v_m.gym_id) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object(
    'ok', true,
    'shares_solo_since', v_m.share_solo_since,
    'contact_phone', v_m.contact_phone
  );
end;
$$;

revoke all on function public.my_coaching(uuid) from public, anon;
grant execute on function public.my_coaching(uuid) to authenticated;
