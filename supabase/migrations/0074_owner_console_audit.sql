-- Owner console, PR 4: reading the audit log (docs/designs/owner_console.md §4.5,
-- docs/features/owner_console.md). One function for `owner_api`, secret key only.
-- It changes nothing and writes no audit row.

-- One page of 50 rows, newest first. `p_before`: only rows with a smaller
-- number (null = the newest page). `p_problems`: only refused and failed rows.
-- The newest page also carries the check of the whole chain. Never answers with
-- an address hash, the before or after data, or an admin, passkey or gym id.
create function public.owner_console_audit(p_token_hash bytea, p_before bigint, p_problems boolean, p_ip text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
  v_rows jsonb;
  v_more boolean;
  v_chain jsonb;
begin
  select * into v_c from private.owner_session_check(p_token_hash, 'full', false);
  if v_c.status <> 'ok' then
    if v_c.status = 'no_session' then
      perform private.owner_auth_failure('session', private.owner_ip_hash(p_ip));
    end if;
    return jsonb_build_object('status', v_c.status);
  end if;

  -- One more than the page, to know whether there are older rows.
  with page as (
    select a.id, a.at, a.action, a.result, a.gym_name, a.reason, a.passkey_id, a.after_data ->> 'label' as about,
           row_number() over (order by a.id desc) as n
      from private.owner_audit a
     where (p_before is null or a.id < p_before)
       and (p_problems is not true or a.result <> 'ok')
     order by a.id desc
     limit 51
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'at', p.at, 'action', p.action, 'result', p.result,
             'gym', p.gym_name, 'reason', p.reason, 'passkey', k.label, 'about', p.about)
           order by p.id desc) filter (where p.n <= 50), '[]'),
         count(*) > 50
    into v_rows, v_more
    from page p
    left join private.owner_passkeys k on k.id = p.passkey_id;

  if p_before is null then
    select jsonb_build_object('broken_at', v.broken_at, 'last_id', v.last_id, 'last_hash', encode(v.last_hash, 'hex'))
      into v_chain
      from private.owner_audit_verify() v;
  end if;

  return jsonb_build_object('status', 'ok', 'rows', v_rows, 'more', v_more, 'chain', v_chain);
end;
$$;

revoke all on function public.owner_console_audit(bytea, bigint, boolean, text) from public, anon, authenticated;
grant execute on function public.owner_console_audit(bytea, bigint, boolean, text) to service_role;
