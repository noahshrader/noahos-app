# NoahOS cloud

A private copy of the notes you choose, so AI tools (ChatGPT, Claude) can read them, and add to your vault, when your Mac is off. Plain Vercel functions over a Supabase Postgres
database. The vault on your Mac and in iCloud stays the original; this holds a copy that can be deleted and rebuilt at any time.

See `NoahOS Cloud MCP - Implementation Plan.md` in the repository root for the design.

- `api/mcp.ts`: the MCP endpoint (`/mcp`), the same seven-tool contract as the Mac app's server. `create_note` and `append_to_note` are kept as contributions for the Mac to apply, and shown in the copy at once.
- `api/wellknown.ts`: OAuth protected-resource metadata, so a client can find the sign-in provider (WorkOS).
- `api/sync/[op].ts`: what the Mac calls (device token): `settings`, `manifest`, `notes`, `links`, `remove` keep the copy up to date; `pending`, `ack`, `contributions`, `resolve` are the contribution queue (the Mac asks what AI tools added, says how each ended, and the person's Retry, Put in Inbox and Dismiss come through `resolve`).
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

Nothing here changes your vault. Turning the copy off (and choosing to delete it) empties the database tables; the remote kill switch is `update config set enabled = false`
in the Supabase SQL editor, which makes every endpoint refuse, with the Mac off.

## Free-tier notes

Supabase Free pauses a project after about a week of low activity; the daily keepalive prevents it. Vercel Hobby is for personal, non-commercial use, takes request bodies
up to 4.5 MB (uploads are batched to under 1 MB) and runs functions up to 5 minutes. Check both vendors' current terms when setting up.
