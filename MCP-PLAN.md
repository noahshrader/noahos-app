# NoahOS MCP integration: findings, recommendation and plan

Status: proposal. Nothing is implemented. Written 2026-12-19.

## Goal

Make NoahOS the place where knowledge, intentions, learnings and progress accumulate, whichever AI platform is used. External providers (ChatGPT, Claude and others) should be able to read relevant context from NoahOS and contribute information back, over MCP, without NoahOS building its own AI engine, scheduler, agent layer or chat.

The first use case is Goals and the Planner: a provider reads the active goals, interprets conversations and meetings in that light, and contributes observations, progress, learnings, decisions, obstacles and next steps. This is an initial use case, not a constraint on the architecture.

## What the codebase gives us

- **Storage:** the workspace is a plain iCloud folder of Markdown files. There is no database and no server. Core already has what an MCP server needs:
  - `WorkspaceIndex`: a Sendable in-memory index, readable off the main thread.
  - `NoteSearch`: full-text search.
  - `NoteWriter`: hash-checked, coordinated writes that never overwrite bytes they have not seen.
  - `WorkspaceOperations.createNote`: never replaces a file.
  - `NoteProperties`: reads and writes front matter, which is where source attribution can go.
- **Goals:** `GoalsContent.make(index:state:)` already assembles the goals check, the ranked plan areas and the habits. A tool can return that directly.
- **Sync:** iCloud carries the workspace. A note the Mac writes appears on the phone with no new sync code.
- **Constraints:**
  - The Mac app is sandboxed with `ENABLE_INCOMING_NETWORK_CONNECTIONS = NO`, so hosting a server needs an entitlement change.
  - iOS cannot run a server in the background.
  - `GranolaMCPClient` is the only MCP code in the repo, and it is a client. The server side is new code.

## What the providers support

From the official docs where they could be read.

### Claude (claude.ai, Desktop, mobile, Cowork, Claude Code)

- Remote Streamable HTTP servers only for the hosted apps. Claude connects from Anthropic's cloud, so the server must be reachable on public port 443.
- Auth: OAuth (DCR or CIMD), a static bearer header, or none. The OAuth callback is `https://claude.ai/api/mcp/auth_callback`. Claude's OAuth client differs from the MCP spec in several places (needs a `401` to start sign-in, uses only the first entry of `authorization_servers`, requires PKCE S256, `/token` must accept form-encoded bodies).
- A tool result is capped at about 150,000 characters, and a call times out at 240 seconds.
- Tools need `readOnlyHint` or `destructiveHint`, which affect confirmation prompts.
- Prompts and resources are supported. Resource subscriptions and sampling are not.
- Custom connectors are available on Free (one connector), Pro, Max, Team and Enterprise.
- Anthropic's own MCP tunnels are Enterprise only.

### ChatGPT

- A server is added under Plugins, then Add custom MCP server. SSE and streaming HTTP are supported.
- Auth is OAuth or none. OAuth can use CIMD or DCR. The docs describe no static API-key header.
- Write tools ask for confirmation by default. `readOnlyHint` is respected, and tools without it count as writes.
- The docs say to use ChatGPT on the web and do not mention the mobile apps.
- The docs name no eligible plans.
- There is a "Secure MCP Tunnel" option that has not been looked into.

### Local clients

Claude Code and Claude Desktop can use `localhost` directly, with no tunnel and no OAuth.

### Not verified

- Whether claude.ai connectors can be added or used from the Claude phone apps. Third-party sources disagree.
- Whether scheduled tasks in either product can call custom connectors. The periodic-review idea depends on this.
- Whether Tailscale Funnel works with these connectors.
- Whether the user's ChatGPT plan can add a custom server.

## Options considered

1. **Mac app hosts the server, behind a Cloudflare named tunnel (recommended).**
   - Reuses Core directly. No second copy of the data, and the workspace stays the source of truth.
   - iPhone and iPad receive contributions through iCloud.
   - Cost: the Mac must be awake and the app running.
2. **Cloud-hosted server (for example a Cloudflare Worker) with its own store.**
   - Always on, but needs a second copy of the notes, a sync path and a service to maintain. It goes against "no server, files are the truth".
