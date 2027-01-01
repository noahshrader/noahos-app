import type { Sql } from "../sql.js";
import { json as jsonText } from "../store.js";
import { isCompanyBoard, readSource } from "./adapters/index.js";
import { applyRulePriority, EMPTY, evaluateRoles, type Candidate, type EvaluationReport } from "./evaluate.js";
import type { Evaluator } from "./model.js";
import type { Fetcher } from "./fetching.js";
import type { Listing } from "./listing.js";
import { fingerprintOf, screen, type Dropped, type Eligibility } from "./rules.js";
import { parseCareerSettings, type CareerSettings } from "./settings.js";
import { classifySource, type CareerSource } from "./sources.js";

/** A role not found for this many runs in a row is stale (it is kept, marked, and shown as gone). */
export const STALE_AFTER_MISSED_RUNS = 3;
/** Stale and dismissed roles are kept this long, then dropped. */
export const KEEP_DAYS = 90;
const CONCURRENCY = 4;

export interface SourceReport {
  name: string;
  kind: string;
  address: string;
  ok: boolean;
  error: string | null;
  /** Roles the source listed. */
  fetched: number;
  /** Of them, the ones the profile keeps. */
  kept: number;
  /** Why the others were left out, by reason. */
  dropped: Partial<Record<Dropped, number>>;
  ms: number;
}

export interface RunReport {
  skipped: "off" | null;
  ms: number;
  sources: SourceReport[];
  /** Openings found (a role listed in more than one place is one). */
  found: number;
  added: number;
  /** Seen before and seen again, or re-opened. */
  updated: number;
  /** Marked stale in this run. */
  markedStale: number;
  removed: number;
  evaluation: EvaluationReport;
}

interface Found { source: CareerSource; listing: Listing; eligibility: Eligibility }
interface Place { name: string; url: string }
interface Existing { id: string; fingerprint: string; source_name: string; source_address: string; url: string; sources: unknown }

/** The role's stable key: its source and the source's own id for it. */
const roleId = (source: CareerSource, listing: Listing): string => `${source.address.replace(/^https:\/\//, "").toLowerCase()}#${listing.key}`;

/**
 * One discovery run: reads each source in the profile, applies the profile, merges roles found in more than one place, keeps what was found, and marks what was not found again.
 * A source that fails is recorded and never stops the others, and a source that could not be read is not counted as having lost its roles.
 */
export async function runDiscovery(sql: Sql, options: {
  fetch: Fetcher; now?: () => Date; log?: (line: Record<string, unknown>) => void;
  /** Reads the roles found (`model.ts`); null with no key, and the roles are listed with rule-based priority. */
  evaluation?: { evaluator: Evaluator; model: string } | null;
}): Promise<RunReport> {
  const started = Date.now();
  const now = (options.now ?? (() => new Date()))();
  const configRows = await sql.query<{ enabled: boolean; settings: unknown }>("select enabled, settings from career_config where id = 1");
  if (configRows[0]?.enabled !== true) return { skipped: "off", ms: 0, sources: [], found: 0, added: 0, updated: 0, markedStale: 0, removed: 0, evaluation: { ...EMPTY } };
  const profile = parseCareerSettings(configRows[0].settings);

  const found: Found[] = [];
  const reports: SourceReport[] = [];
  const queue = [...profile.sources];
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, queue.length) }, async () => {
    for (let source = queue.shift(); source; source = queue.shift()) reports.push(await readOne(source, profile, options.fetch, found));
  }));
  reports.sort((a, b) => profile.sources.findIndex((s) => s.address === a.address) - profile.sources.findIndex((s) => s.address === b.address));

  await recordSources(sql, profile.sources, reports, now);
  const { rows, ...counts } = await keep(sql, found, new Set(reports.filter((r) => r.ok).map((r) => r.address)), now);
  const evaluation = await evaluateRoles(sql, {
    evaluator: options.evaluation?.evaluator ?? null, model: options.evaluation?.model ?? "", lookingFor: profile.lookingFor, limit: profile.evaluationLimit, candidates: rows, now, started,
  });
  await applyRulePriority(sql);
  const removed = await prune(sql, now);
  const report: RunReport = { skipped: null, ms: Date.now() - started, sources: reports, ...counts, removed, evaluation };
  // Counts only: never what a role says.
  options.log?.({
    event: "career-run", sources: reports.length, failed: reports.filter((r) => !r.ok).length, found: counts.found, added: counts.added, stale: counts.markedStale, ms: report.ms,
    evaluated: evaluation.evaluated, failedReadings: evaluation.failed, skipped: evaluation.skipped, inputTokens: evaluation.inputTokens, outputTokens: evaluation.outputTokens, costUsd: Number(evaluation.costUsd.toFixed(4)),
  });
  return report;
}

