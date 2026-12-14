-- Azm Desk: the "contacted" marks of the renewals follow-up (N2a,
-- docs/designs/renewals_followup.md 6.2, 6.3). One more synced desk table:
-- `desk_reminders` mirrors the desk's append-only `reminders`. Same shape as
-- every other mirror (0035): the desk columns plus gym_id, desk_id, server_seq,
-- received_at, composite FKs that cascade, RLS on and every grant revoked
-- (only the service role, through desk_api, reads or writes it).
--
-- The server checks shapes through the FKs only (F12): a mark for the
-- subscription of another customer, or the 1,001st mark of a day, is stored
-- (the desk checks those; a refused tx would be a support case for a harmless
-- row). Deploy order (design 6.2): this migration and `desk_api` first, then the
-- desk installer.

-- The one list of mirror tables, with `reminders` added (ord 4: after the
-- customers and subscriptions its FKs point at).
create or replace function private.desk_tables()
returns table (name text, mutable boolean, ord int)
language sql
immutable
set search_path = ''
as $$
  select * from (values
    ('customers', true, 1),
    ('packages', true, 1),
    ('products', true, 1),
    ('desk_staff', true, 1),
    ('settings', true, 1),
    ('cash_session_events', false, 1),
    ('staff_events', false, 1),
    ('sales', false, 2),
    ('expenses', false, 2),
    ('subscriptions', false, 3),
    ('subscription_events', false, 4),
    ('payments', false, 4),
    ('check_ins', false, 4),
    ('check_in_voids', false, 5),
    ('sale_lines', false, 3),
    ('stock_moves', false, 3),
    ('reminders', false, 4)
  ) as t (name, mutable, ord)
$$;

create table public.desk_reminders (
  id text not null check (char_length(id) between 1 and 64),
  created_at bigint not null check (created_at >= 0),
  staff_id text not null check (char_length(staff_id) between 1 and 64),
  tx_id text not null check (char_length(tx_id) between 1 and 64),
  customer_id text not null check (char_length(customer_id) <= 64),
  list text not null check (list in ('expiring', 'expired', 'debt')),
  subscription_id text check (char_length(subscription_id) <= 64),
  channel text not null check (channel in ('whatsapp', 'other')),
  business_date date not null,
  gym_id uuid not null references public.gyms (id) on delete cascade,
  desk_id uuid not null,
  server_seq bigint not null check (server_seq > 0),
  received_at timestamptz not null default now(),
  primary key (gym_id, id),
  foreign key (gym_id, customer_id) references public.desk_customers (gym_id, id) on delete cascade,
  foreign key (gym_id, subscription_id) references public.desk_subscriptions (gym_id, id) on delete cascade
);

create index desk_reminders_seq_idx on public.desk_reminders (gym_id, server_seq);
-- The follow-up lookups (N2b): a customer's marks of one list.
create index desk_reminders_customer_idx on public.desk_reminders (gym_id, customer_id, list);

alter table public.desk_reminders enable row level security;
revoke all on table public.desk_reminders from anon, authenticated;