3. **Local-only (stdio or `.mcpb`).**
   - Quick, but cannot reach ChatGPT, claude.ai or phones.

Start with option 1. If the sleeping Mac turns out to hurt, add a small cloud inbox later: providers write contributions there and the Mac drains them into the workspace. Do not build that until it is needed.

## Architecture (option 1)

### Where the code goes

- **Core (Foundation only, unit-tested):**
  - The MCP JSON-RPC layer: `initialize`, `tools/list`, `tools/call`, prompts and resources.
  - The tool implementations, working on an index snapshot plus the workspace root.
  - The contribution builder.
  - The instructions loader.
  - The OAuth logic as pure code.
- **Mac target:**
  - A loopback listener on Network.framework, with no third-party dependency. Streamable HTTP can answer plain JSON, so no SSE is needed.
  - Tokens in the Keychain.
  - A Settings pane called "Connections".
  - A supervised `cloudflared` process.
- **iOS:** no server. The phone consumes contributions through the workspace.

### Tools

Small and generic, nothing tied to goals.

- `get_instructions(topic?)`
- `get_context`: today's date, the folder map, and the goals and plan areas
- `search_notes`
- `list_notes`
- `read_note`
- `create_note`
- `append_to_note`

### Safety rules

- There are no delete, move, rename or overwrite tools. Contributions only create notes or append a dated, attributed section, so user-authored text is never rewritten.
- Every write goes through `NoteWriter`. A stale hash is refused and the model is told to retry.
- Related items are written as `[[wiki links]]`, validated against the index. The existing backlink index picks them up.
- `create_note` warns about similar existing titles to limit duplicates.

### Attribution

Front matter on every contribution gives the source, the time and the kind: observation, recommendation, decision, fact, learning, obstacle or next step. For goals there is a `goal:` field linking the plan area. The app already renders these as the properties box.

### Shared instructions

- A note in the workspace, `NoahOS/Instructions.md`, holds the general principles:
  - understand existing context before contributing
  - prefer meaningful information over exhaustive capture
  - avoid duplication
  - connect related information
  - preserve source attribution
  - distinguish observations, recommendations and established facts
  - respect user-authored content
- It is editable in the app and syncs over iCloud.
- Workflow notes such as `NoahOS/Instructions/Goals review.md` are fetched by `get_instructions("goals-review")`. New workflows are new notes, with no architectural change.
- They are delivered by three routes, because providers differ on which they honor:
  - the `initialize` instructions field
  - an MCP prompt
  - a tool whose description tells the model to call it first
- A one-line "call get_instructions first" can also be pasted into each provider's custom instructions.

### Authentication and permissions

- Loopback-only mode with no auth, for local clients.
- For remote use, a static bearer token covers Claude.
- A minimal single-user OAuth server covers ChatGPT: RFC 9728 and 8414 metadata, DCR, PKCE S256 and rotating refresh tokens.
- Approval is a native prompt in the Mac app ("ChatGPT wants to connect. Allow?"). Connections can be revoked in Settings, and every tool call is logged there.
- Scopes are read and contribute, and a folder denylist keeps private areas out.

### Risks

- Hand-rolled OAuth is the riskiest part. Keep it single-user and well tested.
- Note text, including Granola transcripts, goes to the provider and could carry prompt injection. The no-delete, append-only tools limit the damage.
- The tunnel needs a stable hostname. Cloudflare's free quick tunnels change URL on every restart, which breaks the connector. A named tunnel needs a domain.

## Implementation plan

0. **Spikes (about 1 to 2 days), with a go/no-go gate.**
   - Confirm a loopback listener works in the sandbox with the incoming entitlement.
   - Confirm `cloudflared` can run as a bundled child process under the sandbox.
   - Confirm Claude and ChatGPT accept our metadata.
1. **Local read-only server.** The read tools and instructions, tested with Claude Code on `localhost`.
2. **Writes.** `create_note` and `append_to_note`, attribution, link validation and tests.
3. **Remote.** The tunnel and bearer token for claude.ai, then OAuth for ChatGPT, then the Connections pane.
4. **Goals surface.** A "From your AI tools" section on Home, grouped by plan area, so contributions show up beside the goals. Read-only, using the index.

