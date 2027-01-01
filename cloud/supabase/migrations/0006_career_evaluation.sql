-- Career Discovery (Phase 3): the model's reading of a role, and what it costs. A role is read again only when its `eval_key` is not the current one (the prompt's version and the person's
-- words change it); until it is read, its priority comes from the rules and `evaluated_at` is null. Safe to run again.

alter table career_opportunities add column if not exists eval_key text;
alter table career_opportunities add column if not exists evaluated_at timestamptz;

-- One row for each month: calls made to the model, its tokens, the estimated cost (from the token counts and the model's price), and whether the provider refused for the spend limit.
create table if not exists career_usage (
  month text primary key,                -- 2027-01
  calls int not null default 0,
  input_tokens bigint not null default 0,
  output_tokens bigint not null default 0,
  cost_usd numeric(10, 4) not null default 0,
  limit_reached boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table career_usage enable row level security;
revoke all on table career_usage from anon, authenticated;
