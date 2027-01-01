import { beforeEach, describe, expect, it } from "vitest";
import type { Sql } from "../src/sql.js";
import { careerStatus } from "../src/career/index.js";
import { handleSync } from "../src/sync.js";
import { deviceToken, fakeProvider, ORIGIN, testDatabase } from "./helpers.js";
import type { Deps } from "../src/http.js";

let sql: Sql;
let deps: Deps;
const device = deviceToken();
const clock = new Date("2027-01-02T09:00:00Z");

const seed = (id: string, o: Record<string, unknown> = {}) => {
  const r = { company: "Acme", title: "Product Designer", status: "open", priority: null, user_state: "open", seen_at: null, fit_summary: null, first_seen_at: "2027-01-01T00:00:00Z", ...o };
  return sql.query(
    `insert into career_opportunities (id, source_name, company, title, url, status, priority, user_state, seen_at, fit_summary, first_seen_at, location_text, remote_eligibility, salary_text)
     values ($1, 'Jobicy', $2, $3, $4, $5, $6, $7, $8, $9, $10, 'Remote - US', 'eligible', '$200k')`,
    [id, r.company, r.title, `https://example.com/${id}`, r.status, r.priority, r.user_state, r.seen_at, r.fit_summary, r.first_seen_at]);
};
const call = async (op: string, body: unknown = {}) => {
  const res = await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers: { authorization: "Bearer " + device.token }, body: JSON.stringify(body) }), { ...deps, evaluation: null });
  return { status: res.status, body: (await res.json()) as any };
};

beforeEach(async () => {
  ({ sql } = await testDatabase());
  const provider = await fakeProvider();
  deps = { sql, authenticator: provider.authenticator(), now: () => clock };
  await sql.query("update config set device_token_hash = $1", [device.hash]);
});

