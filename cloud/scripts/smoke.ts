// A live smoke test: the same code paths the unit tests cover, but through the real Postgres driver and the real deployment, where the two have differed before
// (the driver encodes JSON parameters twice unless they are cast through text). It touches only notes under a "Smoke/" folder of its own, removes them when done, and never changes
// settings or other notes, so it is safe beside real use of a deployment.
//
//   SMOKE_URL=https://noahos-cloud.vercel.app SMOKE_TOKEN=<device token> DATABASE_URL=<pooler string> npx tsx scripts/smoke.ts
//
// Without DATABASE_URL only the HTTP part runs; without SMOKE_TOKEN only the checks that need no token.
import { createHash } from "node:crypto";
import { database } from "../src/db.js";
import { loadConfig } from "../src/store.js";
import { Policy, parseSettings } from "../src/settings.js";
import { Toolbox } from "../src/tools.js";
import { Contributor } from "../src/contributions.js";

const base = (process.env.SMOKE_URL ?? "").replace(/\/+$/, "");
const token = process.env.SMOKE_TOKEN ?? "";
if (!base) throw new Error("SMOKE_URL is not set");

let failures = 0;
const check = (name: string, ok: boolean, detail?: unknown) => {
  if (!ok) failures++;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${ok || detail === undefined ? "" : "  " + JSON.stringify(detail).slice(0, 300)}`);
};
const sha = (s: string) => createHash("sha256").update(s).digest("hex");
const run = `${Date.now().toString(36)}`;
// Its notes go in a folder the deployment's copy holds and an AI may read and write (the copy may hold only some folders): "Smoke/", or "Smoke/" inside one of them.
async function smokeFolder(): Promise<string> {
  if (process.env.SMOKE_FOLDER) return process.env.SMOKE_FOLDER;
  if (!process.env.DATABASE_URL) return "Smoke";
  const settings = (await loadConfig(database())).settings, policy = new Policy(settings);
  const fits = (f: string) => policy.inCloudScope(`${f}/${run}/x.md`) && policy.canRead(`${f}/${run}/x.md`) && policy.canWrite(`${f}/${run}/x.md`);
  const found = ["Smoke", ...settings.cloudFolders.map((f) => `${f}/Smoke`)].find(fits);
  if (!found) throw new Error("No folder of the cloud copy may be read and written: set SMOKE_FOLDER.");
  return found;
}
const dir = `${await smokeFolder()}/${run}`;
console.log(`(smoke notes in ${dir}/)`);
const word = `smokeword${run}`;

const http = async (path: string, init: RequestInit = {}) => {
  const res = await fetch(base + path, { ...init, redirect: "manual" });
  const text = await res.text();
  let body: any; try { body = JSON.parse(text); } catch { body = text; }
  return { status: res.status, body, headers: res.headers };
};
const sync = (op: string, body: unknown) => http(`/api/sync/${op}`, { method: "POST", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" }, body: JSON.stringify(body) });

// 1. What anyone can see of the deployment.
const root = await http("/");
check("the root answers", root.status === 200);
check("GET /mcp is refused", (await http("/mcp")).status === 405);
const challenge = await http("/mcp", { method: "POST", headers: { "content-type": "application/json" }, body: '{"jsonrpc":"2.0","id":1,"method":"ping"}' });
check("POST /mcp without a token is a 401 with a challenge", challenge.status === 401 && /resource_metadata=/.test(challenge.headers.get("www-authenticate") ?? ""), challenge.status);
check("a forged token is refused", (await http("/mcp", { method: "POST", headers: { "content-type": "application/json", authorization: "Bearer a.b.c" }, body: '{"jsonrpc":"2.0","id":1,"method":"ping"}' })).status === 401);
check("a web page's request is refused", (await http("/mcp", { method: "POST", headers: { "content-type": "application/json", origin: "https://evil.example" }, body: "{}" })).status === 403);
check("the sync endpoints refuse a wrong token", (await http("/api/sync/status", { method: "POST", headers: { authorization: "Bearer wrong" }, body: "{}" })).status === 401);
const meta = await http("/.well-known/oauth-protected-resource/mcp");
check("the sign-in metadata is published", meta.status === 200 && Array.isArray(meta.body?.authorization_servers) && meta.body.resource === base + "/mcp", meta.body);

// 1b. Supabase's public (publishable) key reads nothing and writes nothing: optional, with SMOKE_SUPABASE_URL and SMOKE_PUBLISHABLE_KEY.
const supabase = (process.env.SMOKE_SUPABASE_URL ?? "").replace(/\/+$/, ""), publishable = process.env.SMOKE_PUBLISHABLE_KEY ?? "";
if (!supabase || !publishable) console.log("SKIP  the public-key checks (no SMOKE_SUPABASE_URL / SMOKE_PUBLISHABLE_KEY)");
else {
  for (const table of ["config", "notes", "contributions"]) {
    const res = await fetch(`${supabase}/rest/v1/${table}?select=*`, { headers: { apikey: publishable } });
    const body = await res.text();
    check(`the public key cannot read ${table}`, !res.ok || body.trim() === "[]", `${res.status} ${body.slice(0, 80)}`);
  }
  const insert = await fetch(`${supabase}/rest/v1/notes`, { method: "POST", headers: { apikey: publishable, "content-type": "application/json" }, body: '{"path":"x.md"}' });
  check("the public key cannot write", !insert.ok, insert.status);
}

// 2. The sync endpoints, end to end, through the real driver.
const notes = [
  { path: `${dir}/Alpha.md`, body: `# Alpha\nA note about ${word} and café au lait.\n`, linked: [] as string[] },
  { path: `${dir}/Beta.md`, body: `Mentions [[Alpha]] and the ${word}.\n`, linked: [] as string[] },
];
const upload = (n: (typeof notes)[number], body = n.body) => ({ path: n.path, sha: sha(body), body, modified: "2026-12-10T10:00:00.250Z", created: "2026-12-01T10:00:00Z", linkedFrom: n.linked, linksHash: n.linked.length ? sha(n.linked.join("\n")).slice(0, 16) : "" });
const entries = (list = notes) => list.map((n) => ({ path: n.path, sha: sha(n.body), links: n.linked.length ? sha(n.linked.join("\n")).slice(0, 16) : "" }));
const mine = (r: string[]) => r.filter((p) => p.startsWith(`${dir}/`));

