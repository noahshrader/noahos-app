import { beforeAll, describe, expect, it } from "vitest";
import type { Sql } from "../src/sql.js";
import { guarded, handleMcp, handleWellKnown, type Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { AUDIENCE, ISSUER, ORIGIN, SETTINGS, deviceToken, fakeProvider, rpcRequest, sha, testDatabase, upload } from "./helpers.js";

let sql: Sql;
let deps: Deps;
let provider: Awaited<ReturnType<typeof fakeProvider>>;
const device = deviceToken();

async function sync(op: string, body: unknown, token = device.token) {
  const res = await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers: { authorization: "Bearer " + token }, body: JSON.stringify(body) }), deps);
  return { status: res.status, body: (await res.json()) as any };
}

async function tool(name: string, args: unknown = {}, token?: string) {
  const res = await handleMcp(rpcRequest("tools/call", { name, arguments: args }, token ?? (await provider.token())), deps);
  expect(res.status).toBe(200);
  const answer = (await res.json()) as any;
  return { value: JSON.parse(answer.result.content[0].text), isError: answer.result.isError as boolean };
}

beforeAll(async () => {
  ({ sql } = await testDatabase());
  provider = await fakeProvider();
  deps = { sql, authenticator: provider.authenticator(), now: () => new Date("2026-12-11T09:30:00Z") };
  await sql.query("update config set device_token_hash = $1", [device.hash]);
  expect((await sync("settings", { settings: SETTINGS })).status).toBe(200);
  const notes = [
    upload("Areas/Health/Sleep.md", "# Sleep\nThe person sleeps badly on Sundays.\n", { linkedFrom: ["Areas/Health/Running.md"], modified: "2026-12-09T10:00:00Z" }),
    upload("Areas/Health/Running.md", "Training for a 10k. See [[Sleep]].\n", { modified: "2026-12-10T10:00:00Z" }),
    upload("Private/Diary.md", "A secret about sleep.\n"),
    upload("Projects/Alpha/Plan.md", "The plan for sleep project. Café ☕\n"),
    upload("Scratchpad.md", "Root note about sleep.\n"),
    upload("AI/Instructions/General.md", "---\ntitle: x\n---\n\nBe kind.\n"),
    upload("AI/Instructions/Goals review.md", "Review the goals weekly.\n"),
  ];
  const stored = await sync("notes", { notes: notes });
  expect(stored.body.stored).toBe(notes.length);
});

describe("sign-in", () => {
  it("answers a request with no token with a challenge that names the metadata", async () => {
    const res = await handleMcp(rpcRequest("ping", {}, null), deps);
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toContain(`resource_metadata="${ORIGIN}/.well-known/oauth-protected-resource/mcp"`);
  });
  it("publishes where to sign in", async () => {
    const res = await handleWellKnown(new Request(ORIGIN + "/.well-known/oauth-protected-resource/mcp"), deps);
    expect(await res.json()).toEqual({ resource: ORIGIN + "/mcp", authorization_servers: [ISSUER], bearer_methods_supported: ["header"], resource_name: "NoahOS" });
  });
  it("lets in a good token from an allowed person and labels the client", async () => {
    const res = await handleMcp(rpcRequest("tools/call", { name: "get_context", arguments: {} }, await provider.token()), deps);
    expect(res.status).toBe(200);
    expect(JSON.parse(((await res.json()) as any).result.content[0].text).connection).toBe("ChatGPT");
  });
  it("refuses forged, expired, foreign and wrong-audience tokens, and someone not allowed", async () => {
    const ask = async (t: string) => (await handleMcp(rpcRequest("ping", {}, t), deps)).status;
    expect(await ask(await provider.token({}, { key: provider.forgedKey }))).toBe(401);
    expect(await ask(await provider.token({}, { expires: Math.floor(Date.now() / 1000) - 3600 }))).toBe(401);
    expect(await ask(await provider.token({}, { issuer: "https://evil.example" }))).toBe(401);
    expect(await ask(await provider.token({}, { audience: "someone-else" }))).toBe(401);
    expect(await ask(await provider.token({ sub: "user_2" }))).toBe(403);
    expect(await ask("not.a.jwt")).toBe(401);
  });
  it("refuses a browser and a switched-off cloud", async () => {
    const req = rpcRequest("ping", {}, await provider.token());
    const withOrigin = new Request(req.url, { method: "POST", headers: { ...Object.fromEntries(req.headers), origin: "https://evil.example" }, body: await req.text() });
    expect((await handleMcp(withOrigin, deps)).status).toBe(403);
    await sql.query("update config set enabled = false");
    expect((await handleMcp(rpcRequest("ping", {}, await provider.token()), deps)).status).toBe(503);
    expect((await sync("status", {})).status).toBe(503);
    await sql.query("update config set enabled = true");
  });
});

