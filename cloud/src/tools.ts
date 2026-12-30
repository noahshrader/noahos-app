import type { Sql } from "./sql.js";
import { Policy, validFolder, type CloudSettings } from "./settings.js";
import { noteByPath, readFilter, resolveNote, withinFilter, json } from "./store.js";
import { Contributor, KINDS } from "./contributions.js";
import { cut, fold, naturalCompare, pathKey, prettyText, snippet, timestamp, titleOf, trimAll, weekday, withoutProperties, words } from "./text.js";

export interface Principal {
  label: string;
  scope: "read" | "contribute";
  /** The client identifier the sign-in token names (a public identifier: a URL or an id the provider made), which `label` is made from. */
  client?: string;
}

export interface ToolResult {
  value: Record<string, unknown>;
  isError: boolean;
  summary: string;
}

const failure = (message: string): ToolResult => ({ value: { error: message }, isError: true, summary: message });
const ok = (value: Record<string, unknown>, summary: string): ToolResult => ({ value, isError: false, summary });

export interface ToolDefinition {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  readOnly: boolean;
}

const schema = (properties: Record<string, unknown>, required: string[] = []) => ({ type: "object", properties, required, additionalProperties: false });

/** The read tools, word for word as `MCPToolbox.readTools` has them. */
export const readTools: ToolDefinition[] = [
  {
    name: "get_instructions", title: "Get NoahOS instructions", readOnly: true,
    description: "How to work with NoahOS: the person's own principles for what to read, what to contribute and how. Call this first in any conversation that will read from or add to NoahOS. With a topic, returns the instructions for that workflow (the topics are listed in the answer and in get_context).",
    inputSchema: schema({ topic: { type: "string", description: "A workflow, as listed in `topics` (for example \"Goals review\"). Leave out for the general instructions." } }),
  },
  {
    name: "get_context", title: "Get NoahOS context", readOnly: true,
    description: "Where things stand: today's date, what you may read and write, the instruction topics and what was contributed lately. Call this at the start, after get_instructions.",
    inputSchema: schema({}),
  },
  {
    name: "search_notes", title: "Search notes", readOnly: true,
    description: "Searches the notes you may read, by title and text: every word must match. Returns each note's path, title, date and the text around the match. Search before you create anything, to avoid repeating what is there.",
    inputSchema: schema({
      query: { type: "string", description: "Words to find. All must match." },
      folder: { type: "string", description: "Only notes in this folder and below." },
      limit: { type: "integer", description: "How many to return, 1 to 25. Default 10." },
    }, ["query"]),
  },
  {
    name: "list_notes", title: "List notes", readOnly: true,
    description: "With no folder, lists the folders you may read and how many notes each holds. With a folder, lists its notes (and the notes below it), newest first.",
    inputSchema: schema({
      folder: { type: "string", description: "A folder from the list of folders." },
      limit: { type: "integer", description: "How many to return, 1 to 100. Default 50." },
      offset: { type: "integer", description: "How many to skip, to see more." },
    }),
  },
  {
    name: "read_note", title: "Read a note", readOnly: true,
    description: "Reads a note: its text as written (with its properties), when it changed, a version to pass back when appending, and the notes that link to it.",
    inputSchema: schema({
      path: { type: "string", description: "The note's path, as search_notes and list_notes give it." },
      max_chars: { type: "integer", description: "Where to cut a long note. Default 40000." },
    }, ["path"]),
  },
];

export function toolJSON(t: ToolDefinition) {
  return {
    name: t.name, title: t.title, description: t.description, inputSchema: t.inputSchema,
    annotations: { title: t.title, readOnlyHint: t.readOnly, destructiveHint: false, idempotentHint: true, openWorldHint: false },
  };
}