if (!token) console.log("SKIP  the sync checks (no SMOKE_TOKEN)");
else {
  try {
    const m1 = await sync("manifest", { entries: entries() });
    check("the manifest asks for both new notes", m1.status === 200 && mine(m1.body.need).length === 2, m1.body);
    const put = await sync("notes", { notes: notes.map((n) => upload(n)) });
    check("the notes are stored", put.status === 200 && put.body.stored === 2 && put.body.rejected.length === 0, put.body);
    check("a second manifest finds nothing to send", mine((await sync("manifest", { entries: entries() })).body.need).length === 0);
    notes[0]!.linked = [notes[1]!.path];
    const m2 = (await sync("manifest", { entries: entries() })).body;
    check("a change of links alone is a links request, not a note", mine(m2.needLinks).length === 1 && mine(m2.need).length === 0, m2);
    const links = await sync("links", { links: [{ path: notes[0]!.path, linkedFrom: notes[0]!.linked, linksHash: sha(notes[0]!.linked.join("\n")).slice(0, 16) }] });
    check("the links are updated", links.status === 200 && links.body.updated === 1, links.body);
    const edited = { ...notes[1]!, body: notes[1]!.body + "Edited.\n" };
    const m3 = (await sync("manifest", { entries: entries([notes[0]!, edited]) })).body;
    check("an edited note is asked for again", mine(m3.need).length === 1 && mine(m3.need)[0] === edited.path, m3);
    const away = (await sync("manifest", { entries: [{ path: notes[0]!.path, sha: null, links: "" }] })).body;
    check("a note listed without a hash (not downloaded) is not stale", !mine(away.stale).includes(notes[0]!.path));
    const gone = (await sync("manifest", { entries: [] })).body;
    check("notes the Mac does not list are stale", mine(gone.stale).length === 2);

    // 3. The tools' SQL through the real driver, over the notes just stored.
    if (!process.env.DATABASE_URL) console.log("SKIP  the tool checks (no DATABASE_URL)");
    else {
      const sql = database();
      const config = await loadConfig(sql);
      const settings = parseSettings({ ...config.settings, readAll: true, writeAll: true, cloudAll: true });
      const box = new Toolbox(sql, settings, () => new Date());
      const principal = { label: "Smoke", scope: "read" as const };
      const call = async (name: string, args: Record<string, unknown>) => (await box.call(name, args, principal)).value as any;
      const found = await call("search_notes", { query: `${word} CAFE` });
      check("search matches every word, ignoring case and accents", found.count === 1 && found.results[0].path === notes[0]!.path, found);
      check("search finds a word in either note", (await call("search_notes", { query: word, folder: `${dir}` })).count === 2);
      const listed = await call("list_notes", { folder: `${dir}` });
      check("list_notes counts the folder", listed.total === 2, listed);
      const read = await call("read_note", { path: "Alpha" });
      check("read_note resolves by name (or says it is ambiguous elsewhere)", read.path === notes[0]!.path || !!read.error, read);
      const exact = await call("read_note", { path: notes[0]!.path });
      check("read_note gives the text, the version and who links to it", exact.content === notes[0]!.body && exact.version === sha(notes[0]!.body) && exact.linked_from?.includes(notes[1]!.path), exact);
      check("modified keeps its seconds", /^2026-12-10T/.test(exact.modified ?? ""), exact.modified);
      const ctx = await call("get_context", {});
      check("get_context answers", typeof ctx.now === "string" && Array.isArray(ctx.readable_folders), ctx);

      // 3b. Contributions through the real driver: the queue, the marks on the copy, the acknowledgement, a retry and a choice. Only under "Smoke/", removed below.
      const contributor = new Contributor(sql, settings, () => new Date());
      const writer = { label: "Smoke", scope: "contribute" as const };
      const id = (n: string) => `smoke/${run}/${n}`;
      const made = (await contributor.create({ title: "Made", content: `Made by the smoke test, ${word}.`, source: "Smoke", folder: `${dir}`, contribution_id: id("make"), related: [notes[0]!.path], properties: { goal: "Test" } }, writer)).value as any;
      check("create_note queues a note and shows it at once", made.status === "created" && made.path === `${dir}/Made.md` && made.sync === "pending", made);
      check("…and a search finds it", (await call("search_notes", { query: `${word} made` })).results?.some((r: any) => r.path === made.path));
      check("…and the note it relates to shows the link", (await call("read_note", { path: notes[0]!.path })).linked_from?.includes(made.path));
      const again = (await contributor.create({ title: "Made", content: "Other.", source: "Smoke", folder: `${dir}`, contribution_id: id("make") }, writer)).value as any;
      check("a repeat is a duplicate", again.status === "duplicate", again);
      const upd = (await contributor.create({ title: "Made", content: `Made again, ${word}.`, source: "Smoke", folder: `${dir}`, contribution_id: id("make"), on_duplicate: "update" }, writer)).value as any;
      check("update rewrites what still waits", upd.status === "updated", upd);
      const appended = (await contributor.append({ path: notes[1]!.path, content: `Appended by the smoke test.`, source: "Smoke", contribution_id: id("append"), kind: "learning" }, writer)).value as any;
      check("append_to_note queues a section and shows it at once", appended.status === "appended" && (await call("read_note", { path: notes[1]!.path })).content?.includes("Appended by the smoke test."), appended);
      const seeded = (await sync("ledger", { entries: [{ id: id("ledger"), tool: "create_note", path: `${dir}/Old.md`, sha: sha("old"), source: "Smoke", at: "2026-11-01T08:00:00Z" }] })).body;
      check("the Mac's earlier contribution is taken in", seeded.added === 1, seeded);
      const old = (await contributor.create({ title: "Old", content: "Made earlier.", source: "Smoke", folder: `${dir}`, contribution_id: id("ledger") }, writer)).value as any;
      check("…and its id is a duplicate here", old.status === "duplicate", old);
      const queue = (await sync("pending", {})).body;
      const ours = (queue.ops as any[]).filter((o) => o.id.startsWith(`smoke/${run}/`));
      check("the Mac is offered both, oldest first, as rendered", ours.length === 2 && ours[0].kind === "create" && ours[0].text.includes(`Made again, ${word}.`) && ours[1].kind === "append", ours.map((o) => o.kind));
      const upload2 = await sync("notes", { notes: [upload({ ...notes[1]!, body: "x" }, "A note the Mac holds that is not the one waiting.\n")] });
      check("an upload never overwrites a note a waiting contribution changed", upload2.status === 200 && upload2.body.stored === 0, upload2.body);
      const ackMake = await sync("ack", { id: id("make"), state: "applied", path: made.path, sha: upd.version, bodySha: ours[0].bodySha });
      check("the acknowledgement is taken", ackMake.body.status === "applied", ackMake.body);
      check("…and said twice it counts once", (await sync("ack", { id: id("make"), state: "failed" })).body.ignored === true);
      const retried = await sync("ack", { id: id("append"), state: "retry", error: "The file is not downloaded." });
      check("a retry is spaced out", retried.body.status === "retry" && !((await sync("pending", {})).body.ops as any[]).some((o) => o.id === id("append")), retried.body);
      const queued = (await sync("contributions", {})).body;
      check("Settings can list it, with its reason", (queued.items as any[]).some((i) => i.id === id("append") && i.status === "retry" && i.lastError === "The file is not downloaded."), listed.items);
      const dismissed = await sync("resolve", { id: id("append"), action: "dismiss" });
      check("a choice is taken", dismissed.body.status === "dismissed", dismissed.body);
    }

  } catch (error) {
    check("the run finished without an error", false, String(error));
  } finally {
    // 4. Clean up: only what this run made (the contributions, and the notes they changed, even if the run broke off before they were acknowledged).
    if (process.env.DATABASE_URL) {
      const sql = database();
      await sql.query("delete from contributions where contribution_id like $1", [`smoke/${run}/%`]);
      await sql.query("update notes set pending_contribution_id = null where path like $1", [`${dir}/%`]);
      await sql.query("delete from notes where path = $1", [`${dir}/Made.md`]);
    }
    const removed = await sync("remove", { paths: notes.map((n) => n.path) });
    check("the smoke notes are removed", removed.status === 200 && removed.body.removed === 2, removed.body);
    const after = (await sync("manifest", { entries: [] })).body;
    check("none is left", mine(after.stale).length === 0);
  }
}

console.log(failures === 0 ? "\nAll checks passed." : `\n${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
