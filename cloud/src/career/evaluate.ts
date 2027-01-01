import { createHash } from "node:crypto";
import type { Sql } from "../sql.js";
import { json as jsonText } from "../store.js";
import type { Eligibility } from "./rules.js";
import type { Listing } from "./listing.js";
import { costOf, type Evaluator, type Evaluation } from "./model.js";
import { looksAddressedToAI, PROMPT_VERSION } from "./prompt.js";

const CONCURRENCY = 5;
/** No new reading is started after this long into a run (a function has 60 seconds, and discovery comes first): what is left waits for the next run. */
export const DEADLINE_MS = 45_000;

export interface EvaluationReport {
  /** Why nothing was read: no key is set, the provider refused for the spend limit, or nothing needed reading. */
  skipped: "no-key" | "limit" | null;
  /** Roles that needed reading and were asked for (at most the daily limit). */
  attempted: number;
  evaluated: number;
  /** Asked for and not read: an error or an answer that was not what was asked for. */
  failed: number;
  inputTokens: number;
  outputTokens: number;
  costUsd: number;
  /** Roles still waiting to be read (over the limit, or out of time). */
  waiting: number;
}

export const EMPTY: EvaluationReport = { skipped: null, attempted: 0, evaluated: 0, failed: 0, inputTokens: 0, outputTokens: 0, costUsd: 0, waiting: 0 };

/** What a reading is cached by: the prompt's version and the person's words. A role with this key has been read as things stand. */
export const evalKey = (lookingFor: string): string => createHash("sha256").update(`${PROMPT_VERSION}\n${lookingFor.trim()}`).digest("hex").slice(0, 32);

export interface Candidate { id: string; eligibility: Eligibility; listing: Pick<Listing, "title" | "company" | "location" | "salaryText" | "description"> }

const RANK = { Low: 0, Medium: 1, High: 2 } as const;

/**
 * What the model said, held to what the rules allow: text written for an AI reader takes a role to Low (and says so), and a role whose place is unclear is never above Medium. The model
 * is asked to judge fit, not trusted with how much a listing can make of itself.
 */
export function bounded(evaluation: Evaluation, eligibility: Eligibility, description: string): Evaluation {
  let { priority, caveats } = evaluation;
  if (looksAddressedToAI(description)) {
    priority = "Low";
    caveats = ["The listing contains text written for AI readers.", caveats].filter(Boolean).join(" ");
  }
  if (eligibility === "unclear" && RANK[priority] > RANK.Medium) priority = "Medium";
  return { priority, fit: evaluation.fit, caveats };
}

const monthOf = (now: Date): string => now.toISOString().slice(0, 7);

/**
 * Reads the roles found in this run that have not been read as things stand, up to the person's daily limit, a few at a time, and writes what it found to the rows and the cost to the month's
 * usage. A role it could not read keeps its rule-based priority and no summary, and is asked for again next run.
 */
export async function evaluateRoles(sql: Sql, options: {
  evaluator: Evaluator | null; lookingFor: string; limit: number; candidates: Candidate[]; now: Date; started: number; model: string; clock?: () => number;
}): Promise<EvaluationReport> {
  const { evaluator, lookingFor, candidates, now } = options;
  const clock = options.clock ?? Date.now;
  const key = evalKey(lookingFor);
  const unread = candidates.length === 0 ? [] : await sql.query<{ id: string; evaluated_at: string | null }>(
    "select id, evaluated_at from career_opportunities where id in (select jsonb_array_elements_text($1::text::jsonb)) and eval_key is distinct from $2 and user_state is distinct from 'dismissed' order by evaluated_at nulls first, first_seen_at desc",
    [jsonText(candidates.map((c) => c.id)), key]);
  if (unread.length === 0) return { ...EMPTY };
  if (!evaluator) return { ...EMPTY, skipped: "no-key", waiting: unread.length };

  const byId = new Map(candidates.map((c) => [c.id, c]));
  const queue = unread.slice(0, options.limit).map((u) => byId.get(u.id)!);
  const report: EvaluationReport = { ...EMPTY, waiting: unread.length };
  let limitHit = false;
  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, queue.length) }, async () => {
    for (let c = queue.shift(); c; c = queue.shift()) {
      if (limitHit || clock() - options.started > DEADLINE_MS) return;
      report.attempted++;
      const outcome = await evaluator(lookingFor, c.listing);
      report.inputTokens += outcome.usage.inputTokens;
      report.outputTokens += outcome.usage.outputTokens;
      if (!outcome.ok) {
        if (outcome.reason === "limit") limitHit = true;
        else report.failed++;
        continue;
      }
      const e = bounded(outcome.evaluation, c.eligibility, c.listing.description);
      await sql.query(
        "update career_opportunities set priority = $1, fit_summary = $2, caveats = $3, eval_key = $4, evaluated_at = $5 where id = $6",
        [e.priority, e.fit, e.caveats || null, key, now.toISOString(), c.id]);
      report.evaluated++;
      report.waiting--;
    }
  }));
  report.costUsd = costOf(options.model, { inputTokens: report.inputTokens, outputTokens: report.outputTokens });
  if (limitHit) report.skipped = "limit";
  if (report.attempted > 0) await recordUsage(sql, now, report, limitHit);
  return report;
}

/** This month's calls, tokens and estimated cost; and whether the provider has refused for the limit (cleared by a call that worked). */
async function recordUsage(sql: Sql, now: Date, r: EvaluationReport, limitHit: boolean): Promise<void> {
  await sql.query(
    `insert into career_usage (month, calls, input_tokens, output_tokens, cost_usd, limit_reached, updated_at) values ($1, $2, $3, $4, $5, $6, $7)
     on conflict (month) do update set calls = career_usage.calls + excluded.calls, input_tokens = career_usage.input_tokens + excluded.input_tokens,
       output_tokens = career_usage.output_tokens + excluded.output_tokens, cost_usd = career_usage.cost_usd + excluded.cost_usd,
       limit_reached = case when $6 then true when $8 then false else career_usage.limit_reached end, updated_at = excluded.updated_at`,
    [monthOf(now), r.attempted, r.inputTokens, r.outputTokens, r.costUsd.toFixed(4), limitHit, now.toISOString(), r.evaluated > 0]);
}

/** A role that has not been read is given a priority by the rules alone: never High, Medium where its place is eligible and Low where it is unclear. */
export async function applyRulePriority(sql: Sql): Promise<void> {
  await sql.query("update career_opportunities set priority = case remote_eligibility when 'eligible' then 'Medium' else 'Low' end where evaluated_at is null and priority is distinct from case remote_eligibility when 'eligible' then 'Medium' else 'Low' end");
}

export interface ModelStatus { configured: boolean; name: string | null; calls: number; costUsd: number; limitReached: boolean }

export async function modelStatus(sql: Sql, now: Date, model: string | null): Promise<ModelStatus> {
  const rows = await sql.query<{ calls: number; cost_usd: string; limit_reached: boolean }>("select calls, cost_usd, limit_reached from career_usage where month = $1", [monthOf(now)]);
  return { configured: model !== null, name: model, calls: rows[0]?.calls ?? 0, costUsd: Number(rows[0]?.cost_usd ?? 0), limitReached: rows[0]?.limit_reached === true };
}
