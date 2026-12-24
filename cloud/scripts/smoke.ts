// A live smoke test: the same code paths the unit tests cover, but through the real Postgres driver and the real deployment, where the two have differed before
// (the driver encodes JSON parameters twice unless they are cast through text). It touches only notes under "Smoke/", removes them when done, and never changes
// settings or other notes, so it is safe beside real use of a deployment.
//
//   SMOKE_URL=https://noahos-cloud.vercel.app SMOKE_TOKEN=<device token> DATABASE_URL=<pooler string> npx tsx scripts/smoke.ts
//
// Without DATABASE_URL only the HTTP part runs; without SMOKE_TOKEN only the checks that need no token.
import { createHash } from "node:crypto";
import { database } from "../src/db.js";
import { loadConfig } from "../src/store.js";
import { parseSettings } from "../src/settings.js";
import { Toolbox } from "../src/tools.js";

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
  { path: `Smoke/${run}/Alpha.md`, body: `# Alpha\nA note about ${word} and café au lait.\n`, linked: [] as string[] },
  { path: `Smoke/${run}/Beta.md`, body: `Mentions [[Alpha]] and the ${word}.\n`, linked: [] as string[] },
];
const upload = (n: (typeof notes)[number], body = n.body) => ({ path: n.path, sha: sha(body), body, modified: "2026-12-10T10:00:00.250Z", created: "2026-12-01T10:00:00Z", linkedFrom: n.linked, linksHash: n.linked.length ? sha(n.linked.join("\n")).slice(0, 16) : "" });
const entries = (list = notes) => list.map((n) => ({ path: n.path, sha: sha(n.body), links: n.linked.length ? sha(n.linked.join("\n")).slice(0, 16) : "" }));
const mine = (r: string[]) => r.filter((p) => p.startsWith(`Smoke/${run}/`));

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
      check("search finds a word in either note", (await call("search_notes", { query: word, folder: `Smoke/${run}` })).count === 2);
      const listed = await call("list_notes", { folder: `Smoke/${run}` });
      check("list_notes counts the folder", listed.total === 2, listed);
      const read = await call("read_note", { path: "Alpha" });
      check("read_note resolves by name (or says it is ambiguous elsewhere)", read.path === notes[0]!.path || !!read.error, read);
      const exact = await call("read_note", { path: notes[0]!.path });
      check("read_note gives the text, the version and who links to it", exact.content === notes[0]!.body && exact.version === sha(notes[0]!.body) && exact.linked_from?.includes(notes[1]!.path), exact);
      check("modified keeps its seconds", /^2026-12-10T/.test(exact.modified ?? ""), exact.modified);
      const ctx = await call("get_context", {});
      check("get_context answers", typeof ctx.now === "string" && Array.isArray(ctx.readable_folders), ctx);
    }

  } catch (error) {
    check("the run finished without an error", false, String(error));
  } finally {
    // 4. Clean up: only what this run made.
    const removed = await sync("remove", { paths: notes.map((n) => n.path) });
    check("the smoke notes are removed", removed.status === 200 && removed.body.removed === 2, removed.body);
    const after = (await sync("manifest", { entries: [] })).body;
    check("none is left", mine(after.stale).length === 0);
  }
}

console.log(failures === 0 ? "\nAll checks passed." : `\n${failures} check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
