import { readFileSync } from "node:fs";
import { beforeEach, describe, expect, it } from "vitest";
import type { Sql } from "../src/sql.js";
import { getText } from "../src/career/fetching.js";
import { parseFeed } from "../src/career/feeds.js";
import { readSource } from "../src/career/adapters/index.js";
import { eligibilityOf, fingerprintOf, hasPhrase, screen, searchTerms } from "../src/career/rules.js";
import { runDiscovery, STALE_AFTER_MISSED_RUNS } from "../src/career/run.js";
import { DEFAULT_EXCLUDE_TITLES, DEFAULT_INCLUDE_TITLES, parseCareerSettings } from "../src/career/settings.js";
import { classifySource } from "../src/career/sources.js";
import { careerStatus } from "../src/career/index.js";
import { handleSync } from "../src/sync.js";
import { deviceToken, fakeProvider, ORIGIN, testDatabase } from "./helpers.js";
import type { Deps } from "../src/http.js";

const FIXTURES = new URL("./fixtures/career/", import.meta.url);
const fixture = (name: string) => readFileSync(new URL(name, FIXTURES), "utf8");

/** What each site answers, saved from the real ones (test/fixtures/career), by host. An address not listed here is a request the code should not have made. */
const BY_HOST: Record<string, string> = {
  "boards-api.greenhouse.io": "greenhouse-figma.json", "api.lever.co": "lever-palantir.json", "api.ashbyhq.com": "ashby-ramp.json", "weworkremotely.com": "wwr-design.rss",
  "jobicy.com": "jobicy-tag.json", "remoteok.com": "remoteok.json", "himalayas.app": "himalayas-search.json", "dribbble.com": "dribbble.rss",
};
function site(overrides: Record<string, string | (() => Response)> = {}): { fetch: typeof fetch; calls: string[] } {
  const calls: string[] = [];
  const impl = async (input: string | URL | Request) => {
    const url = String(input);
    calls.push(url);
    const host = new URL(url).hostname;
    const o = overrides[host];
    if (typeof o === "function") return o();
    const body = o ?? (BY_HOST[host] ? fixture(BY_HOST[host]!) : undefined);
    return body === undefined ? new Response("no such host in the test", { status: 404 }) : new Response(body, { status: 200 });
  };
  return { fetch: impl as unknown as typeof fetch, calls };
}

const TITLES = DEFAULT_INCLUDE_TITLES, EXCLUDE = DEFAULT_EXCLUDE_TITLES;
const profile = (extra: Record<string, unknown> = {}) => parseCareerSettings({ enabled: true, includeTitles: TITLES, excludeTitles: EXCLUDE, region: "usRemote", ...extra });
const role = (o: Partial<{ company: string; title: string; location: string; remote: boolean | null; salaryMax: number | null }> = {}) =>
  ({ key: "1", company: "Acme", title: "Product Designer", url: "https://x.example/1", applyUrl: null, location: "Remote - US", remote: null, salaryText: null, salaryMin: null, salaryMax: null, postedAt: null, description: "", ...o });

describe("titles", () => {
  it("match as whole words, and ignore small words between them", () => {
    expect(hasPhrase("Staff Design Engineer, Web", "Design Engineer")).toBe(true);
    expect(hasPhrase("Design Engineering Manager", "Design Engineer")).toBe(false);
    expect(hasPhrase("Director, Product Design - AI & Context", "Director of Product Design")).toBe(true);
    expect(hasPhrase("Sr. UI/UX Designer (Remote)", "UX Designer")).toBe(true);
    expect(hasPhrase("Product Designer", "")).toBe(false);
  });

  it("keep product design roles and leave out the look-alikes found on real boards", () => {
    const kept = ["Staff Product Designer", "Senior Product Designer, Growth", "Director, Product Design", "Head of Design", "Founding Designer", "Design Engineer, Web", "Senior UX Designer", "Product Design Lead"];
    const left = ["Chip Physical Design Engineer", "RTL Design Engineer", "Policy Design Lead", "Mechanical Design Engineer", "Graphic Designer", "Junior Product Designer", "Product Design Intern",
      "Senior / Staff Product Engineer", "Product Marketing Manager", "Design Engineering Manager", "Designer Advocate", "Account Executive, Design"];
    for (const title of kept) expect(screen(role({ title }), profile()), title).toMatchObject({ keep: true });
    for (const title of left) expect(screen(role({ title }), profile()), title).toMatchObject({ keep: false });
  });

  it("can be widened with keywords, and nothing is kept without titles or keywords", () => {
    expect(screen(role({ title: "Creative Technologist" }), profile())).toMatchObject({ keep: false, reason: "title" });
    expect(screen(role({ title: "Creative Technologist" }), profile({ keywords: ["Creative Technologist"] }))).toMatchObject({ keep: true });
    expect(screen(role(), profile({ includeTitles: [], keywords: [] }))).toMatchObject({ keep: false });
  });
});

