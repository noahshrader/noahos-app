-- Career Discovery (Phase 1): the feature's own settings and the places its results will be kept. Nothing is written here until the person turns the feature on in the app.
-- Like every table, these are only reached through the functions (database owner); the public roles have nothing.

-- One row, like `config`: whether the feature is on, and the profile the Mac pushed while it is on (`{}` while it is off: the cloud holds no profile of a feature that is off).
create table if not exists career_config (
  id int primary key default 1 check (id = 1),
  enabled boolean not null default false,
  settings jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
insert into career_config (id) values (1) on conflict do nothing;

-- One row for each opportunity (an official job opening, or, later, a hiring signal). Empty until discovery runs (Phase 2).
create table if not exists career_opportunities (
  id text primary key,                   -- a stable key: the source, the board's company and the board's job id
  type text not null default 'job' check (type in ('job', 'signal')),
  source_name text not null,             -- greenhouse | lever | ashby (and, later, the search provider)
  company text not null,
  title text not null,
  author text,
  url text not null,                     -- the original posting or post: what the person opens
  apply_url text,
  linked_opening_id text,
  location_text text not null default '',
  remote_eligibility text not null default 'unclear' check (remote_eligibility in ('eligible', 'unclear', 'excluded')),
  salary_text text,
  posted_at timestamptz,
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  last_checked_at timestamptz not null default now(),
  missed_runs int not null default 0,    -- consecutive runs it was not on its board (stale at three)
  status text not null default 'open' check (status in ('open', 'stale')),
  priority text check (priority in ('High', 'Medium', 'Low')),
  fit_summary text,
  caveats text,
  company_context text,
  seen_at timestamptz,                   -- when the person saw it (the badge counts the unseen)
  user_state text not null default 'open' check (user_state in ('open', 'saved', 'dismissed')),
  fingerprint text not null default ''   -- company, title and location, normalised: the repost rule
);
create index if not exists career_opportunities_list on career_opportunities (user_state, status, first_seen_at desc);
create index if not exists career_opportunities_fingerprint on career_opportunities (fingerprint);

-- One row for each watched company: whether its last check worked.
create table if not exists career_sources (
  board text not null check (board in ('greenhouse', 'lever', 'ashby')),
  token text not null,
  name text not null default '',
  last_checked_at timestamptz,
  ok boolean,
  error text,
  listings int not null default 0,
  primary key (board, token)
);

alter table career_config enable row level security;
alter table career_opportunities enable row level security;
alter table career_sources enable row level security;
revoke all on table career_config, career_opportunities, career_sources from anon, authenticated;
