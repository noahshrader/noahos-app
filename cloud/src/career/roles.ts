import type { Sql } from "../sql.js";
import { json as jsonText } from "../store.js";

// What the apps do with the roles (`/api/sync/career-roles`, `career-seen`, `career-act`, `career-delete`). Save and Dismiss are personal organisation inside NoahOS only: they are kept on the
// role's row, so the Mac and the phone agree, and they touch no outside site. A dismissed role never comes back while the row is kept (it is dropped 90 days after it was last seen).

export const FILTERS = ["new", "open", "saved", "dismissed"] as const;
export type Filter = (typeof FILTERS)[number];
export const USER_STATES = ["open", "saved", "dismissed"] as const;
export type UserState = (typeof USER_STATES)[number];

/** One role as the apps are given it: everything a card says, and nothing of how it was found. */
export interface Role {
  id: string;
  type: "job" | "signal";
  company: string;
  title: string;
  url: string;
  applyUrl: string | null;
  location: string;
  eligibility: "eligible" | "unclear" | "excluded";
  salaryText: string | null;
  postedAt: string | null;
  firstSeenAt: string;
  priority: "High" | "Medium" | "Low" | null;
  /** The model's reading; null until it has read the role (then the priority is the rules'). */
  fitSummary: string | null;
  caveats: string | null;
  /** No longer on its board: a saved role stays, marked so. */
  listed: boolean;
  seen: boolean;
  userState: UserState;
}

export interface RoleCounts { new: number; open: number; saved: number; dismissed: number }

const LIMIT = 200;
const MAX_SEARCH = 100;
const MAX_IDS = 500;

const WHERE: Record<Filter, string> = {
  new: "status = 'open' and user_state = 'open' and seen_at is null",
  open: "status = 'open' and user_state = 'open'",
  saved: "user_state = 'saved'",
  dismissed: "user_state = 'dismissed'",
};

interface Row {
  id: string; type: "job" | "signal"; company: string; title: string; url: string; apply_url: string | null; location_text: string | null; remote_eligibility: Role["eligibility"] | null;
  salary_text: string | null; posted_at: Date | string | null; first_seen_at: Date | string; priority: Role["priority"]; fit_summary: string | null; caveats: string | null;
  status: string; seen_at: Date | string | null; user_state: UserState;
}

const iso = (d: Date | string | null): string | null => (d ? new Date(d).toISOString() : null);

const toRole = (r: Row): Role => ({
  id: r.id, type: r.type, company: r.company, title: r.title, url: r.url, applyUrl: r.apply_url, location: r.location_text ?? "", eligibility: r.remote_eligibility ?? "unclear",
  salaryText: r.salary_text, postedAt: iso(r.posted_at), firstSeenAt: iso(r.first_seen_at)!, priority: r.priority, fitSummary: r.fit_summary, caveats: r.caveats,
  listed: r.status === "open", seen: r.seen_at !== null, userState: r.user_state,
});

export const isFilter = (v: unknown): v is Filter => typeof v === "string" && (FILTERS as readonly string[]).includes(v);

export async function countRoles(sql: Sql): Promise<RoleCounts> {
  const [c] = await sql.query<RoleCounts>(
    `select count(*) filter (where ${WHERE.new})::int as new, count(*) filter (where ${WHERE.open})::int as open,
            count(*) filter (where ${WHERE.saved})::int as saved, count(*) filter (where ${WHERE.dismissed})::int as dismissed from career_opportunities`);
  return c ?? { new: 0, open: 0, saved: 0, dismissed: 0 };
}

/** The roles under a filter, the strongest first (High, Medium, Low, not yet read), then the newest; with the counts of every filter, so a badge and a tab agree. */
export async function listRoles(sql: Sql, body: Record<string, unknown>): Promise<{ roles: Role[]; counts: RoleCounts }> {
  const filter = isFilter(body.filter) ? body.filter : "new";
  const search = typeof body.search === "string" ? body.search.trim().slice(0, MAX_SEARCH) : "";
  const params: unknown[] = [LIMIT];
  let where = WHERE[filter];
  if (search) {
    params.push(`%${search.replace(/[\\%_]/g, (c) => "\\" + c)}%`);
    where += " and (company ilike $2 or title ilike $2 or coalesce(fit_summary, '') ilike $2)";
  }
  const rows = await sql.query<Row>(
    `select id, type, company, title, url, apply_url, location_text, remote_eligibility, salary_text, posted_at, first_seen_at, priority, fit_summary, caveats, status, seen_at, user_state
     from career_opportunities where ${where}
     order by case priority when 'High' then 0 when 'Medium' then 1 when 'Low' then 2 else 3 end, first_seen_at desc, id limit $1`, params);
  return { roles: rows.map(toRole), counts: await countRoles(sql) };
}

const ids = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string" && x.length <= 300).slice(0, MAX_IDS) : []);

/** The roles that were on the screen when the person left the page: seen, in the cloud, so the badge and the New filter agree on every device. */
export async function markSeen(sql: Sql, body: Record<string, unknown>, now: Date): Promise<RoleCounts> {
  const list = ids(body.ids);
  if (list.length > 0) {
    await sql.query("update career_opportunities set seen_at = $2 where seen_at is null and id in (select jsonb_array_elements_text($1::text::jsonb))", [jsonText(list), now.toISOString()]);
  }
  return countRoles(sql);
}

/** Save, Dismiss, or put back (open). Acting on a role also marks it seen. Null when there is no such role. */
export async function setUserState(sql: Sql, body: Record<string, unknown>, now: Date): Promise<{ role: Role; counts: RoleCounts } | null> {
  const state = body.state;
  if (typeof body.id !== "string" || typeof state !== "string" || !(USER_STATES as readonly string[]).includes(state)) return null;
  const rows = await sql.query<Row>(
    `update career_opportunities set user_state = $2, seen_at = coalesce(seen_at, $3) where id = $1
     returning id, type, company, title, url, apply_url, location_text, remote_eligibility, salary_text, posted_at, first_seen_at, priority, fit_summary, caveats, status, seen_at, user_state`,
    [body.id, state, now.toISOString()]);
  return rows[0] ? { role: toRole(rows[0]), counts: await countRoles(sql) } : null;
}

/** Deletes what discovery found: the roles and what each source last said. The profile stays (the app holds it), and so does the month's use of the model (it is the bill). */
export async function deleteCareerData(sql: Sql): Promise<{ deleted: number }> {
  const rows = await sql.query<{ id: string }>("delete from career_opportunities returning id");
  await sql.query("delete from career_sources");
  return { deleted: rows.length };
}
