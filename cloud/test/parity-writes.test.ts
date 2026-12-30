import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { handleMcp, type Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { ORIGIN, deviceToken, fakeProvider, rpcRequest, sha, testDatabase, upload } from "./helpers.js";

// The contribution tools as the Swift ones answered and wrote over an invented workspace (`CloudGolden.writeTheContributionScenarios`), replayed against the cloud copy: each answer must be
// the Swift answer (but for the note that it waits for the Mac), and the note the Swift tool wrote must be the note the cloud copy shows at once. Between the calls the "Mac" applies
// what is waiting, as it does when it runs, and the person edits or removes notes.
type Step =
  | { op: "call"; name: string; args: any; isError: boolean; value: any; note?: string }
  | { op: "clock"; at: string }
  | { op: "edit"; path: string; text: string }
  | { op: "remove"; path: string };
interface Scenario { name: string; settings: Record<string, any>; uploads: any[]; steps: Step[]; now: string }
const golden = JSON.parse(readFileSync(new URL("./golden/writes.json", import.meta.url), "utf8")) as { scenarios: Scenario[] };

/** Strings in one Unicode form (the Mac's file system hands names back decomposed), and without file times (the Swift ones are the time the test ran; the copy's are the contribution's). */
function plain(v: any): any {
  if (typeof v === "string") return v.normalize("NFC");
  if (Array.isArray(v)) return v.map(plain);
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v).filter(([k]) => k !== "modified").map(([k, x]) => [k, plain(x)]));
  return v;
}

/** What the cloud copy says that the Mac's tools do not: the note waits for the Mac. */
function withoutSyncNote(value: any, complete = true): any {
  const v = structuredClone(value);
  if (!complete && typeof v?.link === "string") delete v.link;      // a copy that lacks some notes cannot tell that a name is a note's alone, and links by path (always right)
  if (v && v.sync === "pending") { delete v.sync; delete v.message; }
  if (v?.connection !== undefined && v?.can_contribute !== undefined) delete v.connection;
  return plain(v);
}

describe.each(golden.scenarios)("write parity: $name", (scenario) => {
  it("answers and writes as the Mac does", async () => {
    const { sql } = await testDatabase();
    const provider = await fakeProvider();
    const device = deviceToken();
    await sql.query("update config set device_token_hash = $1", [device.hash]);
    let clock = new Date(scenario.now);
    const deps: Deps = { sql, authenticator: provider.authenticator(), now: () => clock };
    const settings = { ...scenario.settings, provider: { issuer: "https://noahos.example.authkit.app", audience: "client_TEST", allowedSubjects: ["user_1"], scope: "contribute" }, publicURL: ORIGIN };
    const post = async (op: string, body: unknown) => (await (await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers: { authorization: "Bearer " + device.token }, body: JSON.stringify(body) }), deps)).json()) as any;
    await post("settings", { settings });
    for (let i = 0; i < scenario.uploads.length; i += 5) expect((await post("notes", { notes: scenario.uploads.slice(i, i + 5) })).rejected).toEqual([]);
    const token = await provider.token();
    let calls = 0;
    for (const step of scenario.steps) {
      if (step.op === "clock") { clock = new Date(step.at); continue; }
      if (step.op === "edit") { await post("notes", { notes: [upload(step.path, step.text, { modified: clock.toISOString() })] }); continue; }
      if (step.op === "remove") { await post("remove", { paths: [step.path] }); continue; }
      const label = `${step.name} ${JSON.stringify(step.args).slice(0, 200)}`;
      const res = await handleMcp(rpcRequest("tools/call", { name: step.name, arguments: step.args }, token), deps);
      const answer = (await res.json()) as any;
      const value = JSON.parse(answer.result.content[0].text);
      expect(answer.result.isError, label).toBe(step.isError);
      expect(withoutSyncNote(value, scenario.settings.namesComplete), label).toEqual(withoutSyncNote(step.value, scenario.settings.namesComplete));
      if (step.note !== undefined) {
        const row = (await sql.query<any>("select body, sha from notes where path = $1", [step.value.path]))[0];
        expect(row?.body, `${label}: the note shown at once`).toBe(step.note);      // byte for byte, as the Mac wrote it
        expect(row?.sha).toBe(sha(step.note));
      }
      // The Mac runs: it applies what waits, and says where and how.
      for (const op of (await post("pending", {})).ops) {
        const path = step.value.path ?? op.path;
        const text = op.kind === "append" ? undefined : op.text;
        await post("ack", { id: op.id, state: "applied", path, sha: step.value.version ?? (text ? sha(text) : undefined), bodySha: op.bodySha });
      }
      calls++;
    }
    expect(calls).toBeGreaterThanOrEqual(scenario.name === "everything open" ? 60 : 3);
  });
});
