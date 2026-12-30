-- NoahOS cloud: a disposable read replica of the workspace (notes) and the queue of contributions the Mac has not applied yet.
-- Only the Vercel functions connect (as the database owner, over the pooler). Row level security is on with no policies, so the
-- public API keys (anon, authenticated) can read and write nothing.

create table if not exists config (
  id int primary key default 1 check (id = 1),
  -- The remote kill switch: false makes every endpoint refuse, with the Mac off. Editable in the Supabase dashboard.
  enabled boolean not null default true,
  -- What the Mac pushes: the MCP settings (permissions, sign-in provider, allowed subjects, cloud scope), time zone, default instructions.
  settings jsonb not null default '{}'::jsonb,
  -- SHA-256 (hex) of the Mac's device token. Null until paired: the sync endpoints refuse everything while it is null.
  device_token_hash text,
  updated_at timestamptz not null default now()
);
insert into config (id) values (1) on conflict do nothing;

create table if not exists notes (
  path text primary key,                 -- relative path in the workspace, exactly as on disk ("Areas/Health/Sleep.md")
  sha text not null,                     -- SHA-256 (hex) of the file's bytes: the version read_note gives
  title text not null,
  title_key text not null,               -- normalized (NFC, lowercase) title
  path_key text not null,                -- normalized path without ".md"
  folder text not null,                  -- "" at the workspace's root
  folder_key text not null,
  modified timestamptz not null,
  created timestamptz not null,
  body text not null,                    -- the text as read_note returns it, properties included
  title_folded text not null,            -- lowercase, no accents, no width variants: what search matches in
  body_folded text not null,
  linked_from text[] not null default '{}',   -- notes that link here, computed by the Mac from its index
  links_hash text not null default '',   -- short hash of linked_from, so the Mac sees when only the links changed
  pending_contribution_id text,          -- set while a contribution not yet applied on the Mac made or changed this row (phase 2)
  synced_at timestamptz not null default now()
);
create index if not exists notes_folder_key on notes (folder_key);
create index if not exists notes_title_key on notes (title_key);
create index if not exists notes_path_key on notes (path_key);
create index if not exists notes_modified on notes (modified desc);

-- Phase 2 uses this; it exists now so that the schema is migrated once. The ledger of what AI tools contributed (never deleted) and the queue.
create table if not exists contributions (
  contribution_id text primary key,      -- the AI's stable key (or content:/append: digest), unique across create and append, as in the workspace ledger
  tool text not null,                    -- create_note | append_to_note
  source text not null,
  connection text not null,
  status text not null default 'pending'
    check (status in ('pending', 'applied', 'skipped_edited', 'skipped_duplicate', 'retry', 'failed', 'dismissed')),
  op jsonb not null default '{}'::jsonb, -- what the Mac is to write: rendered text or section, target path, expected hash
  path text not null default '',
  body_sha text not null default '',     -- hash of what the AI wrote, to tell whether the person has edited it since
  attempts int not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  applied_at timestamptz
);
create index if not exists contributions_status on contributions (status, created_at);

alter table config enable row level security;
alter table notes enable row level security;
alter table contributions enable row level security;
