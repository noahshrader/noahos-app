import type { Fetcher } from "../fetching.js";
import type { Listing } from "../listing.js";
import { searchTerms } from "../rules.js";
import type { CareerSettings } from "../settings.js";
import type { CareerSource } from "../sources.js";
import { ashby, greenhouse, lever } from "./boards.js";
import { dribbble, feed, himalayas, jobicy, remoteOK, weWorkRemotely } from "./collectors.js";

/**
 * Reads one source: what it lists, as roles of one shape. Where a site can be searched it is asked for the profile's terms (its titles, then its keywords); where it cannot, its latest
 * roles are read whole. Either way nothing is kept here: `screen` applies the profile to what comes back.
 */
export function readSource(source: CareerSource, profile: CareerSettings, fetcher: Fetcher): Promise<Listing[]> {
  const terms = searchTerms(profile);
  switch (source.kind) {
    case "greenhouse": return greenhouse(source, fetcher);
    case "lever": return lever(source, fetcher);
    case "ashby": return ashby(source, fetcher);
    case "weWorkRemotely": return weWorkRemotely(source, fetcher);
    case "jobicy": return jobicy(source, fetcher, terms);
    case "remoteOK": return remoteOK(source, fetcher);
    case "himalayas": return himalayas(source, fetcher, terms);
    case "dribbble": return dribbble(source, fetcher, terms);
    case "feed": return feed(source, fetcher);
  }
}

/** A company's own board: its roles are the company's, and it is the better link for a role that a collector also lists. */
export const isCompanyBoard = (kind: CareerSource["kind"]): boolean => kind === "greenhouse" || kind === "lever" || kind === "ashby";
