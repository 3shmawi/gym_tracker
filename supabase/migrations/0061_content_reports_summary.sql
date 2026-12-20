-- C3a2: the numbers of the message reports for the daily GitHub issue, and the
-- way to close a report (docs/features/online_coaching.md -> "Message reports").
--
--   * public.content_reports_summary(p_since): service_role only. Numbers only (the
--     repository is public, so the issue never carries a text, a gym, a person or an id).
--   * public.content_report_handled(p_id): service_role only; the developer runs it
--     from the SQL editor after answering a report.
--
-- Docs read 2026-12-20: PostgreSQL 16 date_trunc, filter clause on aggregates.

create function public.content_reports_summary(p_since timestamptz)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'open', count(*)::int,
    'new', (count(*) filter (where created_at >= p_since))::int,
    'oldest_open_at', to_char(date_trunc('hour', min(created_at) at time zone 'UTC'),
                              'YYYY-MM-DD"T"HH24":00:00Z'),
    'reasons', jsonb_build_object(
      'spam', (count(*) filter (where reason = 'spam'))::int,
      'abuse', (count(*) filter (where reason = 'abuse'))::int,
      'sexual', (count(*) filter (where reason = 'sexual'))::int,
      'danger', (count(*) filter (where reason = 'danger'))::int,
      'other', (count(*) filter (where reason = 'other'))::int
    )
  )
  from public.content_reports
  where handled_at is null;
$$;

revoke all on function public.content_reports_summary(timestamptz) from public, anon, authenticated;
grant execute on function public.content_reports_summary(timestamptz) to service_role;

create function public.content_report_handled(p_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.content_reports set handled_at = now()
  where id = p_id and handled_at is null;
$$;

revoke all on function public.content_report_handled(uuid) from public, anon, authenticated;
grant execute on function public.content_report_handled(uuid) to service_role;
