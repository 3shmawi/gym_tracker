-- 0053: linking the gym card says which problem it is.
--
-- 0039 answered already_linked for two different cases, so a member could not
-- tell what to do. Now:
--   * the same card already linked to the caller's own membership -> ok (the
--     code is used up; nothing new is written). A second phone signed in to the
--     same account, or a retry after a lost answer, just works.
--   * the card is linked to someone else           -> card_taken
--   * the caller already has a different card here  -> you_have_card
-- Old apps map unknown words to a generic error; the app maps both new words.
-- Grants from 0039 stay (create or replace keeps them).

create or replace function public.link_gym_card(p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.card_person();
  v_user uuid := auth.uid();
  v_code text := private.card_code(p_code);
  v_row public.desk_link_codes;
  v_m public.memberships;
  v_gym_name text;
  v_error text;
  v_same boolean := false;
begin
  perform pg_advisory_xact_lock(hashtextextended('gym_card:' || v_user::text, 0));

  if (select count(*) from public.gym_card_attempts
       where auth_user_id = v_user and kind = 'link' and not ok
         and at > now() - interval '1 hour') >= 10
     or (select count(*) from public.gym_card_attempts
          where kind = 'link' and not ok and at > now() - interval '10 minutes') > 200 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  end if;

  if v_code !~ '^[A-HJKMNP-Z2-9]{6}$' then
    v_error := 'invalid_code';
  else
    select * into v_row from public.desk_link_codes where code_hash = private.hash_invite_code(v_code) for update;
    if not found then
      v_error := 'invalid_code';
    elsif v_row.used_at is not null then
      v_error := 'used';
    elsif v_row.expires_at <= now() then
      v_error := 'expired';
    else
      select m.* into v_m
        from public.memberships m
        join public.gyms g on g.id = m.gym_id
       where m.gym_id = v_row.gym_id and m.person_id = v_person
         and m.role = 'trainee' and m.status = 'active' and g.deleted_at is null;
      if not found then
        v_error := 'not_member';
      elsif exists (
        select 1 from public.desk_customer_links l
         where l.unlinked_at is null and l.membership_id = v_m.id
           and l.gym_id = v_row.gym_id and l.customer_id = v_row.customer_id
      ) then
        -- The same card is already yours (a second phone, or a scan after a
        -- missed answer): use the code up and answer like a fresh link.
        v_same := true;
      elsif exists (
        select 1 from public.desk_customer_links l
         where l.unlinked_at is null
           and l.gym_id = v_row.gym_id and l.customer_id = v_row.customer_id
      ) then
        v_error := 'card_taken';
      elsif exists (
        select 1 from public.desk_customer_links l
         where l.unlinked_at is null and l.membership_id = v_m.id
      ) then
        v_error := 'you_have_card';
      end if;
    end if;
  end if;

  if v_error is not null then
    insert into public.gym_card_attempts (auth_user_id, kind, ok) values (v_user, 'link', false);
    return jsonb_build_object('ok', false, 'error', v_error);
  end if;

  perform private.lock_gym(v_row.gym_id);
  update public.desk_link_codes set used_at = now() where id = v_row.id;
  if not v_same then
    insert into public.desk_customer_links (gym_id, customer_id, membership_id)
    values (v_row.gym_id, v_row.customer_id, v_m.id);
  end if;
  insert into public.gym_card_attempts (auth_user_id, kind, ok) values (v_user, 'link', true);

  select g.name into v_gym_name from public.gyms g where g.id = v_row.gym_id;
  return jsonb_build_object('ok', true, 'gym_id', v_row.gym_id, 'gym_name', v_gym_name);
end;
$$;