describe("protocol", () => {
  it("initializes with the instructions from the workspace's General note", async () => {
    const res = await handleMcp(rpcRequest("initialize", { protocolVersion: "2025-06-18", clientInfo: { name: "x" } }, await provider.token()), deps);
    const r = ((await res.json()) as any).result;
    expect(r.protocolVersion).toBe("2025-06-18");
    expect(r.serverInfo.name).toBe("noahos");
    expect(r.instructions).toContain("Be kind.");
    expect(r.instructions).not.toContain("title: x");
  });
  it("offers all seven tools to a contributor and the five read tools to a read-only connection", async () => {
    const list = async () => ((await (await handleMcp(rpcRequest("tools/list", {}, await provider.token()), deps)).json()) as any).result.tools.map((t: any) => t.name);
    expect(await list()).toEqual(["get_instructions", "get_context", "search_notes", "list_notes", "read_note", "create_note", "append_to_note"]);
    expect((await sync("settings", { settings: { ...SETTINGS, provider: { ...SETTINGS.provider, scope: "read" } } })).status).toBe(200);
    expect(await list()).toEqual(["get_instructions", "get_context", "search_notes", "list_notes", "read_note"]);
    const refused = await tool("create_note", { title: "x", content: "y", source: "z" });
    expect(refused.isError).toBe(true);
    expect(refused.value.error).toBe("This connection can read but not contribute.");
    expect((await sync("settings", { settings: SETTINGS })).status).toBe(200);
  });
});

describe("tools", () => {
  it("searches by every word, title first, with a snippet and accents ignored", async () => {
    const r = (await tool("search_notes", { query: "sleep" })).value;
    expect(r.count).toBe(5);
    expect(r.results[0].path).toBe("Areas/Health/Sleep.md");
    expect(r.results[0].snippet).toBeUndefined();
    const cafe = (await tool("search_notes", { query: "cafe plan" })).value;
    expect(cafe.results.map((x: any) => x.path)).toEqual(["Projects/Alpha/Plan.md"]);
    expect(cafe.results[0].snippet).toContain("Café");
    expect((await tool("search_notes", { query: "sleep", folder: "Private" })).value.results).toHaveLength(1);
    expect((await tool("search_notes", { query: "zzz" })).value.count).toBe(0);
    expect((await tool("search_notes", { query: "   " })).isError).toBe(true);
  });
  it("lists folders and notes newest first", async () => {
    const folders = (await tool("list_notes")).value.folders;
    expect(folders).toEqual([{ path: "AI", notes: 2 }, { path: "Areas", notes: 2 }, { path: "Private", notes: 1 }, { path: "Projects", notes: 1 }]);
    const l = (await tool("list_notes", { folder: "Areas" })).value;
    expect(l.notes.map((n: any) => n.path)).toEqual(["Areas/Health/Running.md", "Areas/Health/Sleep.md"]);
    expect(l.total).toBe(2);
    expect((await tool("list_notes", { folder: "Areas", limit: 1, offset: 1 })).value.notes).toHaveLength(1);
    expect((await tool("list_notes", { folder: "../etc" })).isError).toBe(true);
  });
  it("reads a note by path, by name and by path without .md, with its version and backlinks", async () => {
    const a = (await tool("read_note", { path: "Areas/Health/Sleep.md" })).value;
    expect(a).toMatchObject({ path: "Areas/Health/Sleep.md", title: "Sleep", version: sha("# Sleep\nThe person sleeps badly on Sundays.\n"), truncated: false, linked_from: ["Areas/Health/Running.md"] });
    expect((await tool("read_note", { path: "Sleep" })).value.path).toBe("Areas/Health/Sleep.md");
    expect((await tool("read_note", { path: "areas/health/sleep" })).value.path).toBe("Areas/Health/Sleep.md");
    expect((await tool("read_note", { path: "Scratchpad" })).value.path).toBe("Scratchpad.md");
    const cut = (await tool("read_note", { path: "Areas/Health/Sleep.md", max_chars: 500 })).value;
    expect(cut.truncated).toBe(false);
    expect((await tool("read_note", { path: "Nope" })).isError).toBe(true);
  });
  it("gives the context and the instructions", async () => {
    const c = (await tool("get_context")).value;
    expect(c).toMatchObject({ now: "2026-12-11T09:30:00Z", weekday: "Friday", can_contribute: true, read_everything: true, inbox: "AI/Inbox", instruction_topics: ["Goals review"] });
    expect(c.readable_folders).toEqual(["AI", "Areas", "Private", "Projects"]);
    expect((await tool("get_instructions")).value).toEqual({ instructions: "Be kind.", topics: ["Goals review"] });
    expect((await tool("get_instructions", { topic: "goals-review" })).value).toEqual({ topic: "Goals review", instructions: "Review the goals weekly." });
    expect((await tool("get_instructions", { topic: "nope" })).isError).toBe(true);
  });
  it("enforces the permissions on every read path", async () => {
    await sync("settings", { settings: { ...SETTINGS, readAll: false, writeAll: false, readFolders: ["Areas"] } });
    // What an AI may not read is not even stored any more.
    expect((await sql.query("select path from notes order by path")).map((r: any) => r.path)).toEqual(["AI/Instructions/General.md", "AI/Instructions/Goals review.md", "Areas/Health/Running.md", "Areas/Health/Sleep.md"]);
    expect((await tool("search_notes", { query: "sleep" })).value.results.map((x: any) => x.path).sort()).toEqual(["Areas/Health/Running.md", "Areas/Health/Sleep.md"]);
    expect((await tool("read_note", { path: "Private/Diary.md" })).isError).toBe(true);
    expect((await tool("list_notes", { folder: "Private" })).isError).toBe(true);
    expect((await tool("get_context")).value.readable_folders).toEqual(["Areas", "AI/Inbox"]);
    await sync("settings", { settings: SETTINGS });
    await sync("notes", { notes: [upload("Private/Diary.md", "A secret about sleep.\n"), upload("Projects/Alpha/Plan.md", "The plan for sleep project. Café ☕\n"), upload("Scratchpad.md", "Root note about sleep.\n")] });
  });
});