/** The tools that add to the workspace, word for word as `MCPToolbox.writeTools` has them. */
export const writeTools: ToolDefinition[] = [
  {
    name: "create_note", title: "Create a note", readOnly: false,
    description: "Adds a new note to the person's inbox, with where it came from. Use this for anything you contribute unless the person asked you to put it in a particular place (then pass `folder`, which must be one you may write in). It never changes an existing note. Give a `contribution_id` that stays the same for the same contribution (a scheduled review of one week always uses the same id), so that doing it twice adds nothing twice. If the same contribution was already made, the answer says so and nothing is written.",
    inputSchema: schema({
      title: { type: "string", description: "The note's name. Short and specific." },
      content: { type: "string", description: "The note's text, in Markdown. Do not repeat the title as a heading." },
      source: { type: "string", description: "Which AI tool you are, for example \"ChatGPT\" or \"Claude\"." },
      kind: { type: "string", enum: KINDS, description: "What this is: an observation (what you saw), a recommendation (what you suggest), a decision (what the person decided), a fact (established, say how you know), a learning, an obstacle or a next step." },
      contribution_id: { type: "string", description: "A stable key for this contribution, for example \"goals-review/2026-W51\"." },
      related: { type: "array", items: { type: "string" }, description: "Notes this relates to, by path or name: they are linked from the note." },
      properties: { type: "object", additionalProperties: { type: "string" }, description: "More properties for the note's header, such as {\"goal\": \"Health\"}." },
      folder: { type: "string", description: "Only if the person asked you to put the note in a particular folder." },
      on_duplicate: { type: "string", enum: ["skip", "update"], description: "If this contribution_id was used before: `skip` (default) leaves the note; `update` replaces your own text in it, unless the person has edited it." },
    }, ["title", "content", "source"]),
  },
  {
    name: "append_to_note", title: "Add to a note", readOnly: false,
    description: "Adds a dated section at the end of an existing note. Only for notes you may write in, and only when the person asked you to add to a note: otherwise use create_note. It never changes what is already in the note. Give a `contribution_id` to make repeating it harmless.",
    inputSchema: schema({
      path: { type: "string", description: "The note's path." },
      content: { type: "string", description: "What to add, in Markdown." },
      source: { type: "string", description: "Which AI tool you are." },
      kind: { type: "string", enum: KINDS, description: "What this is, as for create_note." },
      contribution_id: { type: "string", description: "A stable key for this contribution." },
      expected_version: { type: "string", description: "The version read_note gave, to be sure the note has not changed since you read it." },
    }, ["path", "content", "source"]),
  },
];

export function toolsFor(scope: Principal["scope"]): ToolDefinition[] {
  return scope === "contribute" ? [...readTools, ...writeTools] : readTools;
}

// MARK: Instructions (`MCPInstructions`)

export const GENERAL_TITLE = "General";

export function summary(general: string): string {
  const limit = 6000;
  const chars = Array.from(general);
  const text = chars.length > limit ? chars.slice(0, limit).join("") + "\n\n…" : general;
  return text + "\n\nCall `get_instructions` for the instructions for a particular workflow.";
}

interface Topic { title: string; path: string }

export class Toolbox {
  constructor(private sql: Sql, private settings: CloudSettings, private now: () => Date) {}

  private get policy() { return new Policy(this.settings); }

  // MARK: Instructions

  async topics(): Promise<Topic[]> {
    const folder = validFolder(this.settings.instructionsFolder);
    if (!folder) return [];
    const rows = await this.sql.query<Topic>("select title, path from notes where folder = $1 and title_key <> $2", [folder, pathKey(GENERAL_TITLE)]);
    return rows.sort((a, b) => naturalCompare(a.title, b.title));
  }

  private async body(path: string): Promise<string | undefined> {
    const note = await noteByPath(this.sql, path);
    return note ? trimAll(withoutProperties(note.body)) : undefined;
  }

  async general(): Promise<string> {
    const folder = validFolder(this.settings.instructionsFolder);
    if (folder) {
      const rows = await this.sql.query<{ path: string }>("select path from notes where folder = $1 and title_key = $2 limit 1", [folder, pathKey(GENERAL_TITLE)]);
      const text = rows[0] ? await this.body(rows[0].path) : undefined;
      if (text !== undefined) return text;
    }
    return this.settings.defaultInstructions || "# How to work with NoahOS\n\nRead with get_context, search_notes, list_notes and read_note.";
  }