After phase 3, use it for a couple of weeks and decide what to build next from what is seen.

## Open questions

1. Is "the Mac must be awake" acceptable for now?
2. Is there a domain available for a stable tunnel hostname (about $10 a year)?
3. Which ChatGPT and Claude plans are in use, and are the phone apps needed? ChatGPT's docs read as web-only.
4. Is "everything except a denylist" the right exposure for the workspace?
5. Should contributions go in one inbox folder such as `Inbox/AI`, or next to the notes they relate to?

## Sources

- [OpenAI: Add custom MCP server](https://developers.openai.com/api/docs/guides/developer-mode)
- [Claude: Build an MCP server for Claude](https://claude.com/docs/connectors/building)
- [Claude: MCP tunnels](https://platform.claude.com/docs/en/agents-and-tools/mcp-tunnels/overview)
- [MCP authorization spec](https://modelcontextprotocol.io/specification/latest/basic/authorization)

## Update 2026-12-19: decisions and spike results

### Decisions (from the review of this plan)

- MCP stays a general layer. Goals are a configuration of it (a "context note" that `get_context` hands over), not a feature of it. Home and Goals UI changes wait until real contributions have been seen.
- Mac-hosted, with iCloud carrying the result to the phone.
- Folders are opt-in: nothing is readable or writable until the person chooses a folder. Unsolicited contributions go to a configurable inbox. A note outside the inbox is written only in a folder the person allowed, and a tool is told to do it only when asked.
- Repeated contributions are recognised (a ledger keyed by `contribution_id`, or by a hash of the text), so scheduled workflows can run again safely.
- Instructions are ordinary notes in the workspace (`General` plus one note per workflow), edited in the app and read fresh at every call.

### Authentication: existing options evaluated

- **A static bearer token** (built). Claude supports it as a "static header" credential and so do local clients such as Claude Code. ChatGPT's custom MCP docs list OAuth, no authentication, or both, and mention no static header.
- **WorkOS AuthKit** (candidate for ChatGPT). Our server would only validate JWTs (JWKS, issuer, audience) and publish `/.well-known/oauth-protected-resource`. It supports CIMD and DCR and documents ChatGPT's stable client IDs. It is free to 1M monthly users. Open: whether sign-up can be limited to one person, and a standard claude.ai connector is not documented. Validating an RS256 JWT in Swift needs the Security framework (about 80 lines).
- **Cloudflare Access.** Documented for fronting an MCP server, but it does not say which clients it works with (DCR, CIMD, ChatGPT, claude.ai), and Managed OAuth looks new. Not chosen.
- **OpenAI's Secure MCP Tunnel.** It carries OAuth discovery through the tunnel, but needs an OpenAI Platform organization, an API key and OpenAI's `tunnel-client` (macOS build unconfirmed).
- **Writing our own OAuth server.** Rejected for now. The router takes the authenticator as one closure, so a JWT validator can be added without touching the rest.

### ChatGPT: what is known, and what only the account owner can check

- OpenAI's help article says custom MCP servers and full MCP support are available for ChatGPT Business and Enterprise/Edu on the web, and names no other plan. A third-party source says Plus and Pro can connect with read-only tools, which the official pages do not confirm.
- Mobile: the help article says custom servers cannot be added on mobile. Whether a server added on the web can be used there is not stated.
- **To check (only the account owner can):** open chatgpt.com/plugins, the plus button, and see whether "Add custom MCP server" is offered, and whether write tools are allowed. Everything about ChatGPT depends on this.

### Spike results

- **Sandbox listener: works.** The sandboxed Mac app, with `network.server` on, serves HTTP on `127.0.0.1` (Debug build, scratch workspace in the app's container).
- **End to end against the real app with curl: works.** Token required (401 without one), a browser `Origin` refused (403), `initialize` carries the instructions, tools are listed by scope, search and read honour the folder permissions (a note outside them is "not found"), `create_note` writes a note with attribution properties and a link to the note it relates to, the same call again is a `duplicate`, and a read-only connection cannot write.
- **Public tunnel: works.** A temporary Cloudflare quick tunnel (`cloudflared` 2026.12.2, its SHA-256 checked against Cloudflare's release notes and its signature against Cloudflare's Developer ID) to a debug instance on a scratch workspace, with fresh random tokens: no token, a wrong token, an old token and a token in the URL were all 401; a browser `Origin` 403; a valid token completed `initialize`, `tools/list`, search, a refused read outside the permitted folders, `create_note`, the same call again as `duplicate`, a refused write from a read-only token, and a 90 KB body (also sent chunked). Tunnel and instance were stopped afterwards (the address then answered 530). Still unproven: that claude.ai or ChatGPT can use the server.
- **Not done:** the tunnel is not supervised by the app (a quick tunnel's address changes every time, so a named tunnel on a domain is needed for anything lasting), there is no OAuth, and nothing has been tried with a real provider.

### Update 2026-12-20: ChatGPT eligibility confirmed, token validation built

- **ChatGPT eligibility: confirmed.** The owner's account offers Plugins, Add, "Add custom MCP server".
- **Built:** the server now accepts a sign-in provider's tokens as well as its own static tokens. It is generic (any provider that publishes its keys: WorkOS AuthKit, Auth0, others), so the choice of provider stays open. Only RS256 is accepted, with issuer, audience, expiry and subject checked, and a person must be on the owner's allow list (the first sign-in is refused and offered in Settings with an Allow button), so a provider that lets anyone sign up cannot let anyone in. Tested against a real RSA key and a fake provider: wrong issuer, audience, expiry, forged signature, `alg: none`, HS256, a changed payload, a provider naming another issuer, key rotation and its rate limit. 646 tests pass.
- **Needs the owner:** a provider account (WorkOS free tier is the likeliest), with CIMD and DCR enabled and a default resource or audience, and a stable public address. A quick tunnel's address changes every run, so for anything lasting a named tunnel on a domain is needed.
- **Open:** whether WorkOS (or another provider) can limit sign-up to one person; if not, the allow list is what keeps others out.
- **Shortcut to test ChatGPT now, if wanted:** a Debug-only open mode (`-devMCPOpen`) on a scratch workspace behind a quick tunnel, with ChatGPT's connector set to "No authentication". It shows whether ChatGPT can connect, list the tools and call them, without a provider. It must never be used with a workspace that matters.

### Update 2026-12-21 (evening): working end to end

- ChatGPT on the web and on the phone reads and writes the real workspace (new notes go to `AI/Inbox`) through `https://notes.noahshrader.com/mcp`, signed in with WorkOS AuthKit (production environment, CIMD and DCR on), allowed by the person's own list of sign-ins.
- The address is permanent: a named Cloudflare tunnel (`noahos`) on a domain whose DNS is on Cloudflare, started at login by a login item. The Mac must be on and NoahOS running.
- Defaults are now Everything for reading and adding to (an explicit switch, with Chosen folders to narrow it). Settings files saved before the switch stay narrowed.
- The provider, audience, allowed sign-ins and public address are the workspace's settings, so a new Mac has them; the tunnel is the part set up per Mac.
- Lessons about ChatGPT: a connector added while the sign-in was refused kept an empty tool list (remove it and add it again once allowed); a deleted plugin's name stays reserved (use a new name); the plugin is found without an @ mention once its tools were fetched.
- Open: restore guide for a new Mac, in-app tunnel (deferred), Settings screen redesign, Claude connector, hosted inbox (only if the Mac being off matters).

### Update 2026-12-21 (cleanup before the first commit)

- Review by reading every file as a maintainer would. **Removed:** static bearer tokens (`MCPCredential`, `MCPTokens`, the Keychain store, the connection UI model code and the `-devMCPToken` flags: built, then dropped because OAuth is the only way in and Claude can use the same provider); the *context notes* setting and its `get_context` output (no UI, nothing used it); `MCPInstructions.seedGeneral` and `JWT.keyID` (nothing called them).
- **Tidied:** one place reads the `Authorization` header (`MCPOAuthAuthenticator.authenticate(header:)`) and one constant stands for "no token"; a write tool says it wrote (`MCPToolResult.wroteNote`) instead of the toolbox reading its answer's text; `MCPServer` builds log events in one helper; the ledger has one encoder and decoder; comments that still described the old activity list were corrected.
- The read-only scope remains reachable only through `provider.scope` in the workspace's settings file (documented in the README).
