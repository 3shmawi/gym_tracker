-- Azm Desk releases: the update feed's data (docs/designs/desk_releases.md 6.6).
-- `desk_releases` is the list of published desk versions; `desk_update_control`
-- is the kill switch (one row). Only the service role reads or writes them:
-- the `update` route of desk_api, the release workflow (registers a release)
-- and the desk-control workflow (pause, block). RLS is on with no policies and
-- every grant revoked, so `anon` and `authenticated` can do nothing.
--
-- `gym_desks.app_version` is the version a desk last reported when it asked
-- for an update, so the owner can see which gyms run which build.

create table public.desk_releases (
  version text primary key check (version ~ '^\d+\.\d+\.\d+$'),
  url text not null,
  signature text not null check (char_length(signature) between 100 and 2000),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  min_binary text not null check (min_binary ~ '^\d+\.\d+\.\d+$'),
  published_at timestamptz not null default now(),
  blocked boolean not null default false,
  blocked_reason text check (char_length(blocked_reason) <= 200),
  rollback_to text references public.desk_releases (version),
  check (url = 'https://github.com/3shmawi/gym_tracker/releases/download/desk-v'
               || version || '/azm-desk_' || version || '_x64-setup.exe'),
  check (rollback_to is null or blocked)
);

create table public.desk_update_control (
  id boolean primary key default true check (id),
  paused boolean not null default false,
  reason text check (char_length(reason) <= 200),
  updated_at timestamptz not null default now()
);

insert into public.desk_update_control default values;

alter table public.gym_desks
  add column app_version text check (char_length(app_version) <= 32),
  add column last_update_check_at timestamptz;

alter table public.desk_releases enable row level security;
alter table public.desk_update_control enable row level security;
revoke all on table public.desk_releases from anon, authenticated;
revoke all on table public.desk_update_control from anon, authenticated;
