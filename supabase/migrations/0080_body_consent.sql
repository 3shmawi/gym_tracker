-- Consent for body measurements and progress photos, server part
-- (docs/designs/body_consent.md §4; docs/features/body_progress.md).
--
-- Nothing is refused yet: the checks on uploads and on what staff read come in
-- a later migration, once the members have an app that asks. No text is
-- published here either: until a migration publishes one in both languages,
-- `give_body_consent` answers `consent_not_ready`.
--
-- To undo: a new migration drops the functions, then the tables.

-- ---------------------------------------------------------------------------
-- 1. The published texts: written by migrations only, never changed
-- ---------------------------------------------------------------------------
create table private.consent_texts (
  version text not null check (version ~ '^\d{4}-\d{2}-\d{2}$'),
  locale text not null check (locale in ('ar', 'en')),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  published_at timestamptz not null default now(),
  primary key (version, locale)
);
alter table private.consent_texts enable row level security;
revoke all on table private.consent_texts from public, anon, authenticated, service_role;

create trigger consent_texts_append_only
  before update or delete on private.consent_texts
  for each row execute function private.append_only();
create trigger consent_texts_no_truncate
  before truncate on private.consent_texts
  for each statement execute function private.append_only();

-- The newest version published in both languages; null when there is none.
create function private.current_consent_text()
returns text
language sql
stable
set search_path = ''
as $$
  select t.version from private.consent_texts t
   group by t.version
  having count(*) = 2
   order by t.version desc
   limit 1
$$;
revoke all on function private.current_consent_text() from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. What each person answered. Rows are only added; the newest one of a kind
--    decides. They go with the account (cascade), so no append-only trigger:
--    instead no API role may write, and only the functions below insert.
-- ---------------------------------------------------------------------------
create table public.member_consents (
  id bigint generated always as identity primary key,
  person_id uuid not null references public.people (id) on delete cascade,
  kind text not null check (kind in ('body', 'body_photos')),
  action text not null check (action in ('agree', 'withdraw')),
  version text,
  locale text,
  sha256 text,
  adult_or_guardian boolean,
  at timestamptz not null default now(),
  foreign key (version, locale) references private.consent_texts (version, locale),
  -- A yes always carries what was agreed to; a withdrawal carries nothing.
  check (case action
    when 'agree' then version is not null and locale is not null
      and sha256 is not null and adult_or_guardian is true
    else version is null and locale is null
      and sha256 is null and adult_or_guardian is null
  end)
);
create index member_consents_newest on public.member_consents (person_id, kind, id desc);

alter table public.member_consents enable row level security;
revoke all on table public.member_consents from anon, authenticated;
revoke all on table public.member_consents from public, service_role;
grant select on table public.member_consents to authenticated;

-- The person only: no gym, coach or captain reads it.
create policy "read own consents" on public.member_consents
  for select to authenticated
  using (person_id = (select private.current_person_id()));

-- True only when the newest answer is a yes.
create function private.has_consent(p_person uuid, p_kind text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select c.action = 'agree' from public.member_consents c
     where c.person_id = p_person and c.kind = p_kind
     order by c.id desc
     limit 1), false)
$$;
revoke all on function private.has_consent(uuid, text) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. my_body_consent(): what the app needs to decide whether to ask
--    {version, body: {agreed, at, version}, body_photos: {...},
--     on_server: {entries, photos}}; `version` null = nothing to ask yet.
-- ---------------------------------------------------------------------------
create function private.body_consent_state(p_person uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'version', private.current_consent_text(),
    'body', coalesce((
      select jsonb_build_object('agreed', c.action = 'agree', 'at', c.at, 'version', c.version)
        from public.member_consents c
       where c.person_id = p_person and c.kind = 'body'
       order by c.id desc limit 1),
      jsonb_build_object('agreed', false, 'at', null, 'version', null)),
    'body_photos', coalesce((
      select jsonb_build_object('agreed', c.action = 'agree', 'at', c.at, 'version', c.version)
        from public.member_consents c
       where c.person_id = p_person and c.kind = 'body_photos'
       order by c.id desc limit 1),
      jsonb_build_object('agreed', false, 'at', null, 'version', null)),
    'on_server', jsonb_build_object(
      'entries', (select count(*) from public.body_entries e
                   where e.person_id = p_person and e.deleted_at is null),
      'photos', (select count(*) from public.body_photos p
                  where p.person_id = p_person and p.deleted_at is null)))
$$;
revoke all on function private.body_consent_state(uuid) from public, anon, authenticated, service_role;

create function public.my_body_consent()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return private.body_consent_state(v_person);
end;
$$;
revoke all on function public.my_body_consent() from public, anon;
grant execute on function public.my_body_consent() to authenticated;