describe("where a role can be worked", () => {
  const e = (location: string, remote: boolean | null = null, region: "usRemote" | "anyRemote" = "usRemote") => eligibilityOf(location, remote, region);
  it("is read from the source's own flag, then from its words", () => {
    expect(e("Remote - US")).toBe("eligible");
    expect(e("Remote (USA)")).toBe("eligible");
    expect(e("United States (Remote)")).toBe("eligible");
    expect(e("Anywhere in the World")).toBe("eligible");
    expect(e("EMEA, LATAM, Canada, USA", true)).toBe("eligible");
    expect(e("Remote - Europe")).toBe("excluded");
    expect(e("Europe", true)).toBe("excluded");
    expect(e("Anywhere in Europe")).toBe("excluded");
    expect(e("Brazil", true)).toBe("excluded");
    expect(e("Remote")).toBe("unclear");
    expect(e("", true)).toBe("unclear");
    expect(e("New York, NY (HQ)", true)).toBe("unclear");
    expect(e("San Francisco, CA • New York, NY • United States")).toBe("excluded");      // a city, and nothing about remote
    expect(e("Remote - US", false)).toBe("excluded");                                     // the source says hybrid or on site
  });
  it("lets anywhere mean anywhere", () => {
    expect(e("Remote - Europe", null, "anyRemote")).toBe("eligible");
    expect(e("Brazil", true, "anyRemote")).toBe("eligible");
    expect(e("Berlin, Germany", null, "anyRemote")).toBe("excluded");
  });
  it("and pay, companies and reasons are the profile's", () => {
    expect(screen(role({ salaryMax: 120_000 }), profile({ salaryFloor: 150_000 }))).toEqual({ keep: false, reason: "below-pay-floor" });
    expect(screen(role({ salaryMax: null }), profile({ salaryFloor: 150_000 }))).toMatchObject({ keep: true });      // no published pay is never left out for it
    expect(screen(role({ company: "Acme Corp" }), profile({ blockedCompanies: ["acme"] }))).toEqual({ keep: false, reason: "blocked-company" });
    expect(screen(role({ location: "Remote - Europe" }), profile())).toEqual({ keep: false, reason: "outside-us" });
    expect(screen(role({ location: "Berlin" }), profile())).toEqual({ keep: false, reason: "not-remote" });
  });
  it("asks sites for the profile's titles, then keywords, each once and few", () => {
    expect(searchTerms(profile())).toEqual(DEFAULT_INCLUDE_TITLES.slice(0, 4));
    expect(searchTerms(profile({ includeTitles: ["Product Designer", "product  designer"], keywords: ["AI", "Growth"] }))).toEqual(["Product Designer", "AI", "Growth"]);
  });
});

