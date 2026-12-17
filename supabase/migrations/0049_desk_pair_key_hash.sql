-- Safe desk pairing: the desk makes its own key and sends only its SHA-256.
-- A key hash that already belongs to an active desk is a retry of a pairing that
-- already happened (the answer was lost): return that desk again, whatever the
-- code, and change nothing else. A hash of a retired or revoked desk gives
-- key_in_use so the desk makes a new key. See docs/designs/desk_safe_pairing.md.

create or replace function public.desk_pair(p_code text, p_device_name text, p_ip text, p_key_hash text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ip text := private.hash_ip(coalesce(nullif(left(p_ip, 64), ''), 'unknown'));
  v_name text := btrim(coalesce(p_device_name, ''));
  v_code text := regexp_replace(btrim(coalesce(p_code, '')), '[[:space:]-]', '', 'g');
  v_p public.desk_pairings;
  v_desk uuid;
  v_gym_name text;
  v_existing public.gym_desks;
begin
  if char_length(v_code) <> 8 or v_name = '' or char_length(v_name) > 80
     or p_key_hash is null or p_key_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('result', 'bad_request');
  end if;

  -- One pairing at a time: the counters below stay exact.
  perform pg_advisory_xact_lock(hashtextextended('desk_pair', 0));

  -- The desk made its own key, so a hash we already know is a retry of a pairing
  -- that happened (the answer was lost): finish it, whatever the code.
  select * into v_existing from public.gym_desks where key_hash = p_key_hash;
  if found then
    if v_existing.status <> 'active' then
      return jsonb_build_object('result', 'key_in_use');
    end if;
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, true);
    select g.name into v_gym_name from public.gyms g where g.id = v_existing.gym_id;
    return jsonb_build_object(
      'result', 'ok',
      'desk_id', v_existing.id,
      'gym_id', v_existing.gym_id,
      'gym_name', v_gym_name,
      'keys', private.desk_keyring(v_existing.gym_id),
      'has_snapshot', exists (
        select 1 from storage.objects o
         where o.bucket_id = 'desk-snapshots' and o.name like v_existing.gym_id::text || '/%'
      )
    );
  end if;

  if (select count(*) from public.desk_pairing_attempts
       where ip_hash = v_ip and not ok and at > now() - interval '1 hour') >= 10
     or (select count(*) from public.desk_pairing_attempts
          where not ok and at > now() - interval '1 hour') >= 500 then
    return jsonb_build_object('result', 'throttled');
  end if;

  select * into v_p from public.desk_pairings where code_hmac = private.review_code_hmac(v_code);
  if not found then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_unknown');
  end if;
  if v_p.used_at is not null then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_used');
  end if;
  if v_p.expires_at <= now() then
    insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, false);
    return jsonb_build_object('result', 'code_expired');
  end if;
  insert into public.desk_pairing_attempts (ip_hash, ok) values (v_ip, true);

  -- Under the lock on the gym: retire the active desk, rotate the key, add the new desk.
  perform private.lock_gym(v_p.gym_id);

  update public.gym_desks
     set status = 'retired', retired_at = now()
   where gym_id = v_p.gym_id and status = 'active';
  perform private.rotate_backup_key(v_p.gym_id);

  insert into public.gym_desks (gym_id, device_name, key_hash)
  values (v_p.gym_id, v_name, p_key_hash)
  returning id into v_desk;
  insert into public.desk_gym_state (gym_id) values (v_p.gym_id) on conflict do nothing;

  update public.desk_pairings set used_at = now(), desk_id = v_desk where id = v_p.id;
  perform private.desk_alert(v_p.gym_id, 'desk_paired', null, null, v_name,
    jsonb_build_object('desk_id', v_desk));

  select g.name into v_gym_name from public.gyms g where g.id = v_p.gym_id;
  return jsonb_build_object(
    'result', 'ok',
    'desk_id', v_desk,
    'gym_id', v_p.gym_id,
    'gym_name', v_gym_name,
    'keys', private.desk_keyring(v_p.gym_id),
    'has_snapshot', exists (
      select 1 from storage.objects o
       where o.bucket_id = 'desk-snapshots' and o.name like v_p.gym_id::text || '/%'
    )
  );
end;
$$;

revoke all on function public.desk_pair(text, text, text, text) from public, anon, authenticated;
grant execute on function public.desk_pair(text, text, text, text) to service_role;
