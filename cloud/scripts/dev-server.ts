// A local stand-in for the deployment, for trying the Mac app against invented notes without Supabase or Vercel: the real handlers over an
// in-process Postgres (PGlite) that starts empty, with a device token it prints, and `POST /dev/call` to call a tool as an AI client. Usage: npx tsx scripts/dev-server.ts [port]
import { createServer } from "node:http";
import { PGlite } from "@electric-sql/pglite";
import { readdirSync, readFileSync } from "node:fs";
import { createHash, randomBytes } from "node:crypto";
import { Authenticator } from "../src/auth.js";
import { handleMcp, handleRoot, handleWellKnown, type Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { Toolbox } from "../src/tools.js";
import { loadConfig } from "../src/store.js";
import type { Sql } from "../src/sql.js";

const db = new PGlite();
await db.exec("create role anon; create role authenticated;");
const migrations = new URL("../supabase/migrations/", import.meta.url);
for (const file of readdirSync(migrations).filter((f) => f.endsWith(".sql")).sort()) await db.exec(readFileSync(new URL(file, migrations), "utf8"));
const sql: Sql = { async query<T>(text: string, params: unknown[] = []) { return (await db.query(text, params as never[])).rows as T[]; } };
const token = process.env.DEV_DEVICE_TOKEN ?? randomBytes(24).toString("hex");
await sql.query("update config set device_token_hash = $1", [createHash("sha256").update(token).digest("hex")]);
const deps: Deps = { sql, authenticator: new Authenticator() };

const port = Number(process.argv[2] ?? 0);
const server = createServer(async (req, res) => {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(c as Buffer);
  const url = `http://${req.headers.host}${req.url}`;
  const request = new Request(url, { method: req.method, headers: req.headers as Record<string, string>, body: ["GET", "HEAD"].includes(req.method ?? "GET") ? undefined : Buffer.concat(chunks) });
  const path = new URL(url).pathname;
  // Only here, on this Mac's loopback: a tool called as a signed-in AI client would call it, without the sign-in, so that a test can play one.
  const dev = path === "/dev/call" ? async () => {
    const { name, args } = JSON.parse(Buffer.concat(chunks).toString("utf8")) as { name: string; args: Record<string, unknown> };
    const config = await loadConfig(sql);
    const result = await new Toolbox(sql, config.settings, () => new Date()).call(name, args, { label: "ChatGPT", scope: "contribute" });
    return new Response(JSON.stringify({ isError: result.isError, value: result.value }), { headers: { "content-type": "application/json" } });
  } : null;
  const response = dev ? await dev() : path.startsWith("/api/sync/") ? await handleSync(request, deps)
    : path === "/mcp" ? await handleMcp(request, deps)
    : path.startsWith("/.well-known/") ? await handleWellKnown(request, deps)
    : handleRoot(request);
  res.writeHead(response.status, Object.fromEntries(response.headers));
  res.end(Buffer.from(await response.arrayBuffer()));
});
server.listen(port, "127.0.0.1", () => {
  const addr = server.address();
  console.log(JSON.stringify({ url: `http://127.0.0.1:${typeof addr === "object" && addr ? addr.port : port}`, token }));
});