describe("sync", () => {
  it("refuses an unpaired or wrong device", async () => {
    expect((await sync("status", {}, "wrong")).status).toBe(401);
    await sql.query("update config set device_token_hash = null");
    expect((await sync("status", {})).status).toBe(401);
    await sql.query("update config set device_token_hash = $1", [device.hash]);
  });
  it("asks for what changed, refreshes links alone, and names what is stale", async () => {
    const all = (await sql.query<any>("select path, sha, links_hash from notes")).map((r) => ({ path: r.path, sha: r.sha, links: r.links_hash }));
    expect((await sync("manifest", { entries: all })).body).toMatchObject({ need: [], needLinks: [], stale: [], unchanged: all.length });
    const changed = all.map((e) => e.path === "Scratchpad.md" ? { ...e, sha: sha("changed") } : e.path === "Private/Diary.md" ? { ...e, links: "new" } : e)
      .filter((e) => e.path !== "Projects/Alpha/Plan.md").concat([{ path: "New/Note.md", sha: sha("n"), links: "" }, { path: ".hidden/x.md", sha: sha("h"), links: "" }]);
    const m = (await sync("manifest", { entries: changed })).body;
    expect(m.need.sort()).toEqual(["New/Note.md", "Scratchpad.md"]);
    expect(m.needLinks).toEqual(["Private/Diary.md"]);
    expect(m.stale).toEqual(["Projects/Alpha/Plan.md"]);
    expect(m.outOfScope).toBe(1);
    const unavailable = all.map((e) => (e.path === "Scratchpad.md" ? { path: e.path, sha: null, links: "" } : e));
    expect((await sync("manifest", { entries: unavailable })).body.stale).toEqual([]); // an iCloud file not downloaded is not a deleted one
  });
  it("stores updates, rejects what does not belong and refreshes links", async () => {
    const r = (await sync("notes", { notes: [upload("Scratchpad.md", "Edited.\n"), upload(".hidden/x.md", "x"), upload("a/../b.md", "x"), { path: "bad.md" }, upload("Big/Huge.md", "x".repeat(1_000_001))] })).body;
    expect(r.stored).toBe(1);
    expect(r.rejected.map((x: any) => x.path)).toEqual([".hidden/x.md", "a/../b.md", "bad.md", "Big/Huge.md"]);
    expect((await tool("read_note", { path: "Scratchpad.md" })).value.text).toBe("Edited.\n");
    await sync("links", { links: [{ path: "Scratchpad.md", linkedFrom: ["Areas/Health/Sleep.md", ".hidden/Gone.md"], linksHash: "h1" }] });
    expect((await tool("read_note", { path: "Scratchpad.md" })).value.linked_from).toEqual(["Areas/Health/Sleep.md"]);
    expect((await sql.query<any>("select links_hash from notes where path = 'Scratchpad.md'"))[0].links_hash).toBe("h1");
  });
  it("never overwrites or removes a note a pending contribution made", async () => {
    await sql.query("update notes set pending_contribution_id = 'c1' where path = 'Scratchpad.md'");
    expect((await sync("notes", { notes: [upload("Scratchpad.md", "From the Mac.\n")] })).body.stored).toBe(0);
    expect((await sync("remove", { paths: ["Scratchpad.md"] })).body.removed).toBe(0);
    expect((await sync("manifest", { entries: [] })).body.stale).not.toContain("Scratchpad.md");
    await sql.query("update notes set pending_contribution_id = null where path = 'Scratchpad.md'");
  });
  it("removes stale notes, but asks before removing a large share of the copy", async () => {
    const many = Array.from({ length: 30 }, (_, i) => upload(`Bulk/Note ${i}.md`, `note ${i}`));
    await sync("notes", { notes: many });
    const paths = many.map((n) => n.path);
    const refused = await sync("remove", { paths });
    expect(refused.status).toBe(409);
    expect(refused.body).toMatchObject({ needsConfirmation: true, count: 30, removed: 0 });
    expect((await sql.query<any>("select count(*)::int n from notes where folder = 'Bulk'"))[0].n).toBe(30);
    expect((await sync("remove", { paths: paths.slice(0, 3) })).body.removed).toBe(3);
    const confirmed = await sync("remove", { paths: paths.slice(3), confirm: true });
    expect(confirmed.status).toBe(200);
    expect(confirmed.body.removed).toBe(27);
  });
  it("purges what falls out of scope when the settings change", async () => {
    const r = (await sync("settings", { settings: { ...SETTINGS, cloudAll: false, cloudFolders: ["Areas"] } })).body;
    expect(r.purged).toBeGreaterThan(0);
    expect((await sql.query<any>("select distinct folder from notes order by folder")).map((x) => x.folder)).toEqual(["Areas/Health"]);
    // The instruction notes are only kept if the chosen folders include them.
    expect((await tool("get_instructions")).value.instructions).toBe("# Default instructions");
  });
});