  async topic(name: string): Promise<{ title: string; text: string } | undefined> {
    const key = (s: string) => pathKey(s).replaceAll("-", " ").replaceAll("_", " ");
    const match = (await this.topics()).find((t) => key(t.title) === key(name));
    if (!match) return undefined;
    const text = await this.body(match.path);
    return text === undefined ? undefined : { title: match.title, text };
  }

  // MARK: Calling

  async call(name: string, args: Record<string, unknown>, principal: Principal): Promise<ToolResult> {
    if (!toolsFor(principal.scope).some((t) => t.name === name)) {
      const isWrite = writeTools.some((t) => t.name === name);
      return failure(isWrite ? "This connection can read but not contribute." : `There is no tool called “${name}”.`);
    }
    switch (name) {
      case "get_instructions": return this.getInstructions(args);
      case "get_context": return this.getContext(principal);
      case "search_notes": return this.searchNotes(args);
      case "list_notes": return this.listNotes(args);
      case "read_note": return this.readNote(args);
      case "create_note": return new Contributor(this.sql, this.settings, this.now).create(args, principal);
      case "append_to_note": return new Contributor(this.sql, this.settings, this.now).append(args, principal);
      default: return failure(`There is no tool called “${name}”.`);
    }
  }

  private async getInstructions(args: Record<string, unknown>): Promise<ToolResult> {
    const topics = await this.topics();
    const name = typeof args.topic === "string" ? trimAll(args.topic) : "";
    if (name) {
      const found = await this.topic(name);
      if (!found) return failure(`There are no instructions for “${name}”. The topics are: ${topics.map((t) => t.title).join(", ")}.`);
      return ok({ topic: found.title, instructions: found.text }, `instructions: ${found.title}`);
    }
    return ok({ instructions: await this.general(), topics: topics.map((t) => t.title) }, "instructions");
  }

  private async topFolders(): Promise<string[]> {
    const rows = await this.sql.query<{ top: string }>("select distinct split_part(folder, '/', 1) as top from notes where folder <> ''");
    return rows.map((r) => r.top).sort();
  }

  private async readableList(): Promise<string[]> {
    return this.policy.readsEverything ? this.topFolders() : this.policy.readableFolders;
  }

  /** The folders to offer for writing: those the person allowed (or, with everything open, the top-level folders), as far as the copy holds them. */
  private async writableList(): Promise<string[]> {
    const policy = this.policy;
    if (policy.writesEverything) return this.topFolders();
    return policy.writableFolders.filter((f) => policy.inCloudScope(`${f}/x.md`));
  }

  private async getContext(principal: Principal): Promise<ToolResult> {
    const policy = this.policy;
    const tz = this.settings.timeZone;
    const recent = await this.sql.query<{ path: string; source: string; created_at: Date }>(
      "select path, source, created_at from contributions where tool = 'create_note' and status in ('pending', 'retry', 'applied') order by created_at desc limit 200");
    const topics = (await this.topics()).map((t) => t.title);
    const now = this.now();
    return ok({
      now: timestamp(now, tz),
      weekday: weekday(now, tz),
      connection: principal.label,
      can_contribute: principal.scope === "contribute",
      read_everything: policy.readsEverything,
      write_everything: policy.writesEverything,
      readable_folders: await this.readableList(),
      writable_folders: await this.writableList(),
      inbox: policy.inbox,
      instruction_topics: topics,
      recent_contributions: recent.filter((r) => policy.canRead(r.path)).slice(0, 10).map((r) => ({ path: r.path, source: r.source, at: timestamp(new Date(r.created_at), tz) })),
    }, "context");
  }

