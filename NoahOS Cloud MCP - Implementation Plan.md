# NoahOS Cloud MCP: read replica and contribution queue

**Status:** Complete. Built, reviewed, committed and in production (December 24, 2026): `https://notes.noahshrader.com/mcp` is served by Vercel and Supabase, the original ChatGPT connector reads and adds notes with the Mac off, and NoahOS applies the additions to the workspace when it runs. The Mac's own MCP server is off; its tunnel stays installed as the rollback. Claude was never tested (the person's organization does not allow custom connectors).
**Repository:** [noahshrader/noahos-app](https://github.com/noahshrader/noahos-app)
**Revision:** replaces the first draft, which proposed general two-way Markdown sync. That is dropped (see section 8).

## 1. Objective

Make NoahOS available to ChatGPT, Claude and other authorized MCP clients when the Mac is asleep, offline or off. They read the last synchronized copy of the notes in folders the person chose, and make the same contributions they can make today (create a note, append a section). Contributions reach the workspace the next time NoahOS runs on the Mac, and reach iPhone and iPad through iCloud as usual.

The iCloud workspace and its plain Markdown files stay the only source of truth. Supabase holds a disposable copy and a short queue of contributions not yet applied.

## 2. Architecture

    ChatGPT / Claude / other MCP clients
                   |  HTTPS, OAuth (WorkOS, unchanged)
            Vercel: one MCP function + a few sync endpoints
                   |
            Supabase Postgres (private, RLS on, no public access)
                   |  HTTPS, device token
            NoahOS on the Mac  <->  iCloud workspace  <->  iPhone / iPad

Two channels, each one-directional:

- **Read replica (Mac to cloud).** The Mac uploads the notes in scope: all folders by default once cloud sync is turned on, or the chosen ones (section 4). It is derived data: it can be deleted and rebuilt from the workspace at any time, so it carries no data-loss risk.
- **Contribution queue (cloud to Mac).** The cloud validates a contribution, renders the exact text to write, stores it, and answers the AI. The Mac later applies it with the existing safe writer and acknowledges it. Cloud to Mac traffic is only "create this file" or "append this section" (and the existing `on_duplicate: update`, section 5). A note the cloud holds is never written over a note on disk, so no merge engine, change cursor or base revisions are needed.

Everything else is unchanged: iOS keeps using iCloud, the Mac keeps writing the same files, and the Swift MCP stays in the code as a fallback.

### Cost

$0 per month: Vercel Hobby (personal, non-commercial) and one Supabase Free project. Nothing paid is added. The real workspace is 2,140 notes, 13.4 MB (largest 105 KB), about 3% of the 500 MB database. Storage stays bounded: the replica holds one version of each note, with no history, and applied contribution payloads are pruned after 30 days (the id, path and hash stay, so duplicates are still recognized).

Free-tier facts to re-verify at setup: Supabase pauses a Free project after about a week of low activity ([docs](https://supabase.com/docs/guides/platform/free-project-pausing)); Vercel Hobby allows 4.5 MB request bodies, 300 s functions and is non-commercial ([limits](https://vercel.com/docs/functions/limitations)). A daily Vercel cron that runs one trivial query keeps the project from pausing. A note that exceeds the body limit is skipped and reported; uploads are batched to about 1 MB.

## 3. Phase 0 findings

Verified against the current code (HEAD 31310ce); the baseline is 41 passing MCP tests (`swift test --filter MCPTests`).

- **Auth ports easily.** The server is only an OAuth resource server. WorkOS issues the tokens; the server checks the RS256 signature, issuer, audience, expiry and an allow list of subjects, and publishes `/.well-known/oauth-protected-resource` ([MCPAuth.swift](NoahOS/Core/MCP/MCPAuth.swift), [MCPJWT.swift](NoahOS/Core/MCP/MCPJWT.swift)). In TypeScript this is about 100 lines with `jose`. With the same public URL, the existing ChatGPT and Claude connectors keep working; cutover is a DNS change. WorkOS puts its client ID in the token audience, so a test deployment can use the same provider.
- **The JSON-RPC layer is stateless** ([MCPServer.swift](NoahOS/Core/MCP/MCPServer.swift), about 110 lines) and ports directly. No MCP SDK and no Next.js: one plain Vercel function matches the current responses exactly.
- **The tools run on the in-memory `WorkspaceIndex`, not only on files.** Search, backlinks, name resolution and folder counts come from the index. Cloud equivalents: search in Postgres (every word must match, case and accent insensitive); the Mac computes `linked_from` per note and uploads it; names resolve through normalized title and path key columns; folder counts come from the replica.
- **The ledger** becomes a `contributions` table with a unique `contribution_id`, which makes concurrent Vercel invocations safe. Rows are never deleted, so a note the person removed is not recreated. It is seeded once from the workspace ledger (5 entries today). `create_note` and `append_to_note` share one key space today and keep doing so.
- **Open editors are already protected**: the local MCP writes through `NoteWriter` and the editor session merges the disk change itself. The Mac applier uses the same path, so [TextMerge.swift](NoahOS/Core/TextMerge.swift) and [NoteFileSession.swift](NoahOS/Core/NoteFileSession.swift) are not touched.
- The Mac app already has the incoming-network entitlement; the "NO" in `MCP-PLAN.md` is stale and irrelevant to the hosted design.
- iCloud files that are evicted are not read by the index. The first sync skips and reports them; it never uploads an empty placeholder and never treats them as deleted.
- No blockers found.

## 4. Decisions

- Approved: replica plus contribution queue; general two-way sync is out.
- Cloud sync is **opt-in: off until the person turns it on** (December 24, 2026, revised). Once on, **all folders is the default**, with an option to choose specific folders instead. This mirrors the existing MCP settings (`readAll` / `readFolders`): a switch, plus a list used when the switch is off.
- Turning it on shows a confirmation first: how many notes and MB will be uploaded, which top-level folders that includes (Meetings, with its Granola transcripts, is named explicitly), and the choice to pick specific folders instead. Nothing is uploaded before the person confirms. With all folders, folders created later are included automatically.
- What is stored is **the cloud scope ∩ what the existing MCP permissions let an AI read** (the inbox and instructions folders always count as readable, as today). A note the AI could never read is never uploaded, and narrowing the MCP permissions later also narrows the cloud copy at the next sync. With the current MCP default ("Everything"), all folders means every note. Hidden folders and non-Markdown files (including `_attachments`) are never included.
- Contributions are applied only while NoahOS is running on the Mac. No launch at login for now.
- Everything stays within free tiers. Nothing paid is added without asking.
- The cloud answers MCP calls from the replica, filtered again by the existing MCP read/write permissions, which the Mac pushes with each sync. A write is accepted only into a folder that is writable and in the stored set. With all folders this always includes the inbox; with specific folders and no inbox among them, `create_note` says so and writes nothing, and Settings points this out with a one-tap fix.

## 5. Behavior

### Tool contract

Same seven tools, schemas and response shapes. The only deliberate additions are on write responses made while the Mac has not yet applied them: an extra `"sync": "pending"` field and a message saying the note appears in the workspace when the Mac next syncs. Timestamps are emitted in the Mac's time zone, which the Mac pushes with the settings.

### Reads

Served from the replica. A write the Mac has not applied yet is visible to reads at once: the cloud stores the rendered note (or appended text) in the replica row, marked with its `contribution_id`. While a row carries that marker, a Mac push never overwrites it; only the acknowledgement clears the marker.

### create_note, append_to_note

1. Validate as today (policy, size limits, properties, related links, `expected_version` against the replica's version).
2. Insert the contribution under its unique id. If the id exists, answer `duplicate` exactly as the Swift code does: `note_deleted` when the contribution was applied and its note is no longer in the replica, otherwise the plain duplicate message. The unique constraint, not an in-process lock, decides races.
3. Render the text with the same rules as `MCPToolbox.noteText` and `section`, choose the path, store the pending replica row, and answer.
4. A queue cap (200 pending) rejects further writes with a clear message, so the free tier cannot fill unnoticed.

### on_duplicate: update (preserved)

The cloud keeps, per contribution, the hash of what the AI wrote (`body_sha`, as in the ledger). On a repeat with `on_duplicate: update`:

- The cloud compares the replica's current body hash with `body_sha`. If they differ, the person has edited the note: answer `duplicate` with `edited_by_person`, write nothing.
- If they match, queue a `replace` operation carrying the expected file hash, update the pending replica row, and answer `updated` with `"sync": "pending"`.
- The Mac applies `replace` with `NoteWriter.save(expecting:)`, the same check the Swift code makes. If the file no longer matches (edited since the last push), the operation ends as `skipped_edited`, the note is left alone, and the next push restores the true text in the replica. The person's edit always wins; the AI is told on its next call (`edited_by_person`).
- `update` applies only to notes created through `create_note`, as today.

### Applying contributions on the Mac

The Mac asks for pending operations (on launch, wake, app activation, Sync Now, and every 5 minutes while the app is active), applies each in order, and acknowledges. Before writing it re-checks the **current** workspace permissions, so a policy change made while offline is honored. It consults the workspace ledger by contribution id first, so a crash between writing and acknowledging acknowledges as applied and never writes twice. It updates the workspace ledger as today.

Every operation ends in exactly one state, and none is dropped silently:

- `applied`: written; the acknowledgement carries the actual path (a name collision becomes "Title 2.md") and file hash, and the cloud corrects its row.
- `skipped_edited` / `skipped_duplicate`: nothing written, by design (the cases above, or the text is already in the note).
- `retry`: a transient failure (file changed while appending, iCloud file not yet downloaded, disk error). Retried with backoff up to 5 attempts.
- `failed`: attempts exhausted, or a permanent problem: target note gone, note not editable as text, folder no longer permitted or not inside the workspace. The full text stays in `contributions` with the reason.

Settings lists pending and failed contributions with the reason. Failed ones offer **Retry**, **Dismiss**, and, for new notes, **Put in Inbox** (the inbox is always writable). Nothing is deleted without that choice. A dismissed contribution keeps its id so a repeat is still a duplicate.

### Keeping the replica fresh and removing stale notes

- Incremental: when the index changes, the Mac debounces and uploads the notes that changed in the selected folders and sends explicit removals for notes that left the index. Moves and renames are a removal plus an upload.
- Full reconcile on launch, wake, workspace open, Sync Now and once a day: the Mac sends a manifest (path and hash) of the selection. The cloud answers which paths it needs, then deletes replica rows in the selection that are not in the manifest. Rows with a pending marker are never deleted by this.
- A removal is trusted only from a completed scan. A scan that is partial, interrupted, or running while the workspace is offline sends no removals. Evicted iCloud notes keep their existing replica row.
- Mass-removal guard: if one reconcile would remove more than 25% of the replica (and more than 20 notes), the cloud refuses it and Settings shows "Many notes would be removed from the cloud copy. Confirm?" Sync Now then confirms.
- Switching from all folders to specific folders, removing a folder from the selection, or narrowing the MCP read permissions purges what falls out of scope as soon as the cloud receives the change. Turning cloud sync off asks whether to also delete the cloud copy (default: yes, delete), and the kill switch can do the same from the dashboard.
- The cloud denies reads of out-of-scope notes immediately on receiving the change. A scope change made on the Mac while it is offline cannot reach the server until it is online (Settings states this).
- Notes in the replica whose paths violate the policy are not served, whatever is stored.

## 6. Security

- Only Vercel talks to Supabase, with the service-role key held in Vercel environment variables. RLS is on with no policies, so the public anon key reads nothing.
- The Mac authenticates to the sync endpoints with a random device token stored in the Keychain (same pattern as the Granola credential store); Supabase stores only its hash. This is separate from MCP client OAuth.
- MCP requests: validated JWT (issuer, audience, expiry, signature, subject allow list), scope enforced, path rules from `MCPPolicy` ported and tested for traversal and hidden paths, on every read and write path including backlinks and recent contributions.
- Remote kill switch: an `enabled` flag in the config row, editable in the Supabase dashboard, makes the MCP endpoint and sync endpoints refuse everything while the Mac is offline. Allowed subjects live in the same row (pushed by the Mac) and can also be edited there.
- No note bodies, queries or tokens in logs.
- Development uses invented notes only. No real note is uploaded until cutover is approved.

## 7. Data model (Supabase)

- `config` (one row): `enabled`, policy (the MCP read/write settings, inbox and instructions folders, provider issuer/audience/allowed subjects/scope), the cloud scope (all, or `cloud_folders`), default instructions text, time zone, device token hash, last full reconcile time.
- `notes`: `path` (key), `sha`, `title`, normalized title and path keys, `folder`, `modified`, `created`, `body`, `linked_from`, `pending_contribution_id`.
- `contributions`: `contribution_id` (key), tool, source, connection, `status`, `op` (rendered text or section, target path, expected hash), `path`, `body_sha`, attempts, last error, timestamps.

## 8. What was dropped from the first draft, and why

Three-way merge and editor-session reuse, a change cursor, base revisions, rename and delete propagation to the workspace, sync-loop avoidance, compare-and-swap on cloud notes, and per-note conflict surfacing. They exist to reconcile edits to the same note on two sides. AI tools cannot edit, rename or delete, so the cloud never changes an existing note's bytes, and the replica is overwritten from the Mac. If a direct cloud editor or iOS-to-cloud sync is ever added, they would return then.

## 9. Mac changes

- [MCPSettings.swift](NoahOS/Core/MCP/MCPSettings.swift): `cloudAll` (default true, used once cloud sync is on) and `cloudFolders` (used when `cloudAll` is off), both workspace-level, with `cloudFolders` following folder moves like the other folder settings. Older settings files decode with sync off. The on/off switch is per Mac and defaults to off.
- New `NoahOS/Core/Cloud/`: upload batches, manifest diff, applier and a protocol for the HTTP client (so it is unit-tested with a fake server). Foundation only.
- [MCPTools.swift](NoahOS/Core/MCP/MCPTools.swift): the write code for create and append is extracted so the local MCP tools and the applier share it.
- A Cloud section in the existing Settings screen: on/off (off by default, with the confirmation described in section 4), all folders or specific folders, connection status, last sync, pending and failed contributions, Sync Now, and the "can't reach the server while offline" caveat. No other settings redesign.
- A hook where the index changes in [WorkspaceCore.swift](NoahOS/Shared/WorkspaceCore.swift) and a wake and activation trigger.
- Device token in the Keychain.
- iOS unchanged. The TypeScript lives in a new top-level `cloud/` folder outside the Xcode project and Swift package.

## 10. Phases

**Phase 1: hosted read-only MCP.** Create the free Supabase project and Vercel project (private, on a `vercel.app` address, not the real domain). Schema, one MCP function with auth and the five read tools, the cloud on/off switch with its confirmation and the all-or-specific-folders choice in Settings, manifest and batch upload, stale-note removal. Invented scratch workspace only. Parity: record Swift tool requests and responses on the scratch workspace and replay them against the TypeScript. Prove a remote client reads synced content with the Mac off.

**Phase 1 status (December 24, 2026): built, deployed to staging and verified except for a real AI client's read with the Mac off.**

- Deployed: Vercel project `noahos-cloud` (Hobby, region iad1, next to the Supabase database in us-east-1) at https://noahos-cloud.vercel.app, with `DATABASE_URL` and `CRON_SECRET` as sensitive variables; Supabase schema applied with row security on for all three tables; the Mac is paired (device token kept outside the repo). The real domain, the Cloudflare tunnel and the real workspace are untouched, and the cloud copy is off in the app by default.
- Done: `cloud/` (schema, MCP function with sign-in, five read tools, sync endpoints, keepalive, setup scripts, README); on the Mac, `Core/Cloud` (scope, manifest and upload engine, transport), the `CloudModel`, the Keychain token store and the Settings section ("Cloud copy": off by default, a confirmation that shows what would be copied, all folders or chosen folders, Sync Now, removal confirmation). The Release build is installed in /Applications (restart NoahOS to get it).
- Verified: 21 cloud tests on an in-process Postgres, including a parity check that replays about 60 recorded calls from the Swift MCP tools (two permission scenarios, a third for chosen folders) and gets the same answers; the Swift end-to-end test of the Mac engine (first copy, unchanged, edit, links-only change, folder narrowing, held-back removals, an iCloud stub kept, turning off) against the real cloud handlers locally and then against the live deployment; the full Swift suite (794 tests); Mac Debug and Release builds and the iOS build. The live run found one real bug the local database could not show (the Postgres driver encodes JSON parameters twice unless they are cast through text); fixed, and every JSON parameter now goes through `::text::jsonb`.
- Live smoke test: `cloud/scripts/smoke.ts` (`npm run smoke`) runs the sync endpoints and the tools' SQL through the real driver against the deployment, touches only `Smoke/` notes, cleans up even if it crashes, and fails on the double-encoding bug when that is put back. Run it after every deployment.
- Review (December 24, 2026), fixed and tested: the public Supabase roles kept full table grants, including TRUNCATE, which row security does not cover (revoked by migration 0002; a test reproduces Supabase's default grants and fails without it; the smoke test checks the publishable key reads and writes nothing); an unexpected server error could have logged a database message quoting a note (now a plain 500, logged by kind only); recent contributions were not filtered by permissions (now they are); in the Mac model, a sync that ended after "turn off and delete" left it stuck as syncing, and a confirmation or a deletion asked for during a sync was lost (all three fixed). No change to the architecture.
- Verified after the review (December 24, 2026): the live Swift test passes against the deployed staging cloud (it empties the staging database, so the invented Demo notes and settings are put back afterwards with the seed script, and the smoke test runs again); the Mac model's behavior is checked in the real app by `-devCloud` (Debug builds), which drives `CloudModel` against a fake cloud that can be held, can fail, or can ask for a confirmation: a copy turned off and deleted during a sync, a confirmation given during one, a failing cloud, and an off copy sending nothing. It never touches the Keychain or the person's settings, and fails when the three fixes are taken out. The Settings window's buttons call exactly these methods; their layout was not clicked through.
- Staging data: five invented notes ("Demo") and the real sign-in provider settings (WorkOS issuer, client ID, the allowed person) are loaded for the read test. The Mac's next sync replaces the settings, and removes the demo notes.
- Not yet verified: a ChatGPT or Claude connector reading the invented notes through https://noahos-cloud.vercel.app/mcp with the Mac off (needs the person's sign-in).
- Deviations from the plan as written: the sync protocol is manifest-based (every run starts from what the Mac holds, so there are no incremental delete events to lose); search folds text on the server when a note is stored, so matching needs no Postgres extension; in this read-only phase `get_context` reports `can_contribute: false` and no writable folders, and only the read tools are listed; `get_context` and `list_notes` list the top-level folders of the notes that were copied, not empty folders.
- Left for later phases as planned: contributions (Phase 2), the real workspace and the DNS cutover (Phase 3). The existing Mac MCP and tunnel are untouched.

**Phase 2: contributions.** `create_note` and `append_to_note` with the unique-id queue, pending overlay, `on_duplicate: update`, Mac applier, all states in section 5, Settings list of pending and failed. Test offline and reconnect, crash between write and acknowledgement, concurrent identical calls, a deleted contribution, a policy change while offline, and a folder removed from the selection or a switch from all folders to specific ones.

**Phase 2 status (December 24, 2026): built, deployed to staging, verified end to end with ChatGPT, reviewed, and committed.**

- Cloud (`cloud/`): `create_note` and `append_to_note` (`src/contributions.ts`) with the Swift tools' checks, messages and rendered text; the queue (`src/queue.ts`: `pending`, `ack`, `contributions`, `resolve` on the sync endpoint); migration 0003 (`retry_after`, queue index). A contribution is one row keyed by `contribution_id` (the unique key decides concurrent identical calls); the rendered text is stored in `op`; the copy shows it at once as a marked row that no Mac upload overwrites or removes until the acknowledgement; every state ends visibly (`applied`, `skipped_edited`, `skipped_duplicate`, `retry` with 1, 5, 15, 60 minute backoff and a 5-try limit, `failed` with the text kept, `dismissed` with the id kept). The queue holds 200 at most. The daily keepalive drops the text of long-applied contributions after 30 days.
- Mac: `Core/Cloud/CloudContributions.swift` (`CloudContributionApplier`): applies `create` (never over a file; "Name 2" on a collision), `append` (only if the note is as read, when the AI said so) and `replace` (only if the person has not edited the text) through `WorkspaceOperations`, `NoteWriter` and the workspace ledger, re-checks the workspace's permissions as they are now, consults the ledger first so a crash between writing and acknowledging writes nothing twice, and acknowledges each. `CloudModel` applies what is waiting at the start of every run (launch, workspace open, wake, activation, Sync Now) and every 5 minutes while the app is active (a light call), then reads the workspace again so the new notes are shown and copied. Settings lists what is waiting or ended without being applied, with the reason, and Retry, Put in Inbox and Dismiss; with chosen folders that leave out the inbox it says AI tools cannot add notes and offers "Include the Inbox".
- Verified: 54 cloud tests (27 for the contribution tools and queue, including concurrent identical calls, the queue limit, backoff, failure, each choice, `on_duplicate: update` before and after the Mac applied it, `edited_by_person`, a write that was under way when the text changed, pruning); write parity with Swift (`golden/writes.json`: about 90 recorded calls over three permission scenarios, each answer equal to the Swift answer and each note byte for byte as the Swift tool wrote it); 12 Swift tests for the applier (every outcome, a lost acknowledgement, a permission change while the Mac was off, an iCloud stub, a property-only edit) and a Swift end-to-end test against the local server (an AI adds a note and a section with the Mac off and reads the note back, the Mac applies both, the next sync finds nothing to upload because the copy already agrees, and a repeat is a duplicate); the real app's `-devCloud` check drives `CloudModel` through applying, the list, each choice, a failing cloud and the inbox warning; the full Swift suite (810) and the live smoke test, which now also runs the contribution paths through the real Postgres driver.
- Deviations from the plan as written: the Mac applier writes through the same primitives as the Swift MCP tools but does not share code with `MCPToolbox` (extracting it would have touched the tools in use; the rendered text is proven equal by the parity test instead). A replacement is checked on the Mac against the text under the properties, as the Swift tool does, rather than against a file hash, so an edit between the cloud's check and the Mac's write is still caught, and a person's edit of only the properties does not stop it. The Mac tells the cloud whether the copy holds every note of the workspace (`namesComplete`): only then does the cloud write `[[Name]]` for a name that is a note's alone, otherwise it writes the path, which is always right (the Swift tool knows every name; the copy may not). A note an AI adds shows in the `linked_from` of the notes it relates to at once; links written in the AI's own text show on the next upload. A hash is not compared for `append_to_note` unless the AI gave `expected_version`; when it did and the note changed before the Mac applied it, the section is not added and Settings offers Retry.
- End-to-end test with a real client (December 24, 2026), on a disposable workspace (two invented notes; the real workspace never opened) synced to staging by a Debug build launched with `-devCloudLive` (an isolated defaults suite, the device token from the environment, and the Mac's own MCP listener forced off so the person's tunnel could not serve the scratch workspace): with NoahOS closed, ChatGPT, through the staging connector, created a note in the inbox and appended a section to an existing note, read both back at once through `read_note` and search, and a repeat of the same `contribution_id` was answered `duplicate`; nothing reached the workspace while the app was closed. Reopening the app applied both exactly once (one file, one section), both contributions became `applied`, the marks on the copy were cleared, and the copy's hashes were already those of the files the Mac wrote, so nothing was uploaded again; a second relaunch changed nothing. (A repeat after the Mac has applied a contribution is covered by the Swift end-to-end test against the local server.)
- Review (December 24, 2026), fixed and tested: (1) after applying a contribution, the same run compared the copy with the index from before the new note existed, so the cloud took the note it had just shown out of the copy until the next run (the workspace is now read again before the comparison, also after a run cut short; `-devCloud` checks the new note is in that run's manifest, and fails without the fix); (2) a crash after a new note was written but before its ledger entry made it a second time as "Name 2" (the applier now recognizes the note holding exactly the rendered text; a Swift test); (3) when the Mac had to make a new note under another name (a note of that name had arrived from another device), a section an AI added to it would have gone to the other device's note (the Mac redirects it within a run and the cloud rewrites waiting additions on the acknowledgement; a Swift and a cloud test); (4) `on_duplicate: update` of a waiting note moved it behind sections added to it, so they could fail as "no longer there", and moved the time the Mac's ledger check relies on, so after a crash between writing the note and acknowledging it the update was dropped as `skipped_duplicate` (its place and time are now kept, so the Mac recognizes its own write and the cloud queues the update as a replacement; a cloud test); (5) additions and replacements now also refuse a path a symbolic link would lead out of the workspace, as new notes already did (a Swift test). Each new test fails with its fix taken out. The live smoke test now puts its notes in a folder the deployment's copy holds (it failed, not the code, once staging held only chosen folders).
- Verified after the review: 56 cloud tests, 15 Swift applier tests, the full Swift suite (813), the Swift end-to-end test against the local server, the real app's `-devCloud` check, the live smoke test against the redeployed staging cloud (all checks pass, staging left as it was), the Mac Debug and Release builds (Release installed) and the iOS build.
- Known and accepted: the same `contribution_id` sent at the same moment through the Mac's own MCP and through the cloud could both be written (the ledger check and write are not atomic across the two). This needs one id used by two clients at once, and would leave two notes, never a lost one.
- Left for Phase 3: the workspace ledger is not yet seeded into the cloud (a `contribution_id` the Mac's own MCP accepted before is only known to the Mac, which skips it as a duplicate when the cloud offers it), the DNS cutover, and Claude as a second client. Staging now holds the disposable workspace's two notes, the test note and the test settings (inbox and `Areas` only), not the Demo notes.

**Phase 3: hardening and cutover.** Keepalive cron, kill switch, size and queue limits, log review, ChatGPT and Claude against the staging address, Mac-off test, iCloud propagation to the phone. Document setup, rollback and data export. Only after approval: select real folders, seed the ledger, and move `notes.noahshrader.com` from the Cloudflare tunnel to Vercel (rollback is switching the DNS record back). After cutover the Mac listener is off by default and stays as a fallback.

**Phase 3 status (December 24, 2026): hardening built, reviewed and committed; staging is tested and emptied of test data. Uploading the real workspace and the DNS cutover wait for the person.**

- Built: the Mac tells the cloud its workspace ledger once per session (ids, tool, note path, hash of the AI's text, AI name, time; never text), every entry including notes outside the copied folders and notes since deleted, so an id used through the Mac's own MCP is a duplicate in the cloud too and an old contribution can never make a deleted note again; `on_duplicate: update` still works on notes the Mac's MCP made (`ledger` sync operation, entries validated, 500 at a time, rows already there never changed; the workspace's ledger is only read; a cloud that does not know the operation is tolerated). A storage limit of 120 MB of note text (`CLOUD_MAX_BYTES`): past it a note is refused with a reason, never cut. `scripts/export.ts`. The token's client identifier in the per-call log line. README: limits, logs, kill switch, export, what the ledger sends, clients, cutover and rollback.
- End-to-end on staging: ChatGPT tested Phase 2 in full (earlier); a second run, prompted as "Claude" but made through ChatGPT (the log shows the client `https://chatgpt.com/oauth/client.json`, which is why its contributions say `connection: "ChatGPT"`), queued exactly two contributions, both applied exactly once by the scratch-workspace app; two deleted-note ids seeded through the ledger answered `duplicate` with `note_deleted: true` and nothing was queued or made; an addition to a deleted note is refused as "There is no note … that you may read" before the id is looked at, as the Mac's own tool does.
- Claude: not verified. The organization the person's Claude account belongs to does not allow custom connectors. Not a blocker: the server uses the same MCP and sign-in either client uses, and the label rule recognizes Claude's client identifier as the Mac's server does.
- Final review (December 24, 2026), fixed and tested: (1) turning the copy off and deleting it still sent the ledger on its emptying run (now nothing at all is sent when nothing is to be copied; a Swift test); (2) notes the cloud refused for the storage limit were not shown anywhere, and were sent again at every sync (Settings now says how many were not copied and why; the Mac does not resend one unchanged until the copy has shrunk; a Swift test); (3) ledger entries now need a path of at most 1024 characters. The README now says exactly what deleting the copy removes (every note) and keeps (contribution ids and paths, waiting text, applied text for 30 days). Each new Swift test fails with its fix taken out. Checked without change: the device token, the kill switch, the public database roles, that no secret is in the repository or its history, that the Vercel project has no `PUBLIC_URL` override (which would break the cutover), and that the cloud accepts the address the Mac pushes as its own as the token's audience, so existing connections keep working after the DNS move.
- Verified: 63 cloud tests, the full Swift suite (818), the Swift end-to-end tests against the local server, the real app's `-devCloud` check, the live smoke test on the redeployed staging cloud, Mac Release (installed) and iOS builds.
- Staging now: no notes, no contributions; the device token and the settings pushed by the scratch workspace are kept until the Mac's first real sync replaces the settings.
- Waiting for the person: resetting the Supabase password (it was shared in a chat) and pairing the Mac again for production, uploading the real workspace, and the cutover (checklist in the session report, steps in `cloud/README.md`).

**Production rollout (December 24, 2026): done.**

- Before: a copy of the workspace and its ledger was made (`~/NoahOS-backups/`, byte-identical to the workspace, 4,449 files); a new device token was made and the old one revoked (the token lives in the Mac's Keychain only). The Supabase password shared in the session was not rotated, by the person's decision.
- Upload: Cloud copy was turned on in NoahOS with all folders (2,142 notes, 13.4 MB, 11% of the storage limit; nothing refused, nothing too large); the five earlier contributions from the Mac's own MCP reached the cloud through the ledger; a ChatGPT read and write against the staging address passed and the note arrived in the real Inbox.
- Cutover: `notes.noahshrader.com` was added to the Vercel project, and its Cloudflare record changed from the tunnel (proxied) to `cname.vercel-dns.com`, DNS only. The certificate was issued in about two minutes; the public checks pass on the real domain; the sign-in metadata names the production address and the WorkOS provider, so the existing connector needed no change. The person tested read and write with the Mac off, and the test note reached the real workspace.
- Cleanup: the Mac's own MCP server was turned off (`mcp.enabled` false; the running app stops listening at its next start) and the tunnel kept; both ChatGPT test notes were deleted from the workspace, and the cloud copy dropped them at its next copy (2,142 notes in both); their contribution records and ledger entries were kept, and replaying either id answers `duplicate` (note removed) without writing; every development fixture was removed from the database earlier (no `Smoke`, `phase2-e2e`, `claude-e2e` or `claude-ledger` rows; no disposable workspace); the repository, its history and the staged diffs hold no password, token, key, project reference, tunnel id or note text; the temporary Cloudflare token was never made. The remaining seven contributions in production are the five real ones from the Mac's own MCP and the two test ids kept for duplicate protection; none is pending.
- Left as they are: the Supabase password (unrotated, by decision), Claude (untested), the Mac's own server and tunnel (off and idle; the rollback in `cloud/README.md` brings them back in minutes), the person removing the temporary ChatGPT connectors.

Report results and genuine blockers at the end of each phase.

## 11. Acceptance tests

- Remote MCP lists, searches and reads a synced note with the Mac shut down.
- A note created through the cloud while the Mac is off is readable and searchable at once, appears once in the intended folder when NoahOS runs, and a repeat of the same id adds nothing.
- Concurrent identical requests produce one contribution. A crash after writing and before acknowledging produces no second note.
- `on_duplicate: update` replaces the AI's own text when the note is unedited, and is refused (`edited_by_person`) when the person edited it, including an edit that lands between the cloud's check and the Mac's write.
- A contribution that cannot be applied ends in a visible `failed` state with its text kept; Retry, Dismiss and Put in Inbox work; nothing is lost or silently dropped.
- A note deleted or moved on the Mac leaves the replica after the next completed reconcile; a partial or interrupted scan, an evicted iCloud file and the mass-removal guard remove nothing wrongly.
- Cloud sync is off on a fresh install and uploads nothing until the confirmation. Once on, all folders is the default and includes folders created later; specific folders uploads only those; a note the MCP permissions would not let an AI read is never uploaded.
- Removing a folder from the selection, switching to specific folders, or narrowing MCP permissions denies it and clears its replica rows once the server receives the change.
- Unauthorized subjects, missing, invalid or expired tokens, read-only clients, unselected folders, hidden paths and traversal are refused; the kill switch stops everything with the Mac offline.
- No credentials or note content in logs, public database access or the app bundle.
- Offline editing, iCloud, Markdown interoperability and the existing 41 MCP tests and the rest of the suite are unaffected; cloud sync can be turned off without touching any local file.

## 12. Out of scope

General two-way sync, proprietary formats, workspace migration, a web editor, multi-user use, iOS-to-Supabase sync, attachments and images, AI model changes, launch at login, paid infrastructure, unrelated refactors. No change to the real workspace, permissions, DNS, live connections or cloud configuration until explicitly approved.

## 13. Effort

About 3 focused days: roughly 1 to 1.5 for the cloud side, 1 to 1.5 for the Mac side, 1 for parity tests, hardening and cutover. An estimate, not a guarantee. The main risks are exact text parity between Swift and TypeScript and the apply and failure states, which is why they are tested against recorded Swift output.

## 14. Instructions for the implementing session

Work through Phases 1 to 3 in order on a disposable test workspace, only after approval. Reuse the existing writer, hashes, permissions and MCP tests. Preserve the seven-tool contract and contribution behavior. Prefer a small, reliable solution. Never overwrite or delete a note, and do not replace the Mac MCP or the iCloud workflow until the acceptance tests pass. No unrelated features, no web app, no paid services. Keep this plan updated with decisions and verified deviations.
