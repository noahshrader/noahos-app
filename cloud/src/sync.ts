import { createHash, timingSafeEqual } from "node:crypto";
import type { Sql } from "./sql.js";
import { Policy, parseSettings } from "./settings.js";
import { json as jsonText, loadConfig } from "./store.js";
import { fold, parentOf, pathKey, titleOf, withoutSuffix } from "./text.js";
import { json, text, type Deps } from "./http.js";
import { acknowledge, listContributions, pendingOps, resolve, seedLedger } from "./queue.js";
import { careerStatus, putCareerSettings } from "./career/index.js";
import { deleteCareerData, listRoles, markSeen, setUserState } from "./career/roles.js";
import { evaluatorFromEnv } from "./career/model.js";
import { runDiscovery } from "./career/run.js";

/** What one note is stored with at most (bytes of its text): a larger one is reported, never cut. */
export const MAX_NOTE_BYTES = 1_000_000;
const MAX_BODY_CHARS = 4_000_000;
/** What the notes' text may add up to (bytes). The free database holds 500 MB, and each note is stored twice (as written and folded for search) with its indexes. */
export const DEFAULT_MAX_TOTAL_BYTES = 120_000_000;
const maxTotalBytes = () => { const n = Number(process.env.CLOUD_MAX_BYTES); return Number.isFinite(n) && n > 0 ? n : DEFAULT_MAX_TOTAL_BYTES; };
/** More removals than this, and more than a quarter of the copy, wait for the person to confirm. */
export const MASS_REMOVAL_MIN = 20;
export const MASS_REMOVAL_SHARE = 0.25;

const sha256 = (s: string) => createHash("sha256").update(s).digest("hex");
const isSha = (s: unknown): s is string => typeof s === "string" && /^[0-9a-f]{64}$/.test(s);

function sameToken(token: string, hash: string): boolean {
  const a = Buffer.from(sha256(token), "hex"), b = Buffer.from(hash, "hex");
  return a.length === b.length && timingSafeEqual(a, b);
}

interface ManifestEntry { path: string; sha: string | null; links: string }
interface NoteUpload {
  path: string; sha: string; title?: string; modified: string; created: string; body: string; linkedFrom?: string[]; linksHash?: string;
}

const RECORD_COLUMNS = `path text, sha text, title text, title_key text, path_key text, folder text, folder_key text, modified text, created text,
  body text, title_folded text, body_folded text, linked_from jsonb, links_hash text`;

