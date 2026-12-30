import { createHash } from "node:crypto";
import type { Sql } from "./sql.js";
import { Policy, noteName, type CloudSettings } from "./settings.js";
import { json, noteByPath, resolveNote } from "./store.js";
import {
  capitalizedWords, exceeds, fold, pathKey, propertyValue, quoted, titleOf, trimAll, trimNewlines, withoutProperties, withoutSuffix, written,
} from "./text.js";
import type { Principal, ToolResult } from "./tools.js";

// The two tools that add to the workspace (`MCPToolbox.createNote`, `appendToNote`), for the cloud copy. They check what the Swift tools check, render the text the Swift tools
// would write, keep it as a contribution for the Mac to apply, and show it in the copy at once (marked, so the Mac's next upload never overwrites it).

export const KINDS = ["observation", "recommendation", "decision", "fact", "learning", "obstacle", "next_step"];
const RESERVED = new Set(["source", "kind", "contributed", "updated", "contribution_id", "connection"]);
/** More contributions than this waiting for the Mac, and a new one is refused: the free database cannot fill unnoticed. */
export const QUEUE_LIMIT = 200;
/** Tries of one contribution before it is `failed`, and when each next one is (minutes). */
export const MAX_ATTEMPTS = 5;
export const BACKOFF_MINUTES = [1, 5, 15, 60];

export const sha256 = (s: string) => createHash("sha256").update(s).digest("hex");
/** `MCPToolbox.bodyHash`: the hash of a note's text under its properties: what the person would have changed by editing the contribution. */
export const bodyHash = (text: string) => sha256(trimAll(withoutProperties(text)));

const failure = (message: string): ToolResult => ({ value: { error: message }, isError: true, summary: message });
const ok = (value: Record<string, unknown>, summary: string): ToolResult => ({ value, isError: false, summary });

export interface Contribution { source: string; kind?: string; key?: string; content: string }

/** `MCPToolbox.noteText`: a contribution as a note: its properties (who, what kind, when, which contribution), the text, and the notes it relates to. */
export function noteText(c: Contribution, connection: string, links: string[], extra: [string, string][], now: Date, timeZone: string, updated: Date | null, key: string | undefined, firstContributed?: string | null): string {
  const lines = ["---", `source: ${quoted(c.source)}`];
  if (c.kind) lines.push(`kind: ${c.kind}`);
  lines.push(`contributed: ${firstContributed ?? written(now, timeZone, true)}`);
  if (updated) lines.push(`updated: ${written(updated, timeZone, true)}`);
  if (key) lines.push(`contribution_id: ${quoted(key)}`);
  lines.push(`connection: ${quoted(connection)}`);
  for (const [k, v] of extra) lines.push(`${k}: ${quoted(v)}`);
  lines.push("---");
  let text = lines.join("\n") + "\n\n" + trimAll(c.content) + "\n";
  if (links.length) text += "\n## Related\n\n" + links.map((l) => `- ${l}`).join("\n") + "\n";
  return text;
}

/** `MCPToolbox.section`: what is appended to a note: a heading naming who and when, then the text. */
export function section(c: Contribution, now: Date, timeZone: string): string {
  const label = c.kind ? capitalizedWords(c.kind.replaceAll("_", " ")) : "Note";
  return `## ${label} from ${c.source}, ${written(now, timeZone, false)}\n\n` + trimAll(c.content) + "\n";
}

export interface ContributionRow {
  contribution_id: string; tool: string; source: string; connection: string; status: string; op: Record<string, any>; path: string; body_sha: string;
  attempts: number; last_error: string | null; created_at: Date; applied_at: Date | null; retry_after: Date | null;
}
export const COLUMNS = "contribution_id, tool, source, connection, status, op, path, body_sha, attempts, last_error, created_at, applied_at, retry_after";

export const syncPending = (what: string) => ({ sync: "pending", message: `${what} appears in the workspace when NoahOS next runs on the Mac. It can already be read here.` });

// MARK: The copy shows what is waiting

