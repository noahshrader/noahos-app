import { beforeEach, describe, expect, it } from "vitest";
import type { Sql } from "../src/sql.js";
import type { Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { parseCareerSettings } from "../src/career/settings.js";
import { ORIGIN, deviceToken, fakeProvider, testDatabase } from "./helpers.js";

// Career Discovery, Phase 1: the switch and the profile the Mac pushes, and what the cloud holds of them.

let sql: Sql;
let deps: Deps;
const device = deviceToken();

async function sync(op: string, body: unknown = {}, token: string | null = device.token) {
  const headers: Record<string, string> = token ? { authorization: "Bearer " + token } : {};
  const res = await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers, body: JSON.stringify(body) }), deps);
  return { status: res.status, body: (await res.json()) as any };
}

const profile = (extra: Record<string, unknown> = {}) => ({
  enabled: true, lookingFor: "Remote product design leadership.", includeTitles: ["Product Designer"], excludeTitles: ["Intern"], keywords: ["AI"],
  sources: [{ name: "Stripe", address: "https://boards.greenhouse.io/stripe" }, { name: "Linear", address: "https://jobs.ashbyhq.com/linear" }],
  blockedCompanies: ["Acme"], region: "usRemote", salaryFloor: null, evaluationLimit: 30, ...extra,
});
const config = async () => (await sql.query<any>("select * from career_config where id = 1"))[0];

beforeEach(async () => {
  ({ sql } = await testDatabase());
  const provider = await fakeProvider();
  deps = { sql, authenticator: provider.authenticator(), now: () => new Date("2027-01-02T09:00:00Z") };
  await sql.query("update config set device_token_hash = $1", [device.hash]);
});

describe("a feature that was never turned on", () => {
  it("holds nothing, and says so", async () => {
    const r = await sync("career-status");
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ ok: true, enabled: false, updatedAt: null, lastRunAt: null, watching: 0, sources: [] });
    expect(await config()).toMatchObject({ enabled: false, settings: {} });
    for (const table of ["career_opportunities", "career_sources"]) expect(await sql.query(`select 1 from ${table}`)).toHaveLength(0);
  });
});

describe("turning it on", () => {
  it("keeps the profile, and the status reports it", async () => {
    const r = await sync("career-settings", { settings: profile() });
    expect(r.status).toBe(200);
    expect(r.body).toMatchObject({ enabled: true, watching: 2 });
    expect(r.body.updatedAt).toEqual(expect.any(String));
    const row = await config();
    expect(row.enabled).toBe(true);
    expect(row.settings).toMatchObject({ lookingFor: "Remote product design leadership.", blockedCompanies: ["Acme"], evaluationLimit: 30 });
    expect(row.settings.sources).toHaveLength(2);
    expect(row.settings.sources[0]).toEqual({ name: "Stripe", kind: "greenhouse", address: "https://boards.greenhouse.io/stripe" });
  });

  it("takes in the same profile twice as once", async () => {
    await sync("career-settings", { settings: profile() });
    const again = await sync("career-settings", { settings: profile() });
    expect(again.body).toMatchObject({ enabled: true, watching: 2 });
    expect(await sql.query("select 1 from career_config")).toHaveLength(1);
  });
});

describe("turning it off", () => {
  it("clears the profile: a feature that is off holds nothing of the person's", async () => {
    await sync("career-settings", { settings: profile() });
    const off = await sync("career-settings", { settings: profile({ enabled: false }) });
    expect(off.body).toMatchObject({ enabled: false, watching: 0 });
    expect(await config()).toMatchObject({ enabled: false, settings: {} });
  });
});