/** The Mac's endpoints: one device token, only the Mac may call them. They keep the cloud copy equal to what the Mac holds. */
export async function handleSync(request: Request, deps: Deps): Promise<Response> {
  if (request.method !== "POST") return text(405, "Method not allowed.\n", { Allow: "POST" });
  const config = await loadConfig(deps.sql);
  const header = request.headers.get("authorization") ?? "";
  const token = /^bearer (.+)$/i.exec(header)?.[1]?.trim();
  if (!token || !config.deviceTokenHash || !sameToken(token, config.deviceTokenHash)) return json(401, { error: "Not paired." });
  if (!config.enabled) return json(503, { error: "The cloud copy is switched off." });

  const raw = await request.text();
  if (raw.length > MAX_BODY_CHARS) return json(413, { error: "The request is too large." });
  let body: Record<string, unknown>;
  try { body = raw ? JSON.parse(raw) : {}; } catch { return json(400, { error: "The request is not JSON." }); }
  if (body === null || typeof body !== "object" || Array.isArray(body)) return json(400, { error: "The request is not an object." });

  const op = new URL(request.url).pathname.replace(/\/+$/, "").split("/").pop();
  const policy = new Policy(config.settings);
  const sql = deps.sql;
  const evaluation = deps.evaluation !== undefined ? deps.evaluation : evaluatorFromEnv(deps.fetch);
  switch (op) {
    case "status": return json(200, await status(sql));
    case "settings": return json(200, await putSettings(sql, body));
    case "career-settings": return json(200, await putCareerSettings(sql, body, evaluation?.model ?? null));
    case "career-status": return json(200, await careerStatus(sql, evaluation?.model ?? null, deps.now?.()));
    case "career-roles": return json(200, await listRoles(sql, body));
    case "career-seen": return json(200, { counts: await markSeen(sql, body, (deps.now ?? (() => new Date()))()) });
    case "career-act": {
      const done = await setUserState(sql, body, (deps.now ?? (() => new Date()))());
      return done ? json(200, done) : json(400, { error: "That is not a role, or not a state." });
    }
    case "career-delete": return json(200, await deleteCareerData(sql));
    case "career-run": return json(200, await runDiscovery(sql, { fetch: deps.fetch ?? fetch, now: deps.now, log: deps.log, evaluation }));
    case "manifest": return json(200, await manifest(sql, policy, body));
    case "notes": return json(200, await putNotes(sql, policy, body));
    case "links": return json(200, await putLinks(sql, policy, body));
    case "remove": {
      const result = await removeNotes(sql, body);
      return json(result.needsConfirmation ? 409 : 200, result);
    }
    case "pending": return json(200, await pendingOps(sql, (deps.now ?? (() => new Date()))()));
    case "ack": return json(200, await acknowledge(sql, (deps.now ?? (() => new Date()))(), body));
    case "ledger": return json(200, await seedLedger(sql, body));
    case "contributions": return json(200, await listContributions(sql));
    case "resolve": return json(200, await resolve(sql, (deps.now ?? (() => new Date()))(), policy, body));
    default: return json(404, { error: "No such operation." });
  }
}

async function status(sql: Sql) {
  const rows = await sql.query<{ notes: number; pending: number }>(
    "select (select count(*) from notes)::int as notes, (select count(*) from contributions where status in ('pending','retry'))::int as pending");
  return { ok: true, notes: rows[0]?.notes ?? 0, pending: rows[0]?.pending ?? 0, serverTime: new Date().toISOString() };
}

/** Takes in the settings the Mac pushed, and removes what is no longer in scope (a folder left out, permissions narrowed). */
async function putSettings(sql: Sql, body: Record<string, unknown>) {
  const settings = parseSettings(body.settings);
  await sql.query("update config set settings = $1::text::jsonb, updated_at = now() where id = 1", [jsonText(settings)]);
  const policy = new Policy(settings);
  const rows = await sql.query<{ path: string }>("select path from notes where pending_contribution_id is null");
  const gone = rows.map((r) => r.path).filter((p) => !policy.inCloudScope(p));
  let purged = 0;
  for (let i = 0; i < gone.length; i += 500) {
    const chunk = gone.slice(i, i + 500);
    const deleted = await sql.query<{ path: string }>("delete from notes where pending_contribution_id is null and path in (select jsonb_array_elements_text($1::text::jsonb)) returning path", [jsonText(chunk)]);
    purged += deleted.length;
  }
  return { ok: true, purged };
}

function parseManifest(body: Record<string, unknown>): ManifestEntry[] {
  const list = Array.isArray(body.entries) ? body.entries : [];
  const out: ManifestEntry[] = [];
  for (const e of list) {
    if (!e || typeof e !== "object") continue;
    const o = e as Record<string, unknown>;
    if (typeof o.path !== "string") continue;
    out.push({ path: o.path, sha: isSha(o.sha) ? o.sha : null, links: typeof o.links === "string" ? o.links : "" });
  }
  return out;
}

/**
 * The Mac says what it holds (path, hash of each note, hash of its links); the cloud says what it needs sent, whose links to refresh, and what it
 * holds that the Mac does not (stale). A note the Mac lists without a hash exists but cannot be read now (an iCloud file not downloaded): the
 * cloud keeps what it has and asks for nothing.
 */
