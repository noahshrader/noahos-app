-- Phase 2: the contribution queue. A contribution the Mac has not applied waits here; `retry_after` spaces out the Mac's retries.
alter table contributions add column if not exists retry_after timestamptz;
-- The statuses the Mac asks for (pending, or retry once its time has come), oldest first.
create index if not exists contributions_queue on contributions (created_at) where status in ('pending', 'retry');
-- The notes a contribution not yet applied made or changed.
create index if not exists notes_pending on notes (pending_contribution_id) where pending_contribution_id is not null;
-- Contribution rows are only ever reached through the functions (database owner); the public roles have nothing, as 0002 set for the first tables.
revoke all on table contributions from anon, authenticated;