/** Puts a new note in the copy, marked as made by `cid`, under the first name that is free (“Name”, “Name 2”…, as the workspace would name it). Null if 200 names are taken. */
export async function stageCreate(sql: Sql, now: Date, cid: string, title: string, folder: string, text: string, linksTo: string[] = []): Promise<{ path: string; madeTitle: string; nameFree: boolean } | null> {
  const sha = sha256(text);
  for (let n = 1; n <= 200; n++) {
    const name = n === 1 ? title : `${title} ${n}`;
    const path = folder ? `${folder}/${name}.md` : `${name}.md`;
    if ((await sql.query("select 1 from notes where path_key = $1", [pathKey(withoutSuffix(path))])).length) continue;
    const free = ((await sql.query<{ n: number }>("select count(*)::int as n from notes where title_key = $1", [pathKey(name)]))[0]?.n ?? 0) === 0;
    const done = await sql.query(
      `insert into notes (path, sha, title, title_key, path_key, folder, folder_key, modified, created, body, title_folded, body_folded, linked_from, links_hash, pending_contribution_id)
       values ($1, $2, $3, $4, $5, $6, $7, $8::timestamptz, $8::timestamptz, $9, $10, $11, '{}', '', $12) on conflict do nothing returning path`,
      [path, sha, name, pathKey(name), pathKey(withoutSuffix(path)), folder, pathKey(folder), now.toISOString(), text, fold(name), fold(text), cid]);
    if (done.length) {
      // The notes it relates to show it as linking to them, as the Mac's index will.
      for (const target of linksTo) {
        const row = (await sql.query<{ linked_from: string[] }>("select linked_from from notes where path = $1", [target]))[0];
        if (!row || row.linked_from.includes(path)) continue;
        const linked = [...row.linked_from, path].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
        await sql.query("update notes set linked_from = array(select jsonb_array_elements_text($2::text::jsonb)) where path = $1", [target, json(linked)]);
      }
      return { path, madeTitle: name, nameFree: free };
    }
  }
  return null;
}

/** The note's text in the copy with `addition` at its end, marked as changed by `cid`. Retried if another contribution changed the note meanwhile. Null if the note is not in the copy. */
export async function stageAppend(sql: Sql, now: Date, cid: string, path: string, addition: string): Promise<{ sha: string } | null> {
  for (let tries = 0; tries < 5; tries++) {
    const row = (await sql.query<{ sha: string; body: string }>("select sha, body from notes where path = $1", [path]))[0];
    if (!row) return null;
    const body = trimNewlines(row.body) + "\n\n" + addition;
    const sha = sha256(body);
    const done = await sql.query("update notes set body = $2, sha = $3, body_folded = $4, modified = $5::timestamptz, pending_contribution_id = $6, synced_at = now() where path = $1 and sha = $7 returning path",
      [path, body, sha, fold(body), now.toISOString(), cid, row.sha]);
    if (done.length) return { sha };
  }
  return null;
}

/** A replacement of the AI's own text, shown in the copy at once. A note another contribution is waiting on is left as it is. */
export async function stageReplace(sql: Sql, now: Date, cid: string, path: string, text: string): Promise<void> {
  await sql.query("update notes set body = $2, sha = $3, body_folded = $4, modified = $5::timestamptz, pending_contribution_id = $6, synced_at = now() where path = $1 and pending_contribution_id is null",
    [path, text, sha256(text), fold(text), now.toISOString(), cid]);
}

// MARK: The tools

export class Contributor {
  constructor(private sql: Sql, private settings: CloudSettings, private now: () => Date) {}
  private get policy() { return new Policy(this.settings); }
  private get tz() { return this.settings.timeZone; }

  /** The fields both tools share, checked (`MCPToolbox.contribution`). */
  private parse(args: Record<string, unknown>): { c: Contribution } | { error: ToolResult } {
    const content = typeof args.content === "string" ? args.content : undefined;
    if (content === undefined || !trimAll(content)) return { error: failure("`content` is needed.") };
    if (exceeds(content, 100_000)) return { error: failure("`content` is too long (100,000 characters at most).") };
    const source = typeof args.source === "string" ? trimAll(args.source) : "";
    if (!source || exceeds(source, 60) || source.includes("\n")) return { error: failure("`source` is needed: the name of the AI tool you are, such as “ChatGPT” or “Claude”.") };
    let kind: string | undefined;
    if (typeof args.kind === "string" && args.kind) {
      if (!KINDS.includes(args.kind)) return { error: failure(`\`kind\` must be one of ${KINDS.join(", ")}.`) };
      kind = args.kind;
    }
    let key: string | undefined;
    if (typeof args.contribution_id === "string" && trimAll(args.contribution_id)) {
      const raw = trimAll(args.contribution_id);
      if (exceeds(raw, 200) || raw.includes("\n")) return { error: failure("`contribution_id` is too long or has more than one line.") };
      key = raw;
    }
    return { c: { source, kind, key, content } };
  }

