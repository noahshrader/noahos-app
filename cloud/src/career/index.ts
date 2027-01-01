import type { Sql } from "../sql.js";
import { json as jsonText } from "../store.js";
import { modelStatus, type ModelStatus } from "./evaluate.js";
import { countRoles, type RoleCounts } from "./roles.js";
import { parseCareerSettings, type CareerSettings } from "./settings.js";

// Career Discovery's endpoints for the apps (`/api/sync/career-*`, the same device token and kill switch as the rest of the sync). Phase 1: the feature's switch and profile, and a status that
// says what the cloud holds of them. Discovery itself comes in later phases.

export interface CareerStatus {
  ok: true;
  enabled: boolean;
  /** When the cloud last took in the settings, or null if it never has. */
  updatedAt: string | null;
  /** When discovery last ran (Phase 2), or null. */
  lastRunAt: string | null;
  /** How many sources the profile reads. */
  watching: number;
  /** The model that reads roles: whether a key is set, this month's calls and estimated cost, and whether the provider has refused for the spend limit. */
  model: ModelStatus;
  /** Roles found that are still listed and not dismissed. */
  roles: number;
  /** Roles by filter, as the apps' tabs and badge show them; `counts.new` is the badge. */
  counts: RoleCounts;
  /** Each source's last check: empty until discovery has run. */
  sources: { kind: string; address: string; name: string; checkedAt: string | null; ok: boolean | null; error: string | null; listings: number }[];
}

/**
 * Takes in the settings the Mac pushed. While the feature is off the cloud keeps only that fact: the profile is cleared, so that a feature that is off holds nothing of the person's.
 */
export async function putCareerSettings(sql: Sql, body: Record<string, unknown>, model: string | null = null): Promise<CareerStatus> {
  const settings = parseCareerSettings(body.settings);
  const kept: CareerSettings | Record<string, never> = settings.enabled ? settings : {};
  await sql.query(
    "update career_config set enabled = $1, settings = $2::text::jsonb, updated_at = now() where id = 1",
    [settings.enabled, jsonText(kept)]);
  return careerStatus(sql, model);
}

export async function careerStatus(sql: Sql, model: string | null = null, now: Date = new Date()): Promise<CareerStatus> {
  const rows = await sql.query<{ enabled: boolean; settings: unknown; updated_at: Date | string }>(
    "select enabled, settings, updated_at from career_config where id = 1");
  const row = rows[0];
  const profile = parseCareerSettings(row?.settings);
  const checked = await sql.query<{ kind: string; address: string; name: string; last_checked_at: Date | string | null; ok: boolean | null; error: string | null; listings: number }>(
    "select kind, address, name, last_checked_at, ok, error, listings from career_sources order by name, address");
  const roles = await sql.query<{ n: number }>("select count(*)::int as n from career_opportunities where status = 'open' and user_state <> 'dismissed'");
  const iso = (d: Date | string | null | undefined) => (d ? new Date(d).toISOString() : null);
  const latest = checked.map((s) => s.last_checked_at).filter((d): d is Date | string => d !== null).map((d) => new Date(d).getTime());
  // `updated_at` is set when the row is made too; "never" is a row that has never been written to by the Mac, which is told by there being no settings at all while it is off.
  const touched = row !== undefined && (row.enabled || Object.keys((row.settings ?? {}) as object).length > 0 || checked.length > 0);
  return {
    ok: true,
    enabled: row?.enabled === true,
    updatedAt: touched ? iso(row?.updated_at) : null,
    lastRunAt: latest.length > 0 ? new Date(Math.max(...latest)).toISOString() : null,
    watching: row?.enabled === true ? profile.sources.length : 0,
    model: await modelStatus(sql, now, model),
    roles: roles[0]?.n ?? 0,
    counts: await countRoles(sql),
    sources: checked.map((s) => ({ kind: s.kind, address: s.address, name: s.name, checkedAt: iso(s.last_checked_at), ok: s.ok, error: s.error, listings: s.listings })),
  };
}
