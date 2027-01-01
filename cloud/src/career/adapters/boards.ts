import { getJSON, type Fetcher } from "../fetching.js";
import { decodeEntities } from "../feeds.js";
import { isoTime, plainText, str, yearlyDollars, type Listing } from "../listing.js";
import type { CareerSource } from "../sources.js";

/** The token of a company's board: the last part of its canonical address (`https://jobs.lever.co/palantir`). */
const tokenOf = (source: CareerSource): string => new URL(source.address).pathname.split("/").filter(Boolean)[0] ?? "";

const asArray = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.filter((x): x is Record<string, unknown> => !!x && typeof x === "object") : []);
const asObject = (v: unknown): Record<string, unknown> => (v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {});

export async function greenhouse(source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const data = asObject(await getJSON(fetcher, `https://boards-api.greenhouse.io/v1/boards/${tokenOf(source)}/jobs?content=true`, ["boards-api.greenhouse.io"]));
  return asArray(data.jobs).flatMap((j) => {
    const title = str(j.title), url = str(j.absolute_url);
    if (!title || !url) return [];
    return [{
      key: str(j.id) || url,
      company: str(j.company_name) || source.name,
      title, url, applyUrl: url,
      location: str(asObject(j.location).name),
      remote: null,                      // a board says it only in the place's words
      salaryText: null, salaryMin: null, salaryMax: null,
      postedAt: isoTime(j.first_published) ?? isoTime(j.updated_at),
      description: plainText(decodeEntities(str(j.content) ?? "")),      // the HTML arrives escaped: unescaped first, then read as HTML
    }];
  });
}

export async function lever(source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const data = await getJSON(fetcher, `https://api.lever.co/v0/postings/${tokenOf(source)}?mode=json`, ["api.lever.co"]);
  return asArray(data).flatMap((p) => {
    const title = str(p.text), url = str(p.hostedUrl);
    if (!title || !url) return [];
    const categories = asObject(p.categories);
    const workplace = str(p.workplaceType).toLowerCase();
    const place = [str(categories.location), ...((Array.isArray(categories.allLocations) ? categories.allLocations : []) as unknown[]).map(str)].filter(Boolean);
    const country = str(p.country);
    const location = [...new Set(place)].join("; ") + (country && workplace === "remote" ? ` (${country})` : "");
    const range = asObject(p.salaryRange);
    const min = yearlyDollars(range.min, range.currency, range.interval), max = yearlyDollars(range.max, range.currency, range.interval);
    return [{
      key: str(p.id) || url,
      company: source.name, title, url, applyUrl: str(p.applyUrl) || url,
      location,
      remote: workplace === "remote" ? true : workplace === "hybrid" || workplace === "onsite" ? false : null,
      salaryText: min !== null || max !== null ? [range.min, range.max].filter((x) => x !== undefined && x !== null).join(" - ") + " " + str(range.currency) : null,
      salaryMin: min, salaryMax: max,
      postedAt: isoTime(p.createdAt),
      description: plainText([str(p.descriptionPlain), str(p.additionalPlain)].filter(Boolean).join("\n\n")),
    }];
  });
}

export async function ashby(source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const data = asObject(await getJSON(fetcher, `https://api.ashbyhq.com/posting-api/job-board/${tokenOf(source)}?includeCompensation=true`, ["api.ashbyhq.com"]));
  return asArray(data.jobs).flatMap((j) => {
    const title = str(j.title), url = str(j.jobUrl);
    if (!title || !url || j.isListed === false) return [];
    const workplace = str(j.workplaceType).toLowerCase();
    const remote = j.isRemote === true || workplace === "remote" ? true : workplace === "hybrid" || workplace === "onsite" ? false : j.isRemote === false ? false : null;
    const place = [str(j.location), ...((Array.isArray(j.secondaryLocations) ? j.secondaryLocations : []) as unknown[]).map((l) => str(asObject(l).location))].filter(Boolean);
    const comp = asObject(j.compensation);
    const salary = asArray(asArray(comp.compensationTiers).flatMap((t) => asArray(t.components))).filter((c) => str(c.compensationType) === "Salary");
    const mins = salary.map((c) => yearlyDollars(c.minValue, c.currencyCode, str(c.interval).replace(/^1\s+/i, ""))).filter((n): n is number => n !== null);
    const maxs = salary.map((c) => yearlyDollars(c.maxValue, c.currencyCode, str(c.interval).replace(/^1\s+/i, ""))).filter((n): n is number => n !== null);
    return [{
      key: str(j.id) || url,
      company: source.name, title, url, applyUrl: str(j.applyUrl) || url,
      location: [...new Set(place)].join("; "),
      remote,
      salaryText: str(comp.scrapeableCompensationSalarySummary) || null,
      salaryMin: mins.length ? Math.min(...mins) : null, salaryMax: maxs.length ? Math.max(...maxs) : null,
      postedAt: isoTime(j.publishedAt),
      description: plainText(j.descriptionPlain) || plainText(j.descriptionHtml),
    }];
  });
}