async function readOne(source: CareerSource, profile: CareerSettings, fetcher: Fetcher, into: Found[]): Promise<SourceReport> {
  const t0 = Date.now();
  const report: SourceReport = { name: source.name, kind: source.kind, address: source.address, ok: false, error: null, fetched: 0, kept: 0, dropped: {}, ms: 0 };
  try {
    const listings = await readSource(source, profile, fetcher);
    report.fetched = listings.length;
    for (const listing of listings) {
      const result = screen(listing, profile);
      if (result.keep) { report.kept++; into.push({ source, listing, eligibility: result.eligibility }); }
      else report.dropped[result.reason] = (report.dropped[result.reason] ?? 0) + 1;
    }
    report.ok = true;
  } catch (error) {
    // The message is ours (`getText`) or the runtime's, never what the site sent.
    report.error = (error as Error)?.message?.slice(0, 200) || "The source could not be read.";
  }
  report.ms = Date.now() - t0;
  return report;
}

/** Each source's last check; a source that is no longer in the profile loses its row. */
async function recordSources(sql: Sql, sources: CareerSource[], reports: SourceReport[], now: Date): Promise<void> {
  await sql.query("delete from career_sources where address not in (select jsonb_array_elements_text($1::text::jsonb))", [jsonText(sources.map((s) => s.address))]);
  for (const r of reports) {
    await sql.query(
      `insert into career_sources (kind, address, name, last_checked_at, ok, error, listings) values ($1, $2, $3, $4, $5, $6, $7)
       on conflict (kind, address) do update set name = excluded.name, last_checked_at = excluded.last_checked_at, ok = excluded.ok, error = excluded.error, listings = excluded.listings`,
      [r.kind, r.address, r.name, now.toISOString(), r.ok, r.error, r.fetched]);
  }
}

/** A place as it is kept: a list of forty countries is cut at a comma (what decides eligibility has been read from the whole by then). */
function shortPlace(place: string, max = 200): string {
  if (place.length <= max) return place;
  const cut = place.slice(0, max);
  return cut.slice(0, Math.max(cut.lastIndexOf(","), 0) || max) + ", and more";
}

/** The other places a role is listed: each once, and never the one it is linked to. */
function mergePlaces(places: Place[], linked: string): Place[] {
  const seen = new Set([linked]);
  return places.filter((p) => p.url && !seen.has(p.url) && seen.add(p.url)).slice(0, 10);
}

