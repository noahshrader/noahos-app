/** What a source is, read from its address (`CareerSourceKind` in the app, which reads it the same way): the reader the cloud uses. */
export const SOURCE_KINDS = ["greenhouse", "lever", "ashby", "weWorkRemotely", "jobicy", "remoteOK", "himalayas", "dribbble", "feed"] as const;
export type SourceKind = (typeof SOURCE_KINDS)[number];

export interface CareerSource {
  name: string;
  kind: SourceKind;
  /** Canonical: the same place is always the same address. */
  address: string;
}

/** A name in a job board, which goes into a request to the board's API: letters, digits and a few marks, nothing that could change the address. */
const BOARD_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$/;
/** A name on the public internet: two or more labels, the last of letters only, so that the cloud is never sent to a machine of its own. */
const LABEL = /^(?!-)[a-z0-9-]{1,63}(?<!-)$/;

function isPublicHost(host: string): boolean {
  const labels = host.split(".");
  return labels.length >= 2 && host.length <= 253 && /^[a-z]+$/.test(labels[labels.length - 1]!) && labels.every((l) => LABEL.test(l));
}

const isFeedPath = (parts: string[]): boolean => {
  const last = (parts[parts.length - 1] ?? "").toLowerCase();
  return /\.(rss|xml|atom)$/.test(last) || last === "rss" || last === "feed" || last === "atom";
};

/** The source an address names, or null. Only https, no credentials, no odd port, a public host. */
export function classifySource(text: unknown): CareerSource | null {
  if (typeof text !== "string") return null;
  let s = text.trim();
  if (s === "" || s.length > 500) return null;
  if (!s.includes("://")) s = "https://" + s;
  // A path that climbs (`/../`) is refused as it was typed: a URL would quietly tidy it into another board.
  if (/\/\.\.?(\/|$)/.test(s.split(/[?#]/)[0]!.replace(/^https:\/\//, ""))) return null;
  let url: URL;
  try { url = new URL(s); } catch { return null; }
  if (url.protocol !== "https:" || url.username !== "" || url.password !== "" || (url.port !== "" && url.port !== "443")) return null;
  const host = url.hostname.toLowerCase();
  if (!isPublicHost(host)) return null;
  const parts = url.pathname.split("/").filter((p) => p !== "");
  const board = (kind: SourceKind, root: string, token: string | undefined) =>
    token !== undefined && BOARD_NAME.test(token) ? { kind, address: `https://${root}/${token}`, name: token[0]!.toUpperCase() + token.slice(1) } : null;
  const site = (kind: SourceKind, address: string, name: string) => ({ kind, address, name });
  const bare = host.startsWith("www.") ? host.slice(4) : host;
  switch (bare) {
    case "boards.greenhouse.io": case "job-boards.greenhouse.io": case "job-boards.eu.greenhouse.io": return board("greenhouse", "boards.greenhouse.io", parts[0]);
    case "boards-api.greenhouse.io": return board("greenhouse", "boards.greenhouse.io", parts[0] === "v1" && parts[1] === "boards" ? parts[2] : undefined);
    case "jobs.lever.co": case "jobs.eu.lever.co": return board("lever", "jobs.lever.co", parts[0]);
    case "api.lever.co": return board("lever", "jobs.lever.co", parts[0] === "v0" && parts[1] === "postings" ? parts[2] : undefined);
    case "jobs.ashbyhq.com": return board("ashby", "jobs.ashbyhq.com", parts[0]);
    case "api.ashbyhq.com": return board("ashby", "jobs.ashbyhq.com", parts[0] === "posting-api" && parts[1] === "job-board" ? parts[2] : undefined);
    case "weworkremotely.com": return site("weWorkRemotely", "https://weworkremotely.com", "We Work Remotely");
    case "jobicy.com": return site("jobicy", "https://jobicy.com", "Jobicy");
    case "remoteok.com": case "remoteok.io": return site("remoteOK", "https://remoteok.com", "Remote OK");
    case "himalayas.app": return site("himalayas", "https://himalayas.app", "Himalayas");
    case "dribbble.com": return parts[0] === "jobs" ? site("dribbble", "https://dribbble.com/jobs", "Dribbble") : null;
    default: {
      if (!isFeedPath(parts)) return null;
      url.hash = "";
      return { kind: "feed", address: url.toString(), name: bare };
    }
  }
}
