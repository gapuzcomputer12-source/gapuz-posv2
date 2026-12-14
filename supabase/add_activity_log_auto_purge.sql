-- Migration: auto-delete activity_log entries older than 1 month.
--
-- Only activity_log is touched — transactions, returns, refunds,
-- reward_redemptions, and every other table are untouched by this (and by
-- the daily job it schedules). activity_log is append-only/audit-trail
-- data that the rest of the app never joins against for anything
-- load-bearing (reports/stats all come from the actual tables, not from
-- activity_log), so ageing it out is safe.
--
-- Run this once in Supabase Dashboard -> SQL Editor -> New query -> Run.
-- Safe to run again (the extension/function use IF NOT EXISTS / OR
-- REPLACE, and the job is unscheduled before being rescheduled).

-- ── 1. pg_cron ───────────────────────────────────────────────────────
create extension if not exists pg_cron;

-- ── 2. purge_old_activity_logs() — deletes rows older than 1 month,
--    returns how many rows were deleted.
create or replace function purge_old_activity_logs()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_deleted integer;
begin
  delete from activity_log where created_at < now() - interval '1 month';
  get diagnostics v_deleted = row_count;
  return v_deleted;
end;
$$;

-- Only the role pg_cron's jobs run as needs to call this — it's a
-- maintenance routine, not something the frontend ever invokes.
grant execute on function purge_old_activity_logs() to postgres;

-- ── 3. Schedule it — every day at 16:00 UTC (12:00 AM Asia/Manila,
--    UTC+8). Unschedule first so re-running this migration doesn't fail
--    on (or duplicate) an already-scheduled job.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'purge-activity-log-daily') then
    perform cron.unschedule('purge-activity-log-daily');
  end if;
end $$;

select cron.schedule('purge-activity-log-daily', '0 16 * * *', $$select purge_old_activity_logs()$$);

-- ── Verify ─────────────────────────────────────────────────────────
-- select * from cron.job;                      -- confirms the job is scheduled
-- select * from cron.job_run_details order by start_time desc limit 5;  -- past runs, once at least one has fired
-- select purge_old_activity_logs();             -- run it manually any time