/** Puts what was found into the table: one row for each opening, however many places list it, and marks what was not found again. */
async function keep(sql: Sql, found: Found[], readAddresses: Set<string>, now: Date): Promise<{ found: number; added: number; updated: number; markedStale: number; rows: Candidate[] }> {
  // One opening is the same company and title, wherever listed. A company's own board is the one to link to; otherwise the first found.
  const groups = new Map<string, Found[]>();
  for (const f of found) {
    const fingerprint = fingerprintOf(f.listing);
    groups.set(fingerprint, [...(groups.get(fingerprint) ?? []), f]);
  }
  const existing = await sql.query<Existing>(
    `select id, fingerprint, source_name, source_address, url, sources from career_opportunities
     where fingerprint in (select jsonb_array_elements_text($1::text::jsonb)) or id in (select jsonb_array_elements_text($2::text::jsonb))`,
    [jsonText([...groups.keys()]), jsonText(found.map((f) => roleId(f.source, f.listing)))]);
  const byFingerprint = new Map(existing.map((e) => [e.fingerprint, e]));
  const byId = new Map(existing.map((e) => [e.id, e]));

  const seen = new Set<string>();
  const rows: Candidate[] = [];
  let added = 0, updated = 0;
  for (const [fingerprint, members] of groups) {
    const primary = members.find((m) => isCompanyBoard(m.source.kind)) ?? members[0]!;
    const placed = members.map((m) => ({ name: m.source.name, url: m.listing.url }));
    const row = byFingerprint.get(fingerprint) ?? members.map((m) => byId.get(roleId(m.source, m.listing))).find(Boolean);
    const l = primary.listing;
    const common = [l.company, l.title, shortPlace(l.location), primary.eligibility, l.salaryText, l.postedAt, now.toISOString()];
    if (row) {
      seen.add(row.id);
      rows.push({ id: row.id, eligibility: primary.eligibility, listing: l });
      // A role first found on a collector takes the company's own board as its link when the board lists it too; it never goes back the other way.
      const official = isCompanyBoard(primary.source.kind) && !isCompanyBoard(classifySource(row.source_address)?.kind ?? "feed");
      const previous = Array.isArray(row.sources) ? (row.sources as Place[]) : [];
      const places = mergePlaces([...(official ? [{ name: row.source_name, url: row.url }] : []), ...previous, ...placed], official ? l.url : row.url);
      await sql.query(
        `update career_opportunities set company = $1, title = $2, location_text = $3, remote_eligibility = $4, salary_text = $5, posted_at = $6, last_seen_at = $7, last_checked_at = $7,
           missed_runs = 0, status = 'open', sources = $8::text::jsonb,
           url = case when $9 then $10 else url end, apply_url = case when $9 then $11 else apply_url end,
           source_name = case when $9 then $12 else source_name end, source_address = case when $9 then $13 else source_address end
         where id = $14`,
        [...common, jsonText(places), official, l.url, l.applyUrl, primary.source.name, primary.source.address, row.id]);
      updated++;
    } else {
      const id = roleId(primary.source, l);
      seen.add(id);
      rows.push({ id, eligibility: primary.eligibility, listing: l });
      await sql.query(
        `insert into career_opportunities (id, type, source_name, source_address, company, title, url, apply_url, location_text, remote_eligibility, salary_text, posted_at, first_seen_at, last_seen_at, last_checked_at, sources, fingerprint)
         values ($1, 'job', $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $12, $12, $13::text::jsonb, $14) on conflict (id) do nothing`,
        [id, primary.source.name, primary.source.address, l.company, l.title, l.url, l.applyUrl, shortPlace(l.location), primary.eligibility, l.salaryText, l.postedAt, now.toISOString(), jsonText(mergePlaces(placed, l.url)), fingerprint]);
      added++;
    }
  }

  // What was not found again, in a source that was read: one run more missed, and stale at the third (a stale role is not counted further).
  const missed = await sql.query<{ status: string }>(
    `update career_opportunities set missed_runs = missed_runs + 1, status = case when missed_runs + 1 >= $3 then 'stale' else status end
     where id not in (select jsonb_array_elements_text($1::text::jsonb)) and source_address in (select jsonb_array_elements_text($2::text::jsonb)) and missed_runs < $3
     returning status`,
    [jsonText([...seen]), jsonText([...readAddresses]), STALE_AFTER_MISSED_RUNS]);
  const markedStale = missed.filter((r) => r.status === "stale").length;
  return { found: groups.size, added, updated, markedStale, rows };
}

/** Stale and dismissed roles not seen for `KEEP_DAYS` go. */
async function prune(sql: Sql, now: Date): Promise<number> {
  const cutoff = new Date(now.getTime() - KEEP_DAYS * 86_400_000).toISOString();
  const rows = await sql.query<{ id: string }>("delete from career_opportunities where (status = 'stale' or user_state = 'dismissed') and last_seen_at < $1 returning id", [cutoff]);
  return rows.length;
}
