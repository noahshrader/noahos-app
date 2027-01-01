# NoahOS cloud

A private copy of the notes you choose, so AI tools (ChatGPT, Claude) can read them, and add to your workspace, when your Mac is off. Plain Vercel functions over a Supabase Postgres
database. The workspace on your Mac and in iCloud stays the original; this holds a copy that can be deleted and rebuilt at any time.

See `NoahOS Cloud MCP - Implementation Plan.md` in the repository root for the design.

- `api/mcp.ts`: the MCP endpoint (`/mcp`), the same seven-tool contract as the Mac app's server. `create_note` and `append_to_note` are kept as contributions for the Mac to apply, and shown in the copy at once.
- `api/wellknown.ts`: OAuth protected-resource metadata, so a client can find the sign-in provider (WorkOS).
- `api/sync/[op].ts`: what the Mac calls (device token), and the phone, which sends notes only (`manifest`, `notes`, `links`) with the same token (shared through iCloud Keychain). A note older than the copy's is not stored over it (a device that has not yet received the other's change), so the newer one stays: `settings`, `manifest`, `notes`, `links`, `remove` keep the copy up to date; `pending`, `ack`, `contributions`, `resolve` are the contribution queue (the Mac asks what AI tools added, says how each ended, and the person's Retry, Put in Inbox and Dismiss come through `resolve`).
- Career Discovery (`src/career/`, the plan in `NoahOS_Career_Discovery_Brief.md`): `career-settings` and `career-status` are more operations of `api/sync/[op].ts` (the same device token and kill switch): the switch and profile the Mac pushes, and what the cloud holds of them. `supabase/migrations/0004_career.sql` makes its tables; apply it with `scripts/migrate.ts` before deploying. `career-run` runs discovery now (the same as the daily cron, `api/career-run.ts`, which needs `CRON_SECRET`): it reads each source the profile lists and keeps the roles it fits (`src/career/run.ts`; `0005_career_discovery.sql` first). `scripts/career-report.ts` does the reading against the live sites without writing anything. After a run each new role is read by a model (`src/career/model.ts`, `evaluate.ts`, `prompt.ts`; `0006_career_evaluation.sql` first): set `OPENAI_API_KEY` (and `CAREER_MODEL`, `gpt-5.4-nano` if unset, and optionally `CAREER_REASONING`) in the Vercel project, and a monthly spend limit in the OpenAI dashboard; with no key roles are listed with a priority from the rules alone. `career-roles`, `career-seen`, `career-act` and `career-delete` (`src/career/roles.ts`) are what the apps read and do with the roles (list by filter with counts, mark seen, Save and Dismiss, delete what was found). `scripts/career-eval-set.ts` runs the hand-labelled set in `eval/career-labelled.json` against the real model.
- `api/keepalive.ts`: a daily cron that runs one query so that a free Supabase project is not paused for inactivity, and drops the text of contributions applied more than 30 days ago (their ids stay).
- `src/`: the code. `supabase/migrations/`: the schema. `scripts/`: one-time setup. `test/`: tests, including `golden/mcp.json`, which the Swift MCP tools wrote
  and the cloud copy must answer the same way, and `golden/writes.json`, what the Swift `create_note` and `append_to_note` answered and wrote (regenerate both with
  `NOAHOS_WRITE_GOLDEN=<path to cloud/test/golden/mcp.json> swift test --filter CloudGolden`).

## Tests

    npm install
    npm test            # the cloud code over an in-process Postgres (PGlite), and the parity check against the Swift tools
    npm run typecheck

To try the Mac app against invented notes without Supabase or Vercel: `npx tsx scripts/dev-server.ts` prints a local address and a device token; put them in
Settings, Cloud copy, Connection. To run the Swift end-to-end tests against it: `NOAHOS_CLOUD_TEST_URL=... NOAHOS_CLOUD_TEST_TOKEN=... NOAHOS_CLOUD_TEST_DEV=1 swift test --filter CloudSync`
(the dev server also takes `POST /dev/call`, a tool called as a signed-in AI client would call it, so that a test can add a note in the cloud, apply it on the Mac, and check that the
copy agrees). Never run these against a deployment that holds anything: the first test empties it.

## Live smoke test

Run it after every deployment, and after changing anything that touches the database. It exercises the same paths as the tests, but through the real Postgres driver and the
real deployment, where the two have differed (the driver encodes JSON parameters twice unless they are cast through text). It only touches notes in a `Smoke/<run>/` folder of
its own (inside a folder the copy holds, when it holds only some; `SMOKE_FOLDER` chooses another), removes them when done, and never changes settings, so it is safe
beside real use:

    SMOKE_URL=https://<project>.vercel.app SMOKE_TOKEN=<device token> DATABASE_URL=<pooler string> npm run smoke

## Setup (once)

1. Supabase (Free plan): create a project. Use the **transaction pooler** connection string (Project, Connect), which works from Vercel and from IPv4-only networks.
2. Apply the schema and pair the Mac (the connection string stays in your shell, never in a file):

       DATABASE_URL='postgresql://postgres.<ref>:<password>@<pooler host>:6543/postgres' npx tsx scripts/migrate.ts
       DATABASE_URL='...' npx tsx scripts/pair.ts      # prints the device token once

3. Vercel (Hobby): a new project with this folder (`cloud/`) as its root. Environment variables, all of them secret:
   - `DATABASE_URL`: the same connection string.
   - `CRON_SECRET`: any long random string (Vercel sends it to the daily keepalive).
   - `PUBLIC_URL`: only for a staging address that is not the one the person connects tools to; leave unset otherwise.
4. NoahOS, Settings, Cloud copy, Connection: the server address (the project's `https://….vercel.app`) and the device token. Then turn the copy on.

Nothing here changes your workspace. Turning the copy off and choosing to delete it removes every note from the database and sends nothing else (not even the ledger). The contribution records stay: their ids and paths, so that a repeat is still a duplicate, the text of those not yet applied (so it is never lost), and the text of applied ones until the keepalive drops it after 30 days. To remove them too: `delete from contributions;` in the SQL editor, after Settings shows nothing waiting; the remote kill switch is `update config set enabled = false`
in the Supabase SQL editor, which makes every endpoint refuse, with the Mac off.

## Limits (what keeps the free tiers from filling)

- A note over 1 MB is not copied (the Mac says which). The notes' text may add up to 120 MB (`CLOUD_MAX_BYTES` changes it): past it a note is refused with "the cloud copy is full", never cut; Settings says how many were not copied, and the Mac does not send them again unchanged until the copy has shrunk. The database holds each note twice (as written and folded for search) plus indexes, so 120 MB of text stays well under Supabase Free's 500 MB.
- 200 contributions at most wait for the Mac; a new one is refused with a message until the Mac has run. The text of contributions applied more than 30 days ago is dropped by the daily keepalive (their ids stay, so a repeat is still a duplicate).
- Logs: one line per tool call (its name, whether it failed, the size of its answer in bytes, so that an empty answer can be told from one a client lost, and the sign-in token's client identifier, which is public: a URL or an id the provider made), one per refused sign-in (the reason), one per unexpected error (its kind). Never a note, a query, a path or a token. `npx vercel logs --since 1h` reads them.
- Kill switch: `update config set enabled = false;` in the Supabase SQL editor stops the MCP endpoint and the sync endpoints at once, with the Mac off. `true` turns them on again.

## Export

    DATABASE_URL='...' npx tsx scripts/export.ts ~/noahos-cloud-export.json            # contributions, settings, list of notes
    DATABASE_URL='...' npx tsx scripts/export.ts ~/noahos-cloud-export.json --notes    # and the notes' text (a copy of the workspace: keep the file private)

The workspace is the source of truth, so the notes can always be copied again; the contributions are the only thing the cloud holds that the workspace may not yet (those not yet applied).

## Production (live since December 24, 2026)

`https://notes.noahshrader.com/mcp` is served by this project (Vercel `noahos-cloud`, Supabase for the copy); the existing ChatGPT connector, signed in through WorkOS, reads and adds notes with the Mac off. The workspace is copied in full (all folders; about 2,140 notes, 13 MB of text). NoahOS applies what AI tools add whenever it runs, and the Mac's own MCP server is off (Settings, MCP). The Cloudflare tunnel `noahos` is still installed and its launch agent still runs, with nothing routed to it: it is the rollback. Checks after any change: `npm run smoke` (with `SMOKE_URL=https://notes.noahshrader.com`, the device token and the database string for the full run), and a read and a write from ChatGPT with NoahOS closed. A copy of the workspace and its ledger from just before the cutover is in `~/NoahOS-backups/`.

Deleting a note on the Mac removes it from the copy at the next copy; its contribution record stays, so an AI repeating the same `contribution_id` is told `duplicate` (the note was removed) and nothing is made again.

## Cutover: notes.noahshrader.com from the Mac's tunnel to Vercel (done; kept as the record and the way back)

The steps as they were done. Existing connections kept working: the address, the sign-in provider and the tools are the same, and
the cloud accepts the address the Mac pushed as its own (`publicURL`) as the token's audience.

1. In NoahOS, Settings, Cloud copy: choose the folders (or all), see what would be copied, turn it on, and wait for the first copy. The Mac pushes its settings, its ledger of earlier contributions and every note in scope.
2. Run the checks against staging with the real notes: `npm run smoke`, and one read and one write from ChatGPT at the staging address.
3. Vercel, the project's Domains: add `notes.noahshrader.com` (`noahshrader.com` is already in the same Vercel team, for the website; Vercel shows the DNS record it wants for the subdomain). Do not remove the tunnel yet.
4. Cloudflare, DNS: change the record for `notes` from the tunnel's CNAME to the record Vercel showed, **DNS only** (grey cloud, no proxy). Note the old value first: it is the rollback.
5. Check: `SMOKE_URL=https://notes.noahshrader.com SMOKE_TOKEN=... npm run smoke`, then ChatGPT on its existing connection, with NoahOS closed. Vercel issues the certificate a few minutes after the record changes; the address may refuse connections until then.
6. Settings, MCP: turn the Mac's own server off (the tunnel can stay installed). The Mac applies what AI tools add whenever NoahOS runs.

### Rollback (minutes)

1. Cloudflare, DNS: put the old tunnel record back: either `cloudflared tunnel route dns noahos notes.noahshrader.com` (from `~/.cloudflared/bin`; it replaces the record with the tunnel's, proxied), or by hand (the value noted in step 4). Make sure the tunnel is running (its launch agent is `com.noahshrader.noahos-tunnel`) and turn the Mac's MCP server on in Settings (`mcp.enabled`), then restart NoahOS: the server starts when the app opens the workspace.
2. Contributions made in the cloud that the Mac has not applied yet are not lost: with the cloud copy still on, run NoahOS until Settings shows nothing waiting, and only then turn the copy off. Applied ones are in the workspace and in its ledger, so the Mac's own MCP treats a repeat as a duplicate.
3. Optional: `update config set enabled = false;` so the cloud answers nothing, and export first if you want to keep a record.

## What the ledger sends

With the copy on, the Mac sends its workspace ledger (the record of what AI tools contributed through its own MCP) once per session: each contribution's id, tool, the path of its note, the hash of what the AI wrote, the AI's name and the time. Never note text. It includes notes outside the copied folders and notes since deleted, so that an old contribution can never make a deleted note again in the cloud.

## Clients

ChatGPT has been tested end to end (reads, writes, duplicates, the Mac applying them). Claude has not: the organization the person's Claude account belongs to does not allow custom connectors. The server speaks the same MCP and sign-in either client uses, and labels a connection from the sign-in token's client identifier (`chatgpt.com`/`openai.com` → ChatGPT, `claude.ai`/`anthropic.com` → Claude), as the Mac's own server does.

## Free-tier notes

Supabase Free pauses a project after about a week of low activity; the daily keepalive prevents it. Vercel Hobby is for personal, non-commercial use, takes request bodies
up to 4.5 MB (uploads are batched to under 1 MB) and runs functions up to 5 minutes. Check both vendors' current terms when setting up.