describe("the roles the apps read", () => {
  it("lists what is new by default, the strongest first and then the newest, with the counts of every filter", async () => {
    await seed("a", { priority: "Low" });
    await seed("b", { priority: "High", first_seen_at: "2027-01-01T01:00:00Z" });
    await seed("c", { priority: "High", first_seen_at: "2027-01-01T05:00:00Z" });
    await seed("d", { priority: null });
    await seed("e", { priority: "Medium" });
    await seed("seen", { seen_at: "2027-01-01T12:00:00Z" });
    await seed("gone", { status: "stale" });
    await seed("kept", { user_state: "saved" });
    await seed("no", { user_state: "dismissed" });
    const r = await call("career-roles");
    expect(r.status).toBe(200);
    expect(r.body.roles.slice(0, 5).map((x: any) => x.id)).toEqual(["c", "b", "e", "a", "d"]);
    expect(r.body.roles.map((x: any) => x.id)).not.toContain("seen");
    expect(r.body.counts).toEqual({ new: 5, open: 6, saved: 1, dismissed: 1 });
  });

  it("says what a card says, and not how the role was found", async () => {
    await seed("a", { priority: "High", fit_summary: "A staff role." });
    const [role] = (await call("career-roles")).body.roles;
    expect(role).toEqual({
      id: "a", type: "job", company: "Acme", title: "Product Designer", url: "https://example.com/a", applyUrl: null, location: "Remote - US", eligibility: "eligible", salaryText: "$200k",
      postedAt: null, firstSeenAt: "2027-01-01T00:00:00.000Z", priority: "High", fitSummary: "A staff role.", caveats: null, listed: true, seen: false, userState: "open",
    });
  });

  it("filters: open has what is listed and not acted on, saved keeps a role that is gone (marked), dismissed has what was dismissed", async () => {
    await seed("new");
    await seed("seen", { seen_at: "2027-01-01T12:00:00Z" });
    await seed("gone", { status: "stale" });
    await seed("saved", { user_state: "saved" });
    await seed("savedgone", { user_state: "saved", status: "stale" });
    await seed("no", { user_state: "dismissed" });
    const ids = async (filter: string) => (await call("career-roles", { filter })).body.roles.map((x: any) => x.id).sort();
    expect(await ids("new")).toEqual(["new"]);
    expect(await ids("open")).toEqual(["new", "seen"]);
    expect(await ids("saved")).toEqual(["saved", "savedgone"]);
    expect(await ids("dismissed")).toEqual(["no"]);
    expect(await ids("nonsense")).toEqual(["new"]);
    const saved = (await call("career-roles", { filter: "saved" })).body.roles;
    expect(saved.find((x: any) => x.id === "savedgone").listed).toBe(false);
    expect(saved.find((x: any) => x.id === "saved").listed).toBe(true);
  });

  it("searches company, title and the fit summary, as text and not as a pattern", async () => {
    await seed("a", { company: "Ramp", title: "Staff Designer" });
    await seed("b", { company: "Linear", title: "Designer", fit_summary: "Works close to engineering." });
    await seed("c", { company: "100% Co", title: "Designer" });
    const ids = async (search: string) => (await call("career-roles", { search })).body.roles.map((x: any) => x.id).sort();
    expect(await ids("ramp")).toEqual(["a"]);
    expect(await ids("engineering")).toEqual(["b"]);
    expect(await ids("staff")).toEqual(["a"]);
    expect(await ids("100%")).toEqual(["c"]);
    expect(await ids("%")).toEqual(["c"]);
    expect(await ids("_")).toEqual([]);
    expect(await ids("'; drop table career_opportunities; --")).toEqual([]);
    expect((await call("career-roles")).body.roles).toHaveLength(3);
  });

  it("marks the roles that were on the screen as seen, once, and the badge and the filter agree", async () => {
    await seed("a");
    await seed("b");
    await seed("c");
    const first = await call("career-seen", { ids: ["a", "b", "nothing", 7] });
    expect(first.body.counts).toEqual({ new: 1, open: 3, saved: 0, dismissed: 0 });
    expect((await call("career-roles")).body.roles.map((x: any) => x.id)).toEqual(["c"]);
    const seenAt = async () => (await sql.query<{ seen_at: Date }>("select seen_at from career_opportunities where id = 'a'"))[0]!.seen_at.toISOString();
    expect(await seenAt()).toBe(clock.toISOString());
    deps = { ...deps, now: () => new Date("2027-01-03T09:00:00Z") };
    await call("career-seen", { ids: ["a"] });
    expect(await seenAt()).toBe(clock.toISOString());      // not moved
    expect((await call("career-seen", {})).body.counts.new).toBe(1);
    expect((await careerStatus(sql)).counts.new).toBe(1);
  });

  it("saves, dismisses and puts back, marks the role seen, and a dismissed role is not listed again", async () => {
    await seed("a", { priority: "High" });
    const saved = await call("career-act", { id: "a", state: "saved" });
    expect(saved.body.role).toMatchObject({ id: "a", userState: "saved", seen: true });
    expect(saved.body.counts).toEqual({ new: 0, open: 0, saved: 1, dismissed: 0 });
    const dismissed = await call("career-act", { id: "a", state: "dismissed" });
    expect(dismissed.body.counts).toEqual({ new: 0, open: 0, saved: 0, dismissed: 1 });
    for (const filter of ["new", "open", "saved"]) expect((await call("career-roles", { filter })).body.roles).toEqual([]);
    expect((await call("career-act", { id: "a", state: "open" })).body.role.userState).toBe("open");
    expect((await call("career-roles", { filter: "open" })).body.roles).toHaveLength(1);
  });

  it("refuses a state that is not one, and a role that is not there", async () => {
    await seed("a");
    expect((await call("career-act", { id: "a", state: "deleted" })).status).toBe(400);
    expect((await call("career-act", { id: "zzz", state: "saved" })).status).toBe(400);
    expect((await call("career-act", { state: "saved" })).status).toBe(400);
    expect((await call("career-roles")).body.roles[0].userState).toBe("open");
  });

  it("deletes the roles and what each source said, and keeps the month's use of the model", async () => {
    await seed("a");
    await sql.query("insert into career_sources (kind, address, name) values ('jobicy', 'https://jobicy.com', 'Jobicy')");
    await sql.query("insert into career_usage (month, calls, cost_usd) values ('2027-01', 3, 0.01)");
    const r = await call("career-delete");
    expect(r.body).toEqual({ deleted: 1 });
    expect((await call("career-roles")).body).toEqual({ roles: [], counts: { new: 0, open: 0, saved: 0, dismissed: 0 } });
    expect((await careerStatus(sql)).sources).toEqual([]);
    expect(await sql.query("select calls from career_usage")).toEqual([{ calls: 3 }]);
  });

  it("answers only a paired device", async () => {
    for (const op of ["career-roles", "career-seen", "career-act", "career-delete"]) {
      const res = await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", body: "{}" }), deps);
      expect(res.status, op).toBe(401);
    }
  });
});
