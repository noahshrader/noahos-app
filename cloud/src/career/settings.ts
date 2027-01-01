import { classifySource, type CareerSource } from "./sources.js";

/** The profile the Mac pushes (`CareerSettings`). Everything is optional on the wire and defaults as the Swift decoder does; a value that is not what it should be is dropped. */
export interface CareerSettings {
  enabled: boolean;
  lookingFor: string;
  includeTitles: string[];
  excludeTitles: string[];
  keywords: string[];
  /** Where roles are read from, each one's kind worked out here from its address, not taken from the app. */
  sources: CareerSource[];
  blockedCompanies: string[];
  region: "usRemote" | "anyRemote";
  salaryFloor: number | null;
  evaluationLimit: number;
}

/** The titles a new profile starts with (the app's own: `CareerSettings.defaultIncludeTitles`), for the report script and the tests, which have no profile of the person's. */
export const DEFAULT_INCLUDE_TITLES = ["Product Designer", "Product Design Lead", "Product Design Manager", "Design Manager", "Head of Design", "Head of Product Design", "Director of Design", "Director of Product Design", "Founding Designer", "Design Engineer", "UX Designer", "UX/UI Designer"];
export const DEFAULT_EXCLUDE_TITLES = ["Intern", "Junior", "Associate", "Graphic Designer", "Brand Designer", "Visual Designer", "Marketing Designer", "Chip", "Hardware", "Mechanical", "Electrical", "RTL", "ASIC", "FPGA", "Silicon", "Verification", "Physical Design", "Analog", "Semiconductor"];

export const EVALUATION_LIMITS = { min: 1, max: 100, fallback: 30 };
const MAX_LIST = 200;
const MAX_TEXT = 4000;

const strings = (v: unknown, max = 120): string[] =>
  Array.isArray(v) ? v.filter((x): x is string => typeof x === "string").map((x) => x.trim()).filter((x) => x !== "" && x.length <= max).slice(0, MAX_LIST) : [];

/** The sources the profile lists: an entry that names none (another site, an address that is not https or public) is dropped, and the same place is kept once. */
function sources(v: unknown): CareerSource[] {
  if (!Array.isArray(v)) return [...DEFAULT_SOURCES];
  const seen = new Set<string>();
  const out: CareerSource[] = [];
  for (const entry of v) {
    if (!entry || typeof entry !== "object") continue;
    const o = entry as Record<string, unknown>;
    const found = classifySource(o.address);
    if (!found || seen.has(found.address.toLowerCase())) continue;
    seen.add(found.address.toLowerCase());
    out.push({ name: typeof o.name === "string" && o.name.trim() ? o.name.trim().slice(0, 120) : found.name, kind: found.kind, address: found.address });
    if (out.length >= MAX_LIST) break;
  }
  return out;
}

/** What a profile with no list of sources reads: the collector sites (the app's own default). */
export const DEFAULT_SOURCES: CareerSource[] = ["weworkremotely.com", "jobicy.com", "remoteok.com", "himalayas.app", "dribbble.com/jobs"].map((a) => {
  const found = classifySource(a)!;
  return { name: found.name, kind: found.kind, address: found.address };
});

export function parseCareerSettings(raw: unknown): CareerSettings {
  const o = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const limit = typeof o.evaluationLimit === "number" && Number.isInteger(o.evaluationLimit) ? o.evaluationLimit : EVALUATION_LIMITS.fallback;
  return {
    enabled: o.enabled === true,
    lookingFor: typeof o.lookingFor === "string" ? o.lookingFor.slice(0, MAX_TEXT) : "",
    includeTitles: strings(o.includeTitles),
    excludeTitles: strings(o.excludeTitles),
    keywords: strings(o.keywords),
    sources: sources(o.sources),
    blockedCompanies: strings(o.blockedCompanies),
    region: o.region === "anyRemote" ? "anyRemote" : "usRemote",
    salaryFloor: typeof o.salaryFloor === "number" && Number.isFinite(o.salaryFloor) && o.salaryFloor > 0 ? Math.round(o.salaryFloor) : null,
    evaluationLimit: Math.min(Math.max(limit, EVALUATION_LIMITS.min), EVALUATION_LIMITS.max),
  };
}
