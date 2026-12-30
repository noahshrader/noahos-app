import type { Sql } from "./sql.js";
import { Policy, parseSettings, type CloudSettings } from "./settings.js";
import { pathKey } from "./text.js";

export interface Config {
  enabled: boolean;
  settings: CloudSettings;
  deviceTokenHash: string | null;
}

export async function loadConfig(sql: Sql): Promise<Config> {
  const rows = await sql.query<{ enabled: boolean; settings: unknown; device_token_hash: string | null }>(
    "select enabled, settings, device_token_hash from config where id = 1");
  const row = rows[0];
  if (!row) return { enabled: false, settings: parseSettings({}), deviceTokenHash: null };
  return { enabled: row.enabled, settings: parseSettings(row.settings), deviceTokenHash: row.device_token_hash };
}

/** Arrays go to the database as JSON text, so that no driver has to guess an array type. */
export const json = (value: unknown): string => JSON.stringify(value);

export interface NoteRow {
  path: string;
  title: string;
  folder: string;
  modified: Date;
  sha: string;
  body: string;
  linked_from: string[];
}

/** A SQL condition (and its parameters) for the notes a policy lets a connection read. Notes in the table already have valid paths. */
export function readFilter(policy: Policy, params: unknown[]): string {
  if (policy.readsEverything) return "true";
  const keys = policy.readableFolders.map(pathKey);
  if (keys.length === 0) return "false";
  const clauses = keys.map((key) => {
    params.push(key);
    const n = params.length;
    return `(folder_key = $${n} or starts_with(folder_key, $${n} || '/'))`;
  });
  return `(${clauses.join(" or ")})`;
}

/** A condition for notes in `folder` (as given) or below it. */
export function withinFilter(folder: string, params: unknown[]): string {
  params.push(pathKey(folder));
  const n = params.length;
  return `(folder_key = $${n} or starts_with(folder_key, $${n} || '/'))`;
}

export async function noteByPath(sql: Sql, path: string): Promise<NoteRow | undefined> {
  const rows = await sql.query<NoteRow>("select path, title, folder, modified, sha, body, linked_from from notes where path = $1", [path]);
  return rows[0];
}

/** `MCPToolbox.resolve`: the note a path or a name stands for (`WorkspaceIndex.resolveNote` from the workspace's root): a path, a path without `.md`, a path ending, or a name. */
export async function resolveNote(sql: Sql, raw: string): Promise<string | undefined> {
  const trimmed = raw.replace(/^[\s\u0085\u2028\u2029]+|[\s\u0085\u2028\u2029]+$/g, "");
  const exact = await sql.query<{ path: string }>("select path from notes where path = any(array[$1, $2]::text[]) order by (path = $1) desc limit 1", [trimmed, trimmed + ".md"]);
  if (exact[0]) return exact[0].path;
  let key = pathKey(trimmed);
  if (key.toLowerCase().endsWith(".md")) key = key.slice(0, -3);
  while (key.startsWith("/")) key = key.slice(1);
  if (!key) return undefined;
  const byPath = await sql.query<{ path: string }>("select path from notes where path_key = $1 limit 1", [key]);
  if (byPath[0]) return byPath[0].path;
  const name = key.split("/").pop() ?? key;
  let candidates = (await sql.query<{ path: string }>("select path from notes where title_key = $1", [name])).map((r) => r.path);
  if (key.includes("/")) candidates = candidates.filter((p) => stripMd(pathKey(p)).endsWith("/" + key));
  if (candidates.length <= 1) return candidates[0];
  const beside = candidates.filter((p) => !p.includes("/")); // resolved from the workspace's root: a note at the root is "beside" it
  if (beside.length === 1) return beside[0];
  const depth = (p: string) => p.split("/").length;
  const shallowest = Math.min(...candidates.map(depth));
  const nearest = candidates.filter((p) => depth(p) === shallowest);
  return nearest.length === 1 ? nearest[0] : undefined; // a tie is ambiguous: never guessed
}

const stripMd = (s: string) => (s.endsWith(".md") ? s.slice(0, -3) : s);
