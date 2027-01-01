// Reads the live sources with a profile and prints what Career Discovery would keep and why it leaves the rest out, so that it can be compared by hand with each site. Writes nothing.
// Usage: npx tsx scripts/career-report.ts [profile.json] [--sources weworkremotely.com,jobs.lever.co/palantir] [--all]
//   With DATABASE_URL set, the profile is the one the cloud holds (read only); with a file, that file's (the app's `career` settings); otherwise the app's defaults.
//   --all also lists the roles left out.
import { readFileSync } from "node:fs";
import { readSource } from "../src/career/adapters/index.js";
import { fingerprintOf, screen } from "../src/career/rules.js";
import { DEFAULT_EXCLUDE_TITLES, DEFAULT_INCLUDE_TITLES, DEFAULT_SOURCES, parseCareerSettings, type CareerSettings } from "../src/career/settings.js";
import { classifySource } from "../src/career/sources.js";

const args = process.argv.slice(2);
const flag = (name: string) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const file = args.find((a, i) => !a.startsWith("--") && args[i - 1] !== "--sources");

const DEFAULTS = { includeTitles: DEFAULT_INCLUDE_TITLES, excludeTitles: DEFAULT_EXCLUDE_TITLES, region: "usRemote" };

async function loadProfile(): Promise<CareerSettings> {
  if (file) return parseCareerSettings({ enabled: true, ...JSON.parse(readFileSync(file, "utf8")) });
  if (process.env.DATABASE_URL) {
    const { default: postgres } = await import("postgres");
    const sql = postgres(process.env.DATABASE_URL, { max: 1, ssl: "require", prepare: false });
    const rows = await sql`select settings from career_config where id = 1`;
    await sql.end();
    return parseCareerSettings({ enabled: true, ...(rows[0]?.settings as object) });
  }
  return parseCareerSettings({ enabled: true, ...DEFAULTS });
}

const profile = await loadProfile();
const addresses = flag("--sources")?.split(",").map((s) => s.trim()).filter(Boolean);
const sources = addresses ? addresses.map((a) => classifySource(a)).filter((s): s is NonNullable<typeof s> => s !== null) : profile.sources.length ? profile.sources : DEFAULT_SOURCES;
console.log(`Profile: ${profile.includeTitles.length} titles, ${profile.keywords.length} keywords, ${profile.region}, pay floor ${profile.salaryFloor ?? "none"}; ${sources.length} sources\n`);

const kept = new Map<string, { line: string; places: string[] }>();
let total = 0;
for (const source of sources) {
  const t0 = Date.now();
  try {
    const listings = await readSource(source, profile, fetch);
    const dropped: Record<string, number> = {};
    let n = 0;
    for (const l of listings) {
      const r = screen(l, profile);
      if (!r.keep) { dropped[r.reason] = (dropped[r.reason] ?? 0) + 1; if (args.includes("--all")) console.log(`   left out (${r.reason}): ${l.company} | ${l.title} | ${l.location}`); continue; }
      n++;
      const key = fingerprintOf(l);
      const line = `${l.company} | ${l.title} | ${l.location || "-"} | ${r.eligibility}${l.salaryText ? " | " + l.salaryText : ""}\n      ${l.url}`;
      const prior = kept.get(key);
      if (prior) prior.places.push(source.name); else kept.set(key, { line, places: [source.name] });
    }
    total += listings.length;
    console.log(`${source.name.padEnd(20)} ${String(listings.length).padStart(4)} listed, ${String(n).padStart(3)} kept, ${((Date.now() - t0) / 1000).toFixed(1)} s   left out: ${JSON.stringify(dropped)}`);
  } catch (error) {
    console.log(`${source.name.padEnd(20)} FAILED: ${(error as Error).message}`);
  }
}
console.log(`\n${kept.size} openings kept of ${total} listed (a role on several sources is one):\n`);
for (const { line, places } of kept.values()) console.log(`  ${line}\n      on: ${places.join(", ")}`);