describe("what is pushed is checked", () => {
  it("works out what a source is from its address, whatever kind the app says, and drops what is none", () => {
    const r = parseCareerSettings(profile({ sources: [
      { name: "Ok", address: "boards.greenhouse.io/ok", kind: "feed" },
      { name: "Dup", address: "https://job-boards.greenhouse.io/OK/jobs/1" },
      { name: "Lever API", address: "https://api.lever.co/v0/postings/palantir?mode=json" },
      { name: "Site", address: "https://www.himalayas.app/jobs/product-designer" },
      { address: "https://weworkremotely.com/categories/remote-design-jobs" },
      { name: "Feed", address: "https://example.com/jobs/feed.xml#top" },
      { name: "Not a feed", address: "https://stripe.com/jobs" },
      { name: "Plain http", address: "http://boards.greenhouse.io/x" },
      { name: "Path", address: "https://jobs.lever.co/../admin" },
      { name: "Space", address: "https://jobs.ashbyhq.com/a b" },
      { name: "Login", address: "https://user:pw@jobs.lever.co/x" },
      { name: "Local", address: "https://localhost/feed.xml" },
      { name: "Number", address: "https://127.0.0.1/feed.xml" },
      { name: "Odd port", address: "https://example.com:8443/feed.xml" },
      { name: "Dribbble, not jobs", address: "https://dribbble.com/shots" },
      "nope", null, { name: "None" },
    ] }));
    expect(r.sources).toEqual([
      { name: "Ok", kind: "greenhouse", address: "https://boards.greenhouse.io/ok" },
      { name: "Lever API", kind: "lever", address: "https://jobs.lever.co/palantir" },
      { name: "Site", kind: "himalayas", address: "https://himalayas.app" },
      { name: "We Work Remotely", kind: "weWorkRemotely", address: "https://weworkremotely.com" },
      { name: "Feed", kind: "feed", address: "https://example.com/jobs/feed.xml" },
    ]);
  });

  it("reads the collector sites unless the profile lists its own sources, and lets the list be empty", () => {
    expect(parseCareerSettings({}).sources.map((s) => s.kind)).toEqual(["weWorkRemotely", "jobicy", "remoteOK", "himalayas", "dribbble"]);
    expect(parseCareerSettings({ sources: "all" }).sources).toHaveLength(5);
    expect(parseCareerSettings({ sources: [] }).sources).toEqual([]);
  });

  it("keeps the evaluation limit in its range and a salary floor only if it is a positive number", () => {
    expect(parseCareerSettings({ evaluationLimit: 5000 }).evaluationLimit).toBe(100);
    expect(parseCareerSettings({ evaluationLimit: 0 }).evaluationLimit).toBe(1);
    expect(parseCareerSettings({ evaluationLimit: "many" }).evaluationLimit).toBe(30);
    expect(parseCareerSettings({ salaryFloor: 150000.4 }).salaryFloor).toBe(150000);
    expect(parseCareerSettings({ salaryFloor: -1 }).salaryFloor).toBeNull();
    expect(parseCareerSettings({ region: "mars" }).region).toBe("usRemote");
  });

  it("is tolerant of nothing being pushed", () => {
    expect(parseCareerSettings(undefined)).toMatchObject({ enabled: false, evaluationLimit: 30, region: "usRemote" });
    expect(parseCareerSettings("text")).toMatchObject({ enabled: false });
  });

  it("does not turn the feature on for anything but true", () => {
    for (const v of ["true", 1, "yes", null]) expect(parseCareerSettings({ enabled: v }).enabled).toBe(false);
  });
});

describe("who may ask", () => {
  it("refuses a request that has no token, or the wrong one, for both operations", async () => {
    for (const op of ["career-settings", "career-status"]) {
      expect((await sync(op, { settings: profile() }, null)).status).toBe(401);
      expect((await sync(op, { settings: profile() }, "wrong")).status).toBe(401);
    }
    expect((await config()).enabled).toBe(false);
  });

  it("stops with the remote kill switch", async () => {
    await sql.query("update config set enabled = false");
    expect((await sync("career-status")).status).toBe(503);
    expect((await sync("career-settings", { settings: profile() })).status).toBe(503);
    expect((await config()).enabled).toBe(false);
  });
});