async function manifest(sql: Sql, policy: Policy, body: Record<string, unknown>) {
  const entries = parseManifest(body);
  const have = new Map((await sql.query<{ path: string; sha: string; links_hash: string; pending: string | null }>(
    "select path, sha, links_hash, pending_contribution_id as pending from notes")).map((r) => [r.path, r]));
  const listed = new Set<string>();
  const need: string[] = [], needLinks: string[] = [];
  let outOfScope = 0, unchanged = 0;
  for (const e of entries) {
    if (!policy.inCloudScope(e.path)) { outOfScope++; continue; }
    listed.add(e.path);
    const row = have.get(e.path);
    if (e.sha === null) continue;
    if (!row) need.push(e.path);
    else if (row.pending) continue;
    else if (row.sha !== e.sha) need.push(e.path);
    else if (row.links_hash !== e.links) needLinks.push(e.path);
    else unchanged++;
  }
  const stale = [...have.values()].filter((r) => !listed.has(r.path) && !r.pending).map((r) => r.path);
  return { need, needLinks, stale, unchanged, outOfScope };
}

/**
 * Stores the notes sent. More than one device sends them (the Mac and the phone, each from its own copy of the workspace in iCloud), and one that has not yet received a change
 * the other made still holds the note as it was: a note older than the copy's is not stored over it (not counted in `stored`), and the device sends it again once it has
 * the note as it is now.
 */
async function putNotes(sql: Sql, policy: Policy, body: Record<string, unknown>) {
  const list = Array.isArray(body.notes) ? body.notes : [];
  const rows: Record<string, unknown>[] = [];
  const rejected: { path: string; reason: string }[] = [];
  for (const item of list) {
    const n = item as Partial<NoteUpload> | null;
    const path = typeof n?.path === "string" ? n.path : "";
    if (!n || !path) { rejected.push({ path, reason: "no path" }); continue; }
    if (!policy.inCloudScope(path)) { rejected.push({ path, reason: "not in the cloud copy's scope" }); continue; }
    if (!isSha(n.sha) || typeof n.body !== "string" || typeof n.modified !== "string" || typeof n.created !== "string") { rejected.push({ path, reason: "malformed" }); continue; }
    if (Buffer.byteLength(n.body, "utf8") > MAX_NOTE_BYTES) { rejected.push({ path, reason: "too large" }); continue; }
    if (Number.isNaN(Date.parse(n.modified)) || Number.isNaN(Date.parse(n.created))) { rejected.push({ path, reason: "malformed date" }); continue; }
    const title = typeof n.title === "string" && n.title ? n.title : titleOf(path);
    const folder = parentOf(path);
    const linked = (Array.isArray(n.linkedFrom) ? n.linkedFrom : []).filter((p): p is string => typeof p === "string" && policy.inCloudScope(p));
    rows.push({
      path, sha: n.sha, title, title_key: pathKey(title), path_key: pathKey(withoutSuffix(path)), folder, folder_key: pathKey(folder),
      modified: n.modified, created: n.created, body: n.body, title_folded: fold(title), body_folded: fold(n.body),
      linked_from: linked, links_hash: typeof n.linksHash === "string" ? n.linksHash : "",
    });
  }
  // The free database must not fill unnoticed: past the limit a note is refused (the Mac says so), never cut and never silently dropped.
  if (rows.length) {
    const used = Number((await sql.query<{ n: string | number }>(
      "select coalesce(sum(octet_length(body)), 0) as n from notes where path not in (select jsonb_array_elements_text($1::text::jsonb))", [jsonText(rows.map((r) => r.path))]))[0]?.n ?? 0);
    let total = used;
    for (let i = 0; i < rows.length; i++) {
      const size = Buffer.byteLength(String(rows[i]!.body), "utf8");
      if (total + size > maxTotalBytes()) { rejected.push({ path: String(rows[i]!.path), reason: "the cloud copy is full (free storage limit)" }); rows.splice(i, 1); i--; }
      else total += size;
    }
  }
  let stored = 0;
  for (let i = 0; i < rows.length; i += 100) {
    const batch = rows.slice(i, i + 100);
    const done = await sql.query<{ path: string }>(
      `insert into notes (path, sha, title, title_key, path_key, folder, folder_key, modified, created, body, title_folded, body_folded, linked_from, links_hash)
       select path, sha, title, title_key, path_key, folder, folder_key, modified::timestamptz, created::timestamptz, body, title_folded, body_folded,
              array(select jsonb_array_elements_text(linked_from)), links_hash
       from jsonb_to_recordset($1::text::jsonb) as r(${RECORD_COLUMNS})
       on conflict (path) do update set sha = excluded.sha, title = excluded.title, title_key = excluded.title_key, path_key = excluded.path_key,
         folder = excluded.folder, folder_key = excluded.folder_key, modified = excluded.modified, created = excluded.created, body = excluded.body,
         title_folded = excluded.title_folded, body_folded = excluded.body_folded, linked_from = excluded.linked_from, links_hash = excluded.links_hash,
         synced_at = now()
       where notes.pending_contribution_id is null and notes.modified <= excluded.modified
       returning path`, [jsonText(batch)]);
    stored += done.length;
  }
  return { stored, rejected };
}