-- The kinds a call names: 1 or 2 known, different words.
create function private.consent_kinds_ok(p_kinds text[])
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    array_ndims(p_kinds) = 1
    and cardinality(p_kinds) between 1 and 2
    and array_position(p_kinds, null) is null
    and p_kinds <@ array['body', 'body_photos']
    and (select count(distinct k) from unnest(p_kinds) k) = cardinality(p_kinds), false)
$$;
revoke all on function private.consent_kinds_ok(text[]) from public, anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. give_body_consent: a yes to the text in force. Agreeing never turns on
--    backup or sharing. The fingerprint is looked up here, never sent.
--    Errors: forbidden (42501); invalid_consent, consent_not_ready,
--    consent_outdated, age_required, body_required, too_many_consents (22023).
-- ---------------------------------------------------------------------------
create function public.give_body_consent(
  p_kinds text[], p_version text, p_locale text, p_adult_or_guardian boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_current text := private.current_consent_text();
  v_sha text;
  v_kind text;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not private.consent_kinds_ok(p_kinds) or p_version is null
     or p_locale is null or p_locale not in ('ar', 'en') then
    raise exception 'invalid_consent' using errcode = '22023';
  end if;
  if v_current is null then
    raise exception 'consent_not_ready' using errcode = '22023';
  end if;
  if p_version <> v_current then
    raise exception 'consent_outdated' using errcode = '22023';
  end if;
  if p_adult_or_guardian is not true then
    raise exception 'age_required' using errcode = '22023';
  end if;

  -- The same lock as the body data (0055): a yes and an erase never mix.
  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
  if not ('body' = any (p_kinds)) and not private.has_consent(v_person, 'body') then
    raise exception 'body_required' using errcode = '22023';
  end if;
  -- Only a yes is limited; withdrawing always works.
  if (select count(*) from public.member_consents c
       where c.person_id = v_person and c.at > now() - interval '1 day') >= 50 then
    raise exception 'too_many_consents' using errcode = '22023';
  end if;
  select t.sha256 into strict v_sha from private.consent_texts t
   where t.version = v_current and t.locale = p_locale;

  foreach v_kind in array array['body', 'body_photos'] loop
    continue when not (v_kind = any (p_kinds));
    -- The same yes twice (a lost answer sent again) is one row.
    continue when exists (
      select 1 from (
        select c.action, c.version from public.member_consents c
         where c.person_id = v_person and c.kind = v_kind
         order by c.id desc limit 1) newest
       where newest.action = 'agree' and newest.version = v_current);
    insert into public.member_consents
      (person_id, kind, action, version, locale, sha256, adult_or_guardian)
    values (v_person, v_kind, 'agree', v_current, p_locale, v_sha, true);
  end loop;
  return private.body_consent_state(v_person);
end;
$$;
revoke all on function public.give_body_consent(text[], text, text, boolean) from public, anon;
grant execute on function public.give_body_consent(text[], text, text, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. withdraw_body_consent: a no, and the data goes in the same transaction,
--    so staff lose it at once. Works for someone who never answered too (their
--    data is from before the question). The files are the app's job, then the
--    daily sweep's (desk_api/admin_body_photo_sweep).
--    'body' withdraws the photos too: a photo belongs to a measurement.
--    Errors: forbidden (42501), invalid_consent (22023).
-- ---------------------------------------------------------------------------
create function public.withdraw_body_consent(p_kinds text[])
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_person uuid := private.current_person_id();
  v_all boolean;
  v_kind text;
begin
  if v_person is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if not private.consent_kinds_ok(p_kinds) then
    raise exception 'invalid_consent' using errcode = '22023';
  end if;
  v_all := 'body' = any (p_kinds);

  perform pg_advisory_xact_lock(hashtextextended(v_person::text, 4));
  foreach v_kind in array array['body', 'body_photos'] loop
    continue when v_kind = 'body' and not v_all;
    continue when exists (
      select 1 from (
        select c.action from public.member_consents c
         where c.person_id = v_person and c.kind = v_kind
         order by c.id desc limit 1) newest
       where newest.action = 'withdraw');
    insert into public.member_consents (person_id, kind, action)
    values (v_person, v_kind, 'withdraw');
  end loop;

  if v_all then
    perform private.delete_body_data(v_person);
  else
    update public.body_shares set photos = false where person_id = v_person and photos;
    -- `checkin_photo_deleted` (0058) takes them out of the check-ins.
    delete from public.body_photos where person_id = v_person;
  end if;
  return private.body_consent_state(v_person);
end;
$$;
revoke all on function public.withdraw_body_consent(text[]) from public, anon;
grant execute on function public.withdraw_body_consent(text[]) to authenticated;

-- The sweep reads which photos are live (explicit: not left to default grants).
grant select on table public.body_photos to service_role;