describe("review", () => {
  it("leaves the public API roles no privilege on any table", async () => {
    const grants = await sql.query<{ grantee: string }>(
      "select grantee from information_schema.role_table_grants where table_schema = 'public' and grantee in ('anon', 'authenticated')");
    expect(grants).toEqual([]);
  });
  it("lists only the recent contributions whose notes the connection may read", async () => {
    await sql.query(`insert into contributions (contribution_id, tool, source, connection, status, path) values
      ('r1', 'create_note', 'ChatGPT', 'ChatGPT', 'applied', 'Areas/Health/Made.md'),
      ('r2', 'create_note', 'ChatGPT', 'ChatGPT', 'applied', 'Private/Made.md')`);
    await sync("settings", { settings: { ...SETTINGS, readAll: false, writeAll: false, readFolders: ["Areas"] } });
    expect((await tool("get_context")).value.recent_contributions.map((r: any) => r.path)).toEqual(["Areas/Health/Made.md"]);
    await sync("settings", { settings: SETTINGS });
    expect((await tool("get_context")).value.recent_contributions).toHaveLength(2);
    await sql.query("delete from contributions");
  });
  it("answers an unexpected error with a plain 500 and logs only its kind", async () => {
    const lines: Record<string, unknown>[] = [];
    const broken = { query: async () => { throw Object.assign(new Error("duplicate key (path)=(Private/Secret.md)"), { code: "23505" }); } };
    const res = await guarded({ log: (l) => lines.push(l) }, () => handleMcp(rpcRequest("ping", {}, null), { ...deps, sql: broken, log: (l) => lines.push(l) }));
    expect(res.status).toBe(500);
    expect(await res.text()).not.toContain("Secret");
    expect(JSON.stringify(lines)).not.toContain("Secret");
    expect(lines).toEqual([{ event: "error", name: "Error", code: "23505" }]);
  });
});

