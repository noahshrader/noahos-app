import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { handleMcp, type Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { ORIGIN, deviceToken, fakeProvider, rpcRequest, testDatabase } from "./helpers.js";

// What the Swift MCP tools answered over an invented workspace (`CloudGolden` in Tests/NoahOSCoreTests/CloudSyncTests.swift), replayed against the cloud copy built
// from the same notes as the Mac sends them. Regenerate the fixture when a tool's behavior changes.
interface Call { method: string; params: unknown; result: any; error: any }
interface Scenario { name: string; settings: Record<string, any>; uploads: any[]; calls: Call[]; now: string }
const golden = JSON.parse(readFileSync(new URL("./golden/mcp.json", import.meta.url), "utf8")) as { scenarios: Scenario[] };

/** What the cloud copy deliberately does differently in this phase, taken out of both sides before they are compared. */
function normalize(method: string, params: any, result: any): any {
  if (!result) return result;
  const r = structuredClone(result);
  if (method === "initialize") delete r.serverInfo.version;
  if (method === "tools/call") {
    const text = r.content?.[0]?.text;
    const value = text ? JSON.parse(text) : undefined;
    if (params.name === "get_context" && value) { delete value.writable_folders; delete value.can_contribute; delete value.connection; }
    return { isError: r.isError, value };
  }
  return r;
}

describe.each(golden.scenarios)("parity: $name", (scenario) => {
  it("answers as the Mac does", async () => {
    const { sql } = await testDatabase();
    const provider = await fakeProvider();
    const device = deviceToken();
    await sql.query("update config set device_token_hash = $1", [device.hash]);
    const deps: Deps = { sql, authenticator: provider.authenticator(), now: () => new Date(scenario.now) };
    const settings = { ...scenario.settings, provider: { issuer: "https://noahos.example.authkit.app", audience: "client_TEST", allowedSubjects: ["user_1"], scope: "read" }, publicURL: ORIGIN };
    const post = async (op: string, body: unknown) => handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers: { authorization: "Bearer " + device.token }, body: JSON.stringify(body) }), deps);
    expect((await post("settings", { settings })).status).toBe(200);
    for (let i = 0; i < scenario.uploads.length; i += 5) {
      const res = await (await post("notes", { notes: scenario.uploads.slice(i, i + 5) })).json() as any;
      expect(res.rejected).toEqual([]);
    }
    const token = await provider.token();
    const copyOnly = scenario.name.includes("copied"); // the Mac's tools read the whole workspace here, the cloud only what was copied
    let compared = 0;
    for (const call of scenario.calls) {
      const res = await handleMcp(rpcRequest(call.method, call.params, token), deps);
      const body = (await res.json()) as any;
      if (copyOnly) {
        if (call.method === "tools/call") {
          // Only names of notes and folders are checked: a note's own text may mention a note that was not copied.
          const text = body.result?.content?.[0]?.text;
          const names: string[] = [];
          const walk = (v: any, key = "") => {
            if (typeof v === "string" && ["path", "linked_from", "readable_folders"].includes(key)) names.push(v);
            else if (Array.isArray(v)) v.forEach((x) => walk(x, key));
            else if (v && typeof v === "object") Object.entries(v).forEach(([k, x]) => walk(x, k));
          };
          walk(text ? JSON.parse(text) : {});
          for (const n of names) expect(n, JSON.stringify(call.params)).toMatch(/^(Areas|Meetings|AI\/Instructions)(\/|$)/);
        }
        continue;
      }
      const label = `${call.method} ${JSON.stringify(call.params)}`;
      if (call.error) { expect(body.error, label).toEqual(call.error); continue; }
      expect(normalize(call.method, call.params, body.result), label).toEqual(normalize(call.method, call.params, call.result));
      compared++;
    }
    if (!copyOnly) expect(compared).toBeGreaterThanOrEqual(60);
  });
});
