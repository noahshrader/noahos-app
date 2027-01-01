import { isPublicHost } from "./sources.js";

/** How the cloud reads a source: the one place a request leaves for a job site, so that what may be asked of is decided in one place. Tests give it saved responses. */
export type Fetcher = typeof fetch;

const MAX_BYTES = 12_000_000;      // a Lever board with every description is about 6 MB
const TIMEOUT_MS = 15_000;
const MAX_REDIRECTS = 3;

/**
 * GETs an address and returns its text. Only https, only the hosts the caller names (or, for a feed the person added, a public host), every redirect checked again, a bounded size and time:
 * a source is an address that a person typed, and the cloud is the one that fetches it.
 */
export async function getText(fetcher: Fetcher, url: string, allowedHosts: readonly string[] | "public", accept = "application/json, application/xml, text/xml, */*"): Promise<string> {
  let current = url;
  for (let hop = 0; hop <= MAX_REDIRECTS; hop++) {
    const u = new URL(current);
    const host = u.hostname.toLowerCase();
    if (u.protocol !== "https:" || u.username !== "" || u.password !== "" || (u.port !== "" && u.port !== "443")) throw new Error("Not an address that may be read.");
    if (allowedHosts === "public" ? !isPublicHost(host) : !allowedHosts.includes(host)) throw new Error("A host that is not one of the source's.");
    const res = await fetcher(current, { redirect: "manual", signal: AbortSignal.timeout(TIMEOUT_MS), headers: { Accept: accept, "User-Agent": "Mozilla/5.0 (compatible; NoahOS career reader)" } });
    if (res.status >= 300 && res.status < 400) {
      const next = res.headers.get("location");
      if (!next) throw new Error("A redirect with nowhere to go.");
      current = new URL(next, current).toString();
      continue;
    }
    if (!res.ok) throw new Error(`The site answered ${res.status}.`);
    const length = Number(res.headers.get("content-length"));
    if (Number.isFinite(length) && length > MAX_BYTES) throw new Error("The answer is too large.");
    return readCapped(res);
  }
  throw new Error("Too many redirects.");
}

export async function getJSON(fetcher: Fetcher, url: string, allowedHosts: readonly string[] | "public"): Promise<unknown> {
  const text = await getText(fetcher, url, allowedHosts);
  try { return JSON.parse(text); } catch { throw new Error("The answer was not JSON."); }
}

/** The body as text, stopping as soon as it is larger than allowed (a site that does not say how long its answer is cannot make the cloud hold all of it). */
async function readCapped(res: Response): Promise<string> {
  if (!res.body) return res.text();
  const reader = res.body.getReader();
  const decoder = new TextDecoder();
  let text = "", bytes = 0;
  for (let chunk = await reader.read(); !chunk.done; chunk = await reader.read()) {
    bytes += chunk.value.byteLength;
    if (bytes > MAX_BYTES) { await reader.cancel(); throw new Error("The answer is too large."); }
    text += decoder.decode(chunk.value, { stream: true });
  }
  return text + decoder.decode();
}