  private async queueFull(): Promise<boolean> {
    const n = (await this.sql.query<{ n: number }>("select count(*)::int as n from contributions where status in ('pending', 'retry')"))[0]?.n ?? 0;
    return n >= QUEUE_LIMIT;
  }

  private async insert(id: string, tool: string, c: Contribution, connection: string, op: Record<string, unknown>, path: string, bodySha: string): Promise<boolean> {
    const done = await this.sql.query(
      `insert into contributions (contribution_id, tool, source, connection, status, op, path, body_sha, created_at)
       values ($1, $2, $3, $4, 'pending', $5::text::jsonb, $6, $7, $8::timestamptz) on conflict (contribution_id) do nothing returning contribution_id`,
      [id, tool, c.source, connection, json(op), path, bodySha, this.now().toISOString()]);
    return done.length > 0;
  }

  private async earlier(key: string): Promise<ContributionRow | undefined> {
    return (await this.sql.query<ContributionRow>(`select ${COLUMNS} from contributions where contribution_id = $1`, [key]))[0];
  }

  // MARK: create_note

  async create(args: Record<string, unknown>, principal: Principal): Promise<ToolResult> {
    const parsed = this.parse(args);
    if ("error" in parsed) return parsed.error;
    const c = parsed.c;
    const named = noteName(typeof args.title === "string" ? args.title : "");
    if ("problem" in named) return failure(`\`title\` is not a name a note can have: ${named.problem}`);
    const title = named.name;
    const requested = typeof args.folder === "string" ? args.folder : undefined;
    const policy = this.policy;
    const existing = (await this.sql.query<{ folder: string }>("select distinct folder from notes where folder <> ''")).map((r) => r.folder).sort();
    const folder = policy.writableFolder(requested, existing);
    if (folder === null) return failure(`“${requested ?? ""}” is not a folder you may write in. Leave \`folder\` out to use the inbox.`);
    if (!policy.inCloudScope(`${folder}/${title}.md`)) {
      return failure("That folder is not part of the copy of the notes kept in the cloud, so nothing was written. Leave `folder` out to use the inbox, or ask the person to include the folder in the cloud copy.");
    }
    const onDuplicate = typeof args.on_duplicate === "string" ? args.on_duplicate : "skip";
    if (!["skip", "update"].includes(onDuplicate)) return failure("`on_duplicate` must be `skip` or `update`.");

    const extra: [string, string][] = [];
    if (args.properties && typeof args.properties === "object" && !Array.isArray(args.properties)) {
      const given = Object.entries(args.properties as Record<string, unknown>);
      if (given.length > 10) return failure("`properties` can have 10 entries at most.");
      for (const [key, value] of given.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))) {
        if (!/^[A-Za-z][A-Za-z0-9_-]{0,39}$/.test(key) || RESERVED.has(key.toLowerCase())) return failure(`“${key}” can’t be a property name here.`);
        if (typeof value !== "string" || exceeds(value, 500)) return failure(`The property “${key}” must be text of 500 characters or less.`);
        extra.push([key, value.replaceAll("\n", " ")]);
      }
    }
    const links: string[] = [], unresolved: string[] = [], linkIds: string[] = [];
    const related = Array.isArray(args.related) ? args.related.filter((x): x is string => typeof x === "string").slice(0, 20) : [];
    for (const raw of related) {
      let target = trimAll(raw);
      if (target.startsWith("[[") && target.endsWith("]]")) target = target.slice(2, -2);
      const id = await resolveNote(this.sql, target);
      if (id && policy.canRead(id)) { links.push(await this.link(id)); linkIds.push(id); } else unresolved.push(raw);
    }

    const key = c.key ?? "content:" + sha256(title + "\n" + c.content);
    const earlier = await this.earlier(key);
    if (earlier) return this.duplicate(earlier, onDuplicate === "update" && c.key !== undefined, c, extra, links, principal);
    if (await this.queueFull()) return failure(`${QUEUE_LIMIT} contributions are waiting for NoahOS to run on the Mac, so nothing more can be added until it has. Try again later.`);

    const now = this.now();
    const text = noteText(c, principal.label, links, extra, now, this.tz, null, c.key);
    const similar = (await this.sql.query<{ path: string }>("select path from notes where title_key = $1", [pathKey(title)])).map((r) => r.path).filter((p) => policy.canRead(p));
    if (!(await this.insert(key, "create_note", c, principal.label, { kind: "create", title, folder, text }, "", bodyHash(text)))) {
      const raced = await this.earlier(key);
      if (raced) return this.duplicate(raced, false, c, extra, links, principal);
      return failure("The contribution could not be saved. Try again.");
    }
    const staged = await stageCreate(this.sql, now, key, title, folder, text, linkIds);
    if (!staged) {
      await this.sql.query("delete from contributions where contribution_id = $1", [key]);
      return failure(`“${title}” already exists in that folder.`);
    }
    await this.sql.query("update contributions set path = $2 where contribution_id = $1", [key, staged.path]);

    const value: Record<string, unknown> = {
      status: "created", path: staged.path, link: staged.nameFree && this.settings.namesComplete ? `[[${staged.madeTitle}]]` : `[[${withoutSuffix(staged.path)}]]`, version: sha256(text),
      ...syncPending("The note"),
    };
    if (similar.length) value.similar_notes = similar;
    if (unresolved.length) value.unresolved_related = unresolved;
    return ok(value, `created ${staged.path}`);
  }

  /** `MCPToolbox.link(to:)`: `[[Name]]` if the name is the note's alone, else its path. A copy that does not hold the whole workspace cannot know the name is alone, so it writes the path, which is always right. */
  private async link(id: string): Promise<string> {
    if (!this.settings.namesComplete) return `[[${withoutSuffix(id)}]]`;
    const note = await noteByPath(this.sql, id);
    const title = note?.title ?? titleOf(id);
    const n = (await this.sql.query<{ n: number }>("select count(*)::int as n from notes where title_key = $1", [pathKey(title)]))[0]?.n ?? 0;
    return n === 1 ? `[[${title}]]` : `[[${withoutSuffix(id)}]]`;
  }

  /** `MCPToolbox.duplicate`: the answer to a contribution that was made before. Nothing is written unless it asked to `update` a note of its own that the person has not edited. */
  private async duplicate(earlier: ContributionRow, replacing: boolean, c: Contribution, extra: [string, string][], links: string[], principal: Principal): Promise<ToolResult> {
    const plain = (message: string) => ok({ status: "duplicate", path: earlier.path, message }, `duplicate ${earlier.path}`);
    const note = earlier.path ? await noteByPath(this.sql, earlier.path) : undefined;
    if (!note) {
      if (["applied", "dismissed"].includes(earlier.status)) {
        return ok({ status: "duplicate", path: earlier.path, note_deleted: true, message: "This was contributed before, and the note has since been removed, so it was not made again." }, `duplicate (removed) ${earlier.path}`);
      }
      return plain("This was already contributed, so nothing was written.");
    }
    if (!replacing || earlier.tool !== "create_note") return plain("This was already contributed, so nothing was written.");
    const now = this.now();

    if (earlier.status === "pending" || earlier.status === "retry") {
      // Not on the Mac yet: the text waiting there is what is replaced.
      const old = String(earlier.op.text ?? "");
      const text = noteText(c, principal.label, links, extra, now, this.tz, now, c.key, propertyValue(old, "contributed"));
      if (text === old) return plain("This was already contributed, so nothing was written.");
      // Its place in the queue is kept (what was added to the note after it must still come after it), and so is the time the Mac checks its ledger against.
      const done = await this.sql.query("update contributions set op = $2::text::jsonb, body_sha = $3 where contribution_id = $1 and status in ('pending', 'retry') returning contribution_id",
        [earlier.contribution_id, json({ ...earlier.op, text }), bodyHash(text)]);
      if (!done.length) return failure("The note was being added to the workspace as this arrived. Try again.");
      await this.sql.query("update notes set body = $2, sha = $3, body_folded = $4, modified = $5::timestamptz where path = $1 and pending_contribution_id = $6",
        [earlier.path, text, sha256(text), fold(text), now.toISOString(), earlier.contribution_id]);
      return ok({ status: "updated", path: earlier.path, version: sha256(text), ...syncPending("The updated note") }, `updated ${earlier.path}`);
    }
    if (earlier.status !== "applied" && earlier.status !== "skipped_edited") return plain("This was already contributed, so nothing was written.");

    const pendingElsewhere = (await this.sql.query<{ p: string | null }>("select pending_contribution_id as p from notes where path = $1", [earlier.path]))[0]?.p;
    if (pendingElsewhere) return failure("Another contribution to this note is waiting to be added to the workspace, so it was left as it is. Try again after NoahOS has run on the Mac.");
    const current = note.body;
    if (bodyHash(current) !== earlier.body_sha) {
      return ok({ status: "duplicate", path: earlier.path, edited_by_person: true, message: "The note has been edited since it was contributed, so it was left as it is." }, `duplicate (edited) ${earlier.path}`);
    }
    const text = noteText(c, principal.label, links, extra, now, this.tz, now, c.key, propertyValue(current, "contributed"));
    if (text === current) return plain("This was already contributed, so nothing was written.");
    const op = { kind: "replace", path: earlier.path, text, expectBodySha: earlier.body_sha };
    const queued = await this.sql.query(
      "update contributions set status = 'pending', op = $2::text::jsonb, body_sha = $3, attempts = 0, last_error = null, retry_after = null, applied_at = null, created_at = $6::timestamptz where contribution_id = $1 and status = $4 and body_sha = $5 returning contribution_id",
      [earlier.contribution_id, json(op), bodyHash(text), earlier.status, earlier.body_sha, now.toISOString()]);
    if (!queued.length) return failure("This contribution was being changed as this arrived. Try again.");
    await stageReplace(this.sql, now, earlier.contribution_id, earlier.path, text);
    return ok({ status: "updated", path: earlier.path, version: sha256(text), ...syncPending("The updated note") }, `updated ${earlier.path}`);
  }

  // MARK: append_to_note

  async append(args: Record<string, unknown>, principal: Principal): Promise<ToolResult> {
    const parsed = this.parse(args);
    if ("error" in parsed) return parsed.error;
    const c = parsed.c;
    const path = typeof args.path === "string" ? args.path : "";
    if (!path) return failure("`path` is needed.");
    const policy = this.policy;
    const id = await resolveNote(this.sql, path);
    if (!id || !policy.canRead(id)) return failure(`There is no note “${path}” that you may read.`);
    if (!policy.canWrite(id)) return failure(`You may not add to “${id}”. Use create_note to put what you have in the inbox.`);

    const key = c.key ?? "append:" + sha256(id + "\n" + c.content);
    const dupe = (earlierPath: string) => ok({ status: "duplicate", path: earlierPath, message: "This was already added, so nothing was written." }, `duplicate ${earlierPath}`);
    const earlier = await this.earlier(key);
    if (earlier) return dupe(earlier.path);
    const note = await noteByPath(this.sql, id);
    if (!note) return failure(`“${id}” could not be read.`);
    const expected = typeof args.expected_version === "string" ? args.expected_version : "";
    if (expected && expected !== note.sha) return failure("The note has changed since you read it. Read it again and decide what to add.");
    if (note.body.includes(trimAll(c.content))) {
      return ok({ status: "duplicate", path: id, message: "That text is already in the note, so nothing was added." }, `duplicate ${id}`);
    }
    if (await this.queueFull()) return failure(`${QUEUE_LIMIT} contributions are waiting for NoahOS to run on the Mac, so nothing more can be added until it has. Try again later.`);

    const now = this.now();
    const text = section(c, now, this.tz);
    const op = { kind: "append", path: id, section: text, expectedSha: expected || null };
    if (!(await this.insert(key, "append_to_note", c, principal.label, op, id, sha256(text)))) {
      const raced = await this.earlier(key);
      return dupe(raced?.path ?? id);
    }
    const staged = await stageAppend(this.sql, now, key, id, text);
    return ok({ status: "appended", path: id, version: staged?.sha ?? sha256(trimNewlines(note.body) + "\n\n" + text), ...syncPending("The addition") }, `appended to ${id}`);
  }
}
