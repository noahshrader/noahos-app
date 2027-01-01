-- Career Discovery (Phase 2): discovery writes to the tables Phase 1 made. A source is any address now (a collector site, a company's board, a feed), so its status row is keyed by kind and address,
-- and a role keeps the address it came from (to count a run that did not find it) and the other places it was also found. Safe to run again.

do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'career_sources' and column_name = 'board') then
    alter table career_sources rename column board to kind;
  end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'career_sources' and column_name = 'token') then
    alter table career_sources rename column token to address;
  end if;
end $$;
alter table career_sources drop constraint if exists career_sources_board_check;

alter table career_opportunities add column if not exists source_address text not null default '';
alter table career_opportunities add column if not exists sources jsonb not null default '[]'::jsonb;   -- the other places the same role was found: [{name, url}]