  private async searchNotes(args: Record<string, unknown>): Promise<ToolResult> {
    const query = typeof args.query === "string" ? trimAll(args.query) : "";
    if (!query) return failure("`query` is needed.");
    const limit = Math.min(Math.max(asInt(args.limit) ?? 10, 1), 25);
    const policy = this.policy;
    const params: unknown[] = [];
    let folderClause = "true";
    if (typeof args.folder === "string" && args.folder) {
      const valid = validFolder(args.folder);
      if (!valid || !policy.canReadFolder(valid)) return failure(`“${args.folder}” is not a folder you may read.`);
      folderClause = withinFilter(valid, params);
    }
    const needles = words(query).map(fold);
    params.push(json(needles));
    const n = params.length;
    const readClause = readFilter(policy, params);
    params.push(limit);
    const rows = await this.sql.query<{ path: string; title: string; modified: Date; in_title: boolean; body: string | null }>(
      `with hits as (
         select path, title, modified, body_folded,
                (select bool_and(position(w in title_folded) > 0) from jsonb_array_elements_text($${n}::text::jsonb) w) as in_title,
                case when (select bool_and(position(w in title_folded) > 0) from jsonb_array_elements_text($${n}::text::jsonb) w) then null else body end as body
         from notes
         where ${readClause} and ${folderClause}
           and (select bool_and(position(w in title_folded) > 0 or position(w in body_folded) > 0) from jsonb_array_elements_text($${n}::text::jsonb) w)
       )
       select path, title, modified, in_title, body from hits order by in_title desc, modified desc limit $${params.length}`, params);
    const tz = this.settings.timeZone;
    const queryWords = words(query);
    const results = rows.map((r) => {
      const item: Record<string, unknown> = { path: r.path, title: r.title, modified: timestamp(new Date(r.modified), tz) };
      const s = !r.in_title && r.body !== null ? snippet(r.body, queryWords) : null;
      if (s) item.snippet = s;
      return item;
    });
    return ok({ results, count: results.length }, `search “${query}”: ${results.length}`);
  }

  private async listNotes(args: Record<string, unknown>): Promise<ToolResult> {
    const policy = this.policy;
    const raw = typeof args.folder === "string" ? args.folder : "";
    const tz = this.settings.timeZone;
    if (!raw) {
      const folders = [];
      for (const folder of await this.readableList()) {
        const params: unknown[] = [];
        const rows = await this.sql.query<{ n: number }>(`select count(*)::int as n from notes where ${withinFilter(folder, params)}`, params);
        folders.push({ path: folder, notes: rows[0]?.n ?? 0 });
      }
      return ok({ folders }, "list folders");
    }
    const folder = validFolder(raw);
    if (!folder || !policy.canReadFolder(folder)) return failure(`“${raw}” is not a folder you may read.`);
    const limit = Math.min(Math.max(asInt(args.limit) ?? 50, 1), 100);
    const offset = Math.max(asInt(args.offset) ?? 0, 0);
    const params: unknown[] = [];
    const within = withinFilter(folder, params);
    const total = (await this.sql.query<{ n: number }>(`select count(*)::int as n from notes where ${within}`, params))[0]?.n ?? 0;
    params.push(limit, offset);
    const rows = await this.sql.query<{ path: string; title: string; modified: Date }>(
      `select path, title, modified from notes where ${within} order by modified desc, path limit $${params.length - 1} offset $${params.length}`, params);
    const notes = rows.map((r) => ({ path: r.path, title: r.title, modified: timestamp(new Date(r.modified), tz) }));
    return ok({ notes, total, offset }, `list ${folder}: ${notes.length}`);
  }

  private async readNote(args: Record<string, unknown>): Promise<ToolResult> {
    const path = typeof args.path === "string" ? args.path : "";
    if (!path) return failure("`path` is needed.");
    const policy = this.policy;
    const id = await resolveNote(this.sql, path);
    if (!id || !policy.canRead(id)) return failure(`There is no note “${path}” that you may read.`);
    const note = await noteByPath(this.sql, id);
    if (!note) return failure(`“${path}” could not be read.`);
    const limit = Math.min(Math.max(asInt(args.max_chars) ?? 40000, 500), 100000);
    const [text, truncated] = cut(note.body, limit);
    return ok({
      path: id,
      title: note.title || titleOf(id),
      modified: timestamp(new Date(note.modified), this.settings.timeZone),
      version: note.sha,
      text,      // not `content`: ChatGPT reads a top-level `content` of a tool's JSON as its own wrapper and shows `{}`
      truncated,
      linked_from: note.linked_from.filter((p) => policy.canRead(p)),
    }, `read ${id}`);
  }
}

function asInt(v: unknown): number | undefined {
  return typeof v === "number" && Number.isFinite(v) && v === Math.round(v) ? v : undefined;
}

export { prettyText };
