-- Row level security already hides every row from the public API roles, but Supabase grants them every privilege on new tables by default, and TRUNCATE is not
-- subject to row level security. Only the database owner (the Vercel functions) needs these tables: the public roles get nothing at all.
revoke all on table config, notes, contributions from anon, authenticated;
