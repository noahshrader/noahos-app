import { evaluatorFromEnv } from "../src/career/model.js";
import { runDiscovery } from "../src/career/run.js";
import { guarded, json, text } from "../src/http.js";
import { deps } from "../src/runtime.js";
import { loadConfig } from "../src/store.js";

/** Career Discovery's daily run, by Vercel's cron (the same secret as the keepalive). It does nothing while the feature is off or the cloud's kill switch is. */
export const maxDuration = 60;
export async function GET(request: Request) {
  const secret = process.env.CRON_SECRET;
  if (!secret || request.headers.get("authorization") !== `Bearer ${secret}`) return text(401, "Unauthorized");
  const d = deps();
  return guarded(d, async () => {
    if (!(await loadConfig(d.sql)).enabled) return json(200, { skipped: "off" });
    const { sources, ...totals } = await runDiscovery(d.sql, { fetch, log: d.log, evaluation: evaluatorFromEnv() });
    return json(200, { ...totals, sources: sources.map((s) => ({ name: s.name, ok: s.ok, fetched: s.fetched, kept: s.kept })) });
  });
}
