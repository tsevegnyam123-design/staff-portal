-- Runs every 5 minutes. Each open entry's effective cutoff is
-- its own check-in timestamp + 24 hours, not the cron execution time.
create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule(
  'staff-portal-attendance-auto-close',
  '*/5 * * * *',
  $$select public.portal_v2_attendance_auto_close();$$
);