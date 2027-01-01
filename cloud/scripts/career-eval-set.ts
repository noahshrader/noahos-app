// Runs the hand-labelled set (eval/career-labelled.json: real listings, each with the priority a careful reader would give it) through the model the environment names and reports how it did.
// Re-run it whenever the prompt (src/career/prompt.ts), the model or its settings change, and write the numbers down in the brief.
// Usage: OPENAI_API_KEY=... [CAREER_MODEL=gpt-5.4-nano] [CAREER_REASONING=low] npx tsx scripts/career-eval-set.ts [--verbose]
// Needs a key: it calls the real model, once for each listing (about 30 calls). Nothing is stored; the key is read from the environment and never printed.
import { readFileSync } from "node:fs";
import { bounded } from "../src/career/evaluate.js";
import { costOf, evaluatorFromEnv } from "../src/career/model.js";
import { PROMPT_VERSION } from "../src/career/prompt.js";

interface Item { id: string; expected: "High" | "Medium" | "Low"; why: string; listing: { company: string; title: string; location: string; salaryText: string | null; description: string } }
const set = JSON.parse(readFileSync(new URL("../eval/career-labelled.json", import.meta.url), "utf8")) as { lookingFor: string; items: Item[] };
const verbose = process.argv.includes("--verbose");

const configured = evaluatorFromEnv();
if (!configured) { console.error("OPENAI_API_KEY is not set."); process.exit(1); }
const { evaluator, model } = configured;
const RANK = { Low: 0, Medium: 1, High: 2 } as const;

let exact = 0, within1 = 0, severe = 0, failed = 0, inTok = 0, outTok = 0;
const rows: string[] = [];
const confusion: Record<string, number> = {};
const results = await Promise.all(set.items.map(async (item) => ({ item, outcome: await evaluator(set.lookingFor, item.listing) })));
for (const { item, outcome } of results) {
  inTok += outcome.usage.inputTokens; outTok += outcome.usage.outputTokens;
  if (!outcome.ok) { failed++; rows.push(`${item.id}  ${item.expected.padEnd(6)} NOT EVALUATED (${outcome.reason})  ${item.listing.company}: ${item.listing.title}`); continue; }
  // As the cloud would store it: the same bounds apply (no place here, so an unclear place is not assumed).
  const got = bounded(outcome.evaluation, "eligible", item.listing.description).priority;
  const gap = Math.abs(RANK[got] - RANK[item.expected]);
  if (gap === 0) exact++;
  if (gap <= 1) within1++;
  if (gap === 2) severe++;
  confusion[`${item.expected}->${got}`] = (confusion[`${item.expected}->${got}`] ?? 0) + 1;
  rows.push(`${item.id}  ${item.expected.padEnd(6)} ${got.padEnd(6)} ${gap === 0 ? " " : gap === 2 ? "!!" : "~ "} ${item.listing.company}: ${item.listing.title}${verbose ? `\n        ${outcome.evaluation.fit}${outcome.evaluation.caveats ? `\n        Check: ${outcome.evaluation.caveats}` : ""}` : ""}`);
}
const n = set.items.length, read = n - failed;
console.log(`Prompt ${PROMPT_VERSION}, model ${model}${process.env.CAREER_REASONING ? `, reasoning ${process.env.CAREER_REASONING}` : ""}\n`);
console.log("id  want   got        listing");
console.log(rows.join("\n"));
console.log(`\nRead ${read} of ${n}; exact ${exact}/${read} (${((100 * exact) / Math.max(read, 1)).toFixed(0)}%); within one step ${within1}/${read}; High-for-Low or Low-for-High: ${severe}`);
console.log(`Confusion: ${Object.entries(confusion).sort().map(([k, v]) => `${k} ${v}`).join(", ")}`);
const cost = costOf(model, { inputTokens: inTok, outputTokens: outTok });
console.log(`Tokens ${inTok} in, ${outTok} out; estimated cost $${cost.toFixed(4)} for ${read} roles ($${(cost / Math.max(read, 1)).toFixed(5)} each; a run of 30 costs about $${((30 * cost) / Math.max(read, 1)).toFixed(3)})`);
process.exit(failed > 0 || severe > 0 ? 1 : 0);