describe("feeds", () => {
  it("reads RSS with CDATA and entities, and Atom links", () => {
    const rss = `<rss><channel><item><title><![CDATA[Acme: Product Designer & Lead]]></title><link>https://a.example/1</link><guid>g1</guid><pubDate>Tue, 22 Dec 2026 22:59:13 +0000</pubDate><region>Anywhere in the World</region></item></channel></rss>`;
    expect(parseFeed(rss)).toEqual([{ title: "Acme: Product Designer & Lead", link: "https://a.example/1", id: "g1", published: "Tue, 22 Dec 2026 22:59:13 +0000", fields: { region: "Anywhere in the World" } }]);
    const atom = `<feed><entry><title>Hi &amp; bye</title><link href="https://b.example/2" rel="alternate"/><id>urn:2</id><updated>2026-12-01T00:00:00Z</updated></entry></feed>`;
    expect(parseFeed(atom)[0]).toMatchObject({ title: "Hi & bye", link: "https://b.example/2", id: "urn:2" });
    expect(parseFeed("<html>not a feed</html>")).toEqual([]);
  });
});

describe("what may be fetched", () => {
  const ok = (body = "x") => (async () => new Response(body)) as unknown as typeof fetch;
  it("is https, on the source's own hosts, within size, with redirects checked again", async () => {
    await expect(getText(ok(), "http://api.lever.co/x", ["api.lever.co"])).rejects.toThrow();
    await expect(getText(ok(), "https://evil.example/x", ["api.lever.co"])).rejects.toThrow();
    await expect(getText(ok(), "https://127.0.0.1/feed.xml", "public")).rejects.toThrow();
    await expect(getText(ok(), "https://localhost/feed.xml", "public")).rejects.toThrow();
    const redirect = (async () => new Response(null, { status: 302, headers: { location: "https://169.254.169.254/latest" } })) as unknown as typeof fetch;
    await expect(getText(redirect, "https://example.com/feed.xml", "public")).rejects.toThrow(/not one of the source|may be read/);
    const big = (async () => new Response("x", { headers: { "content-length": "99999999" } })) as unknown as typeof fetch;
    await expect(getText(big, "https://example.com/feed.xml", "public")).rejects.toThrow(/too large/);
    const endless = (async () => new Response(new ReadableStream({ pull(c) { c.enqueue(new Uint8Array(1_000_000)); } }))) as unknown as typeof fetch;      // no length given, and no end
    await expect(getText(endless, "https://example.com/feed.xml", "public")).rejects.toThrow(/too large/);
    await expect(getText((async () => new Response("no", { status: 500 })) as unknown as typeof fetch, "https://example.com/feed.xml", "public")).rejects.toThrow(/500/);
    expect(await getText(ok("fine"), "https://example.com/feed.xml", "public")).toBe("fine");
  });
});

describe("each source, read from what the real site sent", () => {
  const read = async (address: string, p = profile()) => readSource({ ...classifySource(address)! }, p, site().fetch);
  it("a company's board: Greenhouse, Lever (with its own remote flag and pay), Ashby", async () => {
    const gh = await read("boards.greenhouse.io/figma");
    expect(gh).toHaveLength(8);
    expect(gh[0]).toMatchObject({ company: "Figma", url: expect.stringContaining("boards.greenhouse.io/figma/jobs/"), remote: null });
    const lv = await read("jobs.lever.co/palantir");
    expect(lv.map((l) => l.remote)).toContain(true);
    expect(lv.find((l) => l.remote === true)).toMatchObject({ salaryMin: 190000, salaryMax: 240000, location: expect.stringContaining("Remote - US") });
    expect(lv.find((l) => l.remote === false)).toBeTruthy();
    const ab = await read("jobs.ashbyhq.com/ramp");
    expect(ab.find((l) => l.title === "Product Designer")).toMatchObject({ remote: true, company: "Ramp", salaryMax: expect.any(Number) });
  });
  it("the collectors, each to one shape", async () => {
    const wwr = await read("weworkremotely.com");
    expect(wwr.find((l) => l.company === "GitLab")).toMatchObject({ title: expect.stringContaining("Staff Product Designer"), location: "EMEA Only", remote: true });
    const jb = await read("jobicy.com");
    expect(jb.find((l) => l.title === "Product Designer, Money")).toMatchObject({ company: "Consensys", salaryMin: 125000, salaryMax: 195000 });
    const rok = await read("remoteok.com");
    expect(rok.find((l) => l.company === "Mind Computing")).toMatchObject({ location: "US Only", salaryMax: 85000 });
    const him = await read("himalayas.app");
    expect(him.find((l) => l.company === "DecisionPoint Corporation")).toMatchObject({ location: "United States", url: expect.stringContaining("himalayas.app/companies/") });
    const dr = await read("dribbble.com/jobs");
    expect(dr.find((l) => l.company === "Pika")).toMatchObject({ title: "Senior Product Designer", location: "Palo Alto, CA", remote: null });
  });
  it("sites that can search are asked for the profile's terms, and the others for their whole feed", async () => {
    const s = site();
    for (const a of ["himalayas.app", "jobicy.com", "dribbble.com/jobs", "weworkremotely.com", "remoteok.com"]) await readSource(classifySource(a)!, profile({ includeTitles: ["Product Designer", "Head of Design"], keywords: [] }), s.fetch);
    const has = (host: string) => s.calls.filter((u) => u.includes(host));
    expect(has("himalayas.app").map(decodeURIComponent)).toEqual(expect.arrayContaining([expect.stringContaining("q=Product Designer"), expect.stringContaining("q=Head of Design")]));
    expect(has("jobicy.com")).toHaveLength(2);
    expect(has("dribbble.com").map(decodeURIComponent)[0]).toContain("keyword=Product Designer");
    expect(has("weworkremotely.com")).toEqual(["https://weworkremotely.com/remote-jobs.rss"]);
    expect(has("remoteok.com")).toEqual(["https://remoteok.com/api"]);
  });
});

