import type { CareerSettings } from "./settings.js";
import type { Listing } from "./listing.js";

/** Whether a role can be worked from where the person is: eligible, unclear (kept, with a caveat) or excluded (dropped before anything else is spent on it). */
export type Eligibility = "eligible" | "unclear" | "excluded";

/** Why a role was dropped: what the run's report counts. */
export type Dropped = "title" | "excluded-title" | "blocked-company" | "not-remote" | "outside-us" | "below-pay-floor";

export type Screen = { keep: true; eligibility: Eligibility } | { keep: false; reason: Dropped };

/** Words only, lower case: "Sr. Product-Designer (AI)" is "sr product designer ai". */
export const normalize = (s: string): string => s.toLowerCase().normalize("NFKD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, " ").trim();

/** Small words that differ between two ways of writing the same title ("Director of Product Design", "Director, Product Design"): left out of both sides of a match. */
const FILLER = new Set(["of", "the", "for", "and", "at", "in", "a", "an"]);
const significant = (s: string): string => normalize(s).split(" ").filter((w) => !FILLER.has(w)).join(" ");

/** Whether the phrase is in the text as whole words ("design engineer" is in "Staff Design Engineer, Web" and not in "Design Engineering Manager"; "Director of Design" is in "Director, Design"). */
export function hasPhrase(text: string, phrase: string): boolean {
  const p = significant(phrase);
  return p !== "" && ` ${significant(text)} `.includes(` ${p} `);
}

const REMOTE = /\b(remote|remotely|anywhere|worldwide|work from home|wfh|distributed|global)\b/i;
const WORLD = /\b(anywhere|worldwide|global|world)\b/i;
const US = /\b(us|usa|u\.s\.a?\.?|united states|north america|americas?)\b/i;
const OTHER = new RegExp(`\\b(${[
  "europe", "european", "emea", "eu", "uk", "united kingdom", "britain", "apac", "asia", "latam", "latin america", "canada", "india", "australia", "new zealand", "germany", "france", "spain",
  "italy", "netherlands", "ireland", "portugal", "poland", "sweden", "norway", "denmark", "finland", "switzerland", "austria", "belgium", "brazil", "mexico", "argentina", "colombia", "chile",
  "singapore", "japan", "korea", "china", "israel", "turkey", "philippines", "vietnam", "indonesia", "pakistan", "nigeria", "kenya", "south africa", "egypt", "ukraine", "romania", "africa", "middle east",
].join("|")})\\b`, "i");

/** Not remote: the source says so, or it says only a place (a city and nothing about remote). */
const notRemote = (location: string, remote: boolean | null): boolean => remote === false || (remote === null && !REMOTE.test(location));

/** Where a role may be worked from, from the source's words: its own flag if it has one, else what the place says. Conservative: a place that says nothing either way is unclear, not eligible. */
export function eligibilityOf(location: string, remote: boolean | null, region: CareerSettings["region"]): Eligibility {
  if (notRemote(location, remote)) return "excluded";
  if (region === "anyRemote") return "eligible";
  if (US.test(location)) return "eligible";
  if (OTHER.test(location)) return "excluded";
  if (WORLD.test(location)) return "eligible";
  return "unclear";
}

/** Applies the profile to one role, in order: titles, blocked companies, where, pay. */
export function screen(listing: Listing, profile: CareerSettings): Screen {
  const phrases = [...profile.includeTitles, ...profile.keywords];
  if (!phrases.some((p) => hasPhrase(listing.title, p))) return { keep: false, reason: "title" };
  if (profile.excludeTitles.some((p) => hasPhrase(listing.title, p))) return { keep: false, reason: "excluded-title" };
  if (profile.blockedCompanies.some((c) => hasPhrase(listing.company, c))) return { keep: false, reason: "blocked-company" };
  const eligibility = eligibilityOf(listing.location, listing.remote, profile.region);
  if (eligibility === "excluded") return { keep: false, reason: notRemote(listing.location, listing.remote) ? "not-remote" : "outside-us" };
  const top = listing.salaryMax ?? listing.salaryMin;
  if (profile.salaryFloor !== null && top !== null && top < profile.salaryFloor) return { keep: false, reason: "below-pay-floor" };
  return { keep: true, eligibility };
}

/** What a site is asked for, from the profile: its titles first, then its keywords, each once, and no more than a few (a request for each, and the sites are read once a day). */
export function searchTerms(profile: CareerSettings, max = 4): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const t of [...profile.includeTitles, ...profile.keywords]) {
    const n = normalize(t);
    if (n === "" || seen.has(n)) continue;
    seen.add(n);
    out.push(t.trim());
    if (out.length >= max) break;
  }
  return out;
}

/** The same opening wherever it is listed: the company and the title, as words. */
export const fingerprintOf = (listing: Pick<Listing, "company" | "title">): string => `${normalize(listing.company)}|${normalize(listing.title)}`;