async function putLinks(sql: Sql, policy: Policy, body: Record<string, unknown>) {
  const list = Array.isArray(body.links) ? body.links : [];
  const rows = list.flatMap((item) => {
    const o = item as { path?: unknown; linkedFrom?: unknown; linksHash?: unknown } | null;
    if (!o || typeof o.path !== "string" || typeof o.linksHash !== "string" || !policy.inCloudScope(o.path)) return [];
    const linked = (Array.isArray(o.linkedFrom) ? o.linkedFrom : []).filter((p): p is string => typeof p === "string" && policy.inCloudScope(p));
    return [{ path: o.path, linked_from: linked, links_hash: o.linksHash }];
  });
  let updated = 0;
  for (let i = 0; i < rows.length; i += 200) {
    const done = await sql.query<{ path: string }>(
      `update notes set linked_from = array(select jsonb_array_elements_text(r.linked_from)), links_hash = r.links_hash
       from jsonb_to_recordset($1::text::jsonb) as r(path text, linked_from jsonb, links_hash text) where notes.path = r.path returning notes.path`, [jsonText(rows.slice(i, i + 200))]);
    updated += done.length;
  }
  return { updated };
}

/** Removes notes the Mac no longer has. A mass removal waits for confirmation. Notes a contribution not yet applied made are never removed here. */
async function removeNotes(sql: Sql, body: Record<string, unknown>) {
  const paths = (Array.isArray(body.paths) ? body.paths : []).filter((p): p is string => typeof p === "string");
  const existing = paths.length === 0 ? [] : (await sql.query<{ path: string }>(
    "select path from notes where pending_contribution_id is null and path in (select jsonb_array_elements_text($1::text::jsonb))", [jsonText(paths)])).map((r) => r.path);
  const total = (await sql.query<{ n: number }>("select count(*)::int as n from notes where pending_contribution_id is null"))[0]?.n ?? 0;
  if (existing.length > MASS_REMOVAL_MIN && existing.length > total * MASS_REMOVAL_SHARE && body.confirm !== true) {
    return { ok: false, needsConfirmation: true, count: existing.length, total, removed: 0 };
  }
  let removed = 0;
  for (let i = 0; i < existing.length; i += 500) {
    removed += (await sql.query<{ path: string }>("delete from notes where pending_contribution_id is null and path in (select jsonb_array_elements_text($1::text::jsonb)) returning path", [jsonText(existing.slice(i, i + 500))])).length;
  }
  return { ok: true, needsConfirmation: false, count: existing.length, total, removed };
}
