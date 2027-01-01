import { PROMPT_VERSION, RESULT_SCHEMA, SYSTEM_PROMPT, userMessage } from "./prompt.js";
import type { Listing } from "./listing.js";
import type { Fetcher } from "./fetching.js";

/** What the model says of a role. */
export interface Evaluation { priority: "High" | "Medium" | "Low"; fit: string; caveats: string }

export interface Usage { inputTokens: number; outputTokens: number }

/** A result, or why there is none. `limit`: the provider refused for the account's spend limit (or its quota), so nothing more is asked this run. Anything else is "not evaluated". */
export type Outcome =
  | { ok: true; evaluation: Evaluation; usage: Usage }
  | { ok: false; reason: "limit" | "invalid" | "error"; usage: Usage };

export type Evaluator = (lookingFor: string, listing: Pick<Listing, "title" | "company" | "location" | "salaryText" | "description">) => Promise<Outcome>;

/** Dollars per million tokens (input, output), as OpenAI priced them in January 2027. A model not listed is priced as the dearer of the two: an estimate is never low. */
const PRICES: Record<string, [number, number]> = { "gpt-5.4-nano": [0.2, 1.25], "gpt-5.4-mini": [0.75, 4.5] };
export const DEFAULT_MODEL = "gpt-5.4-nano";

export function costOf(model: string, usage: Usage): number {
  const [input, output] = PRICES[model] ?? PRICES["gpt-5.4-mini"]!;
  return (usage.inputTokens * input + usage.outputTokens * output) / 1_000_000;
}

const NONE: Usage = { inputTokens: 0, outputTokens: 0 };
const MAX_FIT = 700, MAX_CAVEATS = 400;

/** The answer, if it is exactly what was asked for; null otherwise (a model is not trusted to have kept to the shape). */
export function validate(raw: unknown): Evaluation | null {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  const o = raw as Record<string, unknown>;
  if (Object.keys(o).sort().join() !== "caveats,fit,priority") return null;
  if (o.priority !== "High" && o.priority !== "Medium" && o.priority !== "Low") return null;
  if (typeof o.fit !== "string" || typeof o.caveats !== "string") return null;
  const fit = o.fit.trim(), caveats = o.caveats.trim();
  if (fit === "" || fit.length > MAX_FIT || caveats.length > MAX_CAVEATS) return null;
  return { priority: o.priority, fit, caveats };
}

export interface OpenAIOptions {
  apiKey: string;
  model?: string;
  fetch?: Fetcher;
  /** Reasoning effort for the models that take it (`CAREER_REASONING`); not sent when unset. */
  reasoning?: string;
  timeoutMs?: number;
  retries?: number;
  sleep?: (ms: number) => Promise<void>;
}

/** OpenAI's chat completions with structured output: one request for one role, with a timeout and a bounded retry for what may pass (a busy server, a timeout). */
export function openAIEvaluator(options: OpenAIOptions): Evaluator {
  const { apiKey, model = DEFAULT_MODEL, timeoutMs = 30_000, retries = 2 } = options;
  const fetcher = options.fetch ?? fetch;
  const sleep = options.sleep ?? ((ms: number) => new Promise<void>((r) => setTimeout(r, ms)));
  return async (lookingFor, listing) => {
    const body = JSON.stringify({
      model,
      messages: [{ role: "system", content: SYSTEM_PROMPT }, { role: "user", content: userMessage(lookingFor, listing) }],
      response_format: { type: "json_schema", json_schema: { name: "career_evaluation", strict: true, schema: RESULT_SCHEMA } },
      max_completion_tokens: 2500,      // room for a model that thinks first; the answer itself is short
      store: false,      // the provider is asked not to keep the request
      ...(options.reasoning ? { reasoning_effort: options.reasoning } : {}),
    });
    let usage = NONE;
    for (let attempt = 0; attempt <= retries; attempt++) {
      try {
        const res = await fetcher("https://api.openai.com/v1/chat/completions", {
          method: "POST", body, signal: AbortSignal.timeout(timeoutMs),
          headers: { "Content-Type": "application/json", Authorization: `Bearer ${apiKey}` },
        });
        if (res.status === 429 || res.status >= 500) {
          const detail = await errorCode(res);
          if (res.status === 429 && (detail === "insufficient_quota" || detail === "billing_hard_limit_reached")) return { ok: false, reason: "limit", usage };
          if (attempt < retries) { await sleep(1000 * 2 ** attempt); continue; }
          return { ok: false, reason: "error", usage };
        }
        if (!res.ok) return { ok: false, reason: (await errorCode(res)) === "billing_hard_limit_reached" ? "limit" : "error", usage };
        const data = (await res.json()) as { choices?: { message?: { content?: unknown } }[]; usage?: { prompt_tokens?: number; completion_tokens?: number } };
        usage = { inputTokens: data.usage?.prompt_tokens ?? 0, outputTokens: data.usage?.completion_tokens ?? 0 };
        const content = data.choices?.[0]?.message?.content;
        let parsed: unknown;
        try { parsed = typeof content === "string" ? JSON.parse(content) : null; } catch { parsed = null; }
        const evaluation = validate(parsed);
        return evaluation ? { ok: true, evaluation, usage } : { ok: false, reason: "invalid", usage };
      } catch {
        if (attempt < retries) { await sleep(1000 * 2 ** attempt); continue; }
        return { ok: false, reason: "error", usage };
      }
    }
    return { ok: false, reason: "error", usage };
  };
}

async function errorCode(res: Response): Promise<string> {
  try { const e = (await res.json()) as { error?: { code?: string; type?: string } }; return e.error?.code ?? e.error?.type ?? ""; } catch { return ""; }
}

/** The evaluator the environment configures, or null with no key: discovery then lists roles with rule-based priority and no summary. */
export function evaluatorFromEnv(fetcher?: Fetcher, env: Record<string, string | undefined> = process.env): { evaluator: Evaluator; model: string } | null {
  const apiKey = env.OPENAI_API_KEY?.trim();
  if (!apiKey) return null;
  const model = env.CAREER_MODEL?.trim() || DEFAULT_MODEL;
  return { evaluator: openAIEvaluator({ apiKey, model, fetch: fetcher, reasoning: env.CAREER_REASONING?.trim() || undefined }), model };
}

export { PROMPT_VERSION };