describe("a run", () => {
  let sql: Sql;
  let deps: Deps;
  const device = deviceToken();
  let clock = new Date("2027-01-02T06:41:00Z");
  const set = (p: Record<string, unknown>) => sql.query("update career_config set enabled = $1, settings = $2::text::jsonb where id = 1", [p.enabled !== false, JSON.stringify(p)]);
  const roles = () => sql.query<any>("select * from career_opportunities order by title, id");
  const run = (s = site()) => runDiscovery(sql, { fetch: s.fetch, now: () => clock });
  const all = ["weworkremotely.com", "jobicy.com", "remoteok.com", "himalayas.app", "dribbble.com/jobs", "boards.greenhouse.io/figma", "jobs.lever.co/palantir", "jobs.ashbyhq.com/ramp"];
  const settings = (extra: Record<string, unknown> = {}) => ({ enabled: true, includeTitles: TITLES, excludeTitles: EXCLUDE, region: "usRemote", sources: all.map((a) => ({ address: a })), ...extra });

  beforeEach(async () => {
    ({ sql } = await testDatabase());
    const provider = await fakeProvider();
    deps = { sql, authenticator: provider.authenticator(), now: () => clock, fetch: site().fetch };
    await sql.query("update config set device_token_hash = $1", [device.hash]);
    clock = new Date("2027-01-02T06:41:00Z");
  });

  it("does nothing while the feature is off", async () => {
    const s = site();
    const r = await run(s);
    expect(r).toMatchObject({ skipped: "off", sources: [] });
    expect(s.calls).toEqual([]);
    await set({ enabled: false });
    expect((await run(s)).skipped).toBe("off");
    expect(await roles()).toEqual([]);
  });

  it("keeps the roles the profile fits, from every source, and says why it left the others out", async () => {
    await set(settings());
    const r = await run();
    expect(r.sources).toHaveLength(8);
    expect(r.sources.every((s) => s.ok)).toBe(true);
    const titles = (await roles()).map((x) => `${x.company}: ${x.title}`);
    expect(titles).toEqual(expect.arrayContaining(["Consensys: Product Designer, Money", "Seat Geek: Senior UX Designer", "Ramp: Product Designer", "Findem: Senior UX Designer (Contractor)", "Mind Computing: UI/UX Designer (Remote Opportunity)"]));
    expect(titles.join("|")).not.toMatch(/Chip|RTL|Policy Design|Account Executive|Motion Designer/);
    const figma = r.sources.find((s) => s.name === "Figma")!;
    expect(figma).toMatchObject({ fetched: 8, kept: 0 });
    expect(figma.dropped).toMatchObject({ "not-remote": expect.any(Number) });
    expect(r.sources.find((s) => s.name === "GitLab" || s.name === "We Work Remotely")!.dropped).toMatchObject({ "outside-us": 2 });
    expect(r.added).toBe(r.found);
    const row = (await roles()).find((x) => x.company === "Consensys");
    expect(row).toMatchObject({ type: "job", source_name: "Jobicy", remote_eligibility: "eligible", status: "open", user_state: "open", missed_runs: 0, seen_at: null, priority: "Medium" });
    expect(row.url).toMatch(/^https:\/\/jobicy\.com\/jobs\//);
    expect((await roles()).find((x) => x.company === "Ramp" && x.title === "Product Designer")).toMatchObject({ remote_eligibility: "unclear" });
  });

  it("records each source's last check, and what a status says of them", async () => {
    await set(settings());
    await run();
    const status = await careerStatus(sql);
    expect(status.sources).toHaveLength(8);
    expect(status.sources.find((s) => s.name === "Jobicy")).toMatchObject({ kind: "jobicy", address: "https://jobicy.com", ok: true, error: null, checkedAt: "2027-01-02T06:41:00.000Z" });
    expect(status.lastRunAt).toBe("2027-01-02T06:41:00.000Z");
    expect(status.roles).toBe((await roles()).length);
    expect(status.roles).toBeGreaterThan(0);
  });

  it("finds nothing new the second time, and changes nothing but the times", async () => {
    await set(settings());
    await run();
    const before = await roles();
    clock = new Date("2027-01-03T06:41:00Z");
    const r = await run();
    expect(r).toMatchObject({ added: 0, markedStale: 0, removed: 0 });
    const after = await roles();
    expect(after.map((x) => x.id)).toEqual(before.map((x) => x.id));
    expect(new Date(after[0].last_seen_at).toISOString()).toBe("2027-01-03T06:41:00.000Z");
    expect(new Date(after[0].first_seen_at).toISOString()).toBe("2027-01-02T06:41:00.000Z");
  });

  it("is one role when a collector and the company's own board list it, linked to the board", async () => {
    await set(settings({ sources: [{ address: "jobs.ashbyhq.com/ramp" }] }));
    // a collector that also carries Ramp's Product Designer
    const dribbble = fixture("dribbble.rss").replace("Codeway is hiring for a position of Product Designer (Mobile Apps) in Barcelona, Spain", "Ramp is hiring for a position of Product Designer in Remote - US");
    await set(settings({ sources: [{ address: "dribbble.com/jobs" }] }));
    await run(site({ "dribbble.com": dribbble }));
    let rows = (await roles()).filter((x) => x.company === "Ramp" && x.title === "Product Designer");
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ source_name: "Dribbble" });
    await set(settings({ sources: [{ address: "dribbble.com/jobs" }, { address: "jobs.ashbyhq.com/ramp" }] }));
    const r = await run(site({ "dribbble.com": dribbble }));
    rows = (await roles()).filter((x) => x.company === "Ramp" && x.title === "Product Designer");
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ source_name: "Ramp", source_address: "https://jobs.ashbyhq.com/ramp", url: expect.stringContaining("jobs.ashbyhq.com/ramp/") });
    expect(rows[0].sources.map((s: any) => s.name)).toEqual(["Dribbble"]);
    expect(r.found).toBe(r.added + r.updated);
    // both listing it in one run from the start is one role too
    await sql.query("delete from career_opportunities");
    await run(site({ "dribbble.com": dribbble }));
    rows = (await roles()).filter((x) => x.company === "Ramp" && x.title === "Product Designer");
    expect(rows).toHaveLength(1);
    expect(rows[0].source_name).toBe("Ramp");
  });

  it("marks a role stale after three runs that did not find it, and opens it again if it returns", async () => {
    await set(settings({ sources: [{ address: "jobicy.com" }] }));
    await run();
    const count = (await roles()).length;
    expect(count).toBeGreaterThan(1);
    const gone = site({ "jobicy.com": JSON.stringify({ jobs: [] }) });
    for (let i = 1; i <= STALE_AFTER_MISSED_RUNS; i++) {
      clock = new Date(clock.getTime() + 86_400_000);
      const r = await run(gone);
      expect(r.markedStale).toBe(i === STALE_AFTER_MISSED_RUNS ? count : 0);
      expect((await roles()).every((x) => x.missed_runs === i && x.status === (i === STALE_AFTER_MISSED_RUNS ? "stale" : "open"))).toBe(true);
    }
    clock = new Date(clock.getTime() + 86_400_000);
    expect((await run(gone)).markedStale).toBe(0);      // not counted further
    expect((await roles()).every((x) => x.missed_runs === 3)).toBe(true);
    await run();
    expect((await roles()).every((x) => x.missed_runs === 0 && x.status === "open")).toBe(true);
  });

  it("does not blame a role on a source that could not be read, and one source failing stops no other", async () => {
    await set(settings({ sources: [{ address: "jobicy.com" }, { address: "remoteok.com" }] }));
    await run();
    const before = (await roles()).length;
    const broken = site({ "jobicy.com": () => new Response("nope", { status: 503 }) });
    for (let i = 0; i < 4; i++) {
      clock = new Date(clock.getTime() + 86_400_000);
      const r = await run(broken);
      expect(r.sources.find((s) => s.name === "Jobicy")).toMatchObject({ ok: false, error: "The site answered 503." });
      expect(r.sources.find((s) => s.name === "Remote OK")).toMatchObject({ ok: true });
    }
    const rows = await roles();
    expect(rows).toHaveLength(before);
    expect(rows.every((x) => x.status === "open" && x.missed_runs === 0)).toBe(true);
    const status = await careerStatus(sql);
    expect(status.sources.find((s) => s.name === "Jobicy")).toMatchObject({ ok: false, error: "The site answered 503." });
  });

  it("drops the status of a source taken out of the profile, and old stale and dismissed roles", async () => {
    await set(settings({ sources: [{ address: "jobicy.com" }, { address: "remoteok.com" }] }));
    await run();
    await set(settings({ sources: [{ address: "jobicy.com" }] }));
    clock = new Date("2027-01-03T06:41:00Z");
    await run();
    expect((await careerStatus(sql)).sources.map((s) => s.name)).toEqual(["Jobicy"]);
    await sql.query("update career_opportunities set user_state = 'dismissed', last_seen_at = '2026-09-01T00:00:00Z' where company = 'Consensys'");
    await sql.query("update career_opportunities set status = 'stale', last_seen_at = '2026-12-30T00:00:00Z' where company = 'Findem'");
    clock = new Date("2027-01-04T06:41:00Z");
    const r = await run(site({ "jobicy.com": JSON.stringify({ jobs: [] }) }));
    expect(r.removed).toBe(1);
    expect((await roles()).map((x) => x.company)).not.toContain("Consensys");
  });

  it("can be asked for by the app, with the device token and not without", async () => {
    await set(settings({ sources: [{ address: "jobicy.com" }] }));
    const call = async (token?: string) => handleSync(new Request(`${ORIGIN}/api/sync/career-run`, { method: "POST", headers: token ? { authorization: "Bearer " + token } : {}, body: "{}" }), deps);
    expect((await call()).status).toBe(401);
    expect((await call("wrong")).status).toBe(401);
    const res = await call(device.token);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ skipped: null, added: expect.any(Number), sources: [expect.objectContaining({ name: "Jobicy", ok: true })] });
    await sql.query("update config set enabled = false");
    expect((await call(device.token)).status).toBe(503);
  });

  it("makes the same opening of one company and title whatever the case or punctuation", () => {
    expect(fingerprintOf({ company: "Acme, Inc.", title: "Sr. Product Designer" })).toBe(fingerprintOf({ company: "ACME Inc", title: "sr product-designer" }));
  });
});
