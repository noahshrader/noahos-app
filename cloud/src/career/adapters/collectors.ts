import { getJSON, getText, type Fetcher } from "../fetching.js";
import { parseFeed } from "../feeds.js";
import { isoTime, plainText, str, yearlyDollars, type Listing } from "../listing.js";
import type { CareerSource } from "../sources.js";

const asArray = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.filter((x): x is Record<string, unknown> => !!x && typeof x === "object") : []);
const asObject = (v: unknown): Record<string, unknown> => (v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {});
const enc = encodeURIComponent;

/** A listing once per key: a site asked for several terms returns the same role for more than one. */
function once(listings: Listing[]): Listing[] {
  const seen = new Set<string>();
  return listings.filter((l) => !seen.has(l.key) && seen.add(l.key));
}

const httpsOnly = (u: string): string => (/^https:\/\//i.test(u) ? u : "");

/** "Company: Job title" (We Work Remotely's way of writing it): the company and the title, or the whole as the title when it is not so written. */
function splitCompany(title: string, fallback: string): { company: string; title: string } {
  const i = title.indexOf(": ");
  return i > 0 && i < 60 ? { company: title.slice(0, i).trim(), title: title.slice(i + 2).trim() } : { company: fallback, title };
}

/** We Work Remotely: its feed of the latest remote jobs, all categories (its search is closed to programs, so the profile is applied here). */
export async function weWorkRemotely(source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const xml = await getText(fetcher, "https://weworkremotely.com/remote-jobs.rss", ["weworkremotely.com"], "application/rss+xml, application/xml, */*");
  return parseFeed(xml).flatMap((i) => {
    const url = httpsOnly(i.link);
    if (!i.title || !url) return [];
    const { company, title } = splitCompany(i.title, source.name);
    return [{
      key: i.id || url, company, title, url, applyUrl: url,
      location: [i.fields.region, i.fields.country].filter(Boolean).join(", "),
      remote: true, salaryText: null, salaryMin: null, salaryMax: null, postedAt: isoTime(i.published),
      description: plainText(i.fields.description),
    }];
  });
}

/** Jobicy: a keyword search for each term (`tag`), which is loose, so what it returns is screened again. */
export async function jobicy(_source: CareerSource, fetcher: Fetcher, terms: string[]): Promise<Listing[]> {
  const out: Listing[] = [];
  for (const term of terms.length ? terms : [""]) {
    const data = asObject(await getJSON(fetcher, `https://jobicy.com/api/v2/remote-jobs?count=50${term ? `&tag=${enc(term)}` : ""}`, ["jobicy.com"]));
    for (const j of asArray(data.jobs)) {
      const title = str(j.jobTitle), url = httpsOnly(str(j.url));
      if (!title || !url) continue;
      const min = yearlyDollars(j.salaryMin, j.salaryCurrency, j.salaryPeriod), max = yearlyDollars(j.salaryMax, j.salaryCurrency, j.salaryPeriod);
      out.push({
        key: str(j.id) || url, company: str(j.companyName), title, url, applyUrl: url,
        location: str(j.jobGeo), remote: true,
        salaryText: min !== null || max !== null ? `${str(j.salaryMin)} - ${str(j.salaryMax)} ${str(j.salaryCurrency)} ${str(j.salaryPeriod)}`.replace(/\s+/g, " ").trim() : null,
        salaryMin: min, salaryMax: max, postedAt: isoTime(j.pubDate),
        description: plainText(j.jobDescription) || plainText(j.jobExcerpt),
      });
    }
  }
  return once(out);
}

/** Remote OK: its latest jobs (its tags are not words, so the profile is applied here). The first item is its terms of use. */
export async function remoteOK(_source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const data = await getJSON(fetcher, "https://remoteok.com/api", ["remoteok.com"]);
  return asArray(data).flatMap((j) => {
    const title = str(j.position), url = httpsOnly(str(j.url));
    if (!title || !url) return [];
    const min = yearlyDollars(j.salary_min, "USD", "year"), max = yearlyDollars(j.salary_max, "USD", "year");
    return [{
      key: str(j.id) || url, company: str(j.company), title, url, applyUrl: httpsOnly(str(j.apply_url)) || url,
      location: str(j.location), remote: true,
      salaryText: min !== null || max !== null ? `$${min ?? ""} - $${max ?? ""}` : null,
      salaryMin: min, salaryMax: max, postedAt: isoTime(j.date) ?? isoTime(j.epoch),
      description: plainText(j.description),
    }];
  });
}

/** Himalayas: a real search for each term. It lists the countries a role is open to (none listed: anywhere). */
export async function himalayas(_source: CareerSource, fetcher: Fetcher, terms: string[]): Promise<Listing[]> {
  const out: Listing[] = [];
  for (const term of terms.length ? terms : [""]) {
    const data = asObject(await getJSON(fetcher, `https://himalayas.app/jobs/api/search?sort=recent${term ? `&q=${enc(term)}` : ""}`, ["himalayas.app"]));
    for (const j of asArray(data.jobs)) {
      const title = str(j.title), url = httpsOnly(str(j.guid)) || httpsOnly(str(j.applicationLink));
      if (!title || !url) continue;
      const countries = (Array.isArray(j.locationRestrictions) ? j.locationRestrictions : []).map(str).filter(Boolean);
      const min = yearlyDollars(j.minSalary, j.currency, j.salaryPeriod), max = yearlyDollars(j.maxSalary, j.currency, j.salaryPeriod);
      out.push({
        key: url, company: str(j.companyName), title, url, applyUrl: httpsOnly(str(j.applicationLink)) || url,
        location: countries.length ? countries.join(", ") : "Worldwide", remote: true,
        salaryText: min !== null || max !== null ? `${str(j.minSalary)} - ${str(j.maxSalary)} ${str(j.currency)} ${str(j.salaryPeriod)}`.replace(/\s+/g, " ").trim() : null,
        salaryMin: min, salaryMax: max, postedAt: isoTime(j.pubDate),
        description: plainText(j.description) || plainText(j.excerpt),
      });
    }
  }
  return once(out);
}

/** Dribbble: its job feed searched for each term. A title reads "Company is hiring for a position of Title in Place". */
export async function dribbble(_source: CareerSource, fetcher: Fetcher, terms: string[]): Promise<Listing[]> {
  const out: Listing[] = [];
  for (const term of terms.length ? terms : [""]) {
    const xml = await getText(fetcher, `https://dribbble.com/jobs.rss${term ? `?keyword=${enc(term)}` : ""}`, ["dribbble.com"], "application/rss+xml, application/xml, */*");
    for (const i of parseFeed(xml)) {
      const url = httpsOnly(i.link);
      const m = /^(.*?) is hiring for a position of (.*) in (.*)$/s.exec(i.title);
      if (!url || !m) continue;
      out.push({
        key: i.id || url, company: m[1]!.trim(), title: m[2]!.trim(), url, applyUrl: url,
        location: m[3]!.trim(), remote: null, salaryText: null, salaryMin: null, salaryMax: null, postedAt: isoTime(i.published),
        description: plainText(i.fields.description),
      });
    }
  }
  return once(out);
}

/** Any RSS or Atom feed a person adds: the items as they are, the company from "Company: Title" when it is so written, and whatever place the feed gives. */
export async function feed(source: CareerSource, fetcher: Fetcher): Promise<Listing[]> {
  const xml = await getText(fetcher, source.address, "public", "application/rss+xml, application/atom+xml, application/xml, text/xml, */*");
  return parseFeed(xml).flatMap((i) => {
    const url = httpsOnly(i.link);
    if (!i.title || !url) return [];
    const { company, title } = splitCompany(i.title, source.name);
    return [{
      key: i.id || url, company, title, url, applyUrl: url,
      location: [i.fields.region, i.fields.country, i.fields.state].filter(Boolean).join(", "),
      remote: null, salaryText: null, salaryMin: null, salaryMax: null, postedAt: isoTime(i.published),
      description: plainText(i.fields.description || i.fields.summary),
    }];
  });
}
