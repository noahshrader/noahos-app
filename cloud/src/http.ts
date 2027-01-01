import type { Sql } from "./sql.js";
import { Authenticator, NO_TOKEN, normalizedIssuer } from "./auth.js";
import { loadConfig, type Config } from "./store.js";
import { RpcServer } from "./rpc.js";

export interface Deps {
  sql: Sql;
  authenticator: Authenticator;
  now?: () => Date;
  /** Overrides the address the server is reached at (for a staging deployment); otherwise the request's own. */
  publicURL?: string;
  log?: (line: Record<string, unknown>) => void;
  /** How Career Discovery reads the job sites (tests give it saved responses); the runtime's own `fetch` when absent. */
  fetch?: typeof fetch;
  /** The model that reads roles (tests give a stand-in; absent, the environment's `OPENAI_API_KEY` and `CAREER_MODEL`; null, none). */
  evaluation?: { evaluator: import("./career/model.js").Evaluator; model: string } | null;
}

const HEADERS = { "Cache-Control": "no-store" };

export function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...HEADERS, "Content-Type": "application/json", ...headers } });
}

export function text(status: number, body: string, headers: Record<string, string> = {}): Response {
  return new Response(body, { status, headers: { ...HEADERS, "Content-Type": "text/plain; charset=utf-8", ...headers } });
}

/** Runs a handler; an error it did not expect is a plain 500, and the log says only what kind of error it was, never its message (which can quote a note). */
export async function guarded(deps: Pick<Deps, "log">, handler: () => Promise<Response> | Response): Promise<Response> {
  try {
    return await handler();
  } catch (error) {
    const e = error as { name?: string; code?: string };
    deps.log?.({ event: "error", name: e?.name ?? "Error", code: e?.code });
    return json(500, { error: "Something went wrong on the server." });
  }
}

const notAllowed = (allowed: string) => text(405, "Method not allowed.\n", { Allow: allowed });

/** The address this server is reached at: the one configured, else the one the request came to. */
export function originOf(request: Request, deps: Deps): string {
  if (deps.publicURL) return deps.publicURL.replace(/\/+$/, "");
  const url = new URL(request.url);
  const host = request.headers.get("x-forwarded-host") ?? url.host;
  const proto = request.headers.get("x-forwarded-proto")?.split(",")[0]?.trim() ?? url.protocol.replace(":", "");
  return `${proto}://${host}`;
}

function audiencesFor(origin: string, config: Config): string[] {
  const out = new Set<string>([origin, origin + "/mcp"]);
  const configured = config.settings.publicURL.trim().replace(/\/+$/, "");
  if (configured) { out.add(configured.replace(/\/mcp$/, "")); out.add(configured.replace(/\/mcp$/, "") + "/mcp"); }
  const extra = config.settings.provider.audience.trim();
  if (extra) out.add(extra);
  return [...out];
}

function metadataURL(origin: string): string {
  return `${origin}/.well-known/oauth-protected-resource/mcp`;
}

/** `GET /`: what answers a person who opens the address. */
export function handleRoot(request: Request): Response {
  if (request.method !== "GET" && request.method !== "HEAD") return notAllowed("GET, HEAD");
  return text(200, "NoahOS MCP server. Connect an MCP client to /mcp.\n");
}

/** `/.well-known/oauth-protected-resource`: what an OAuth client needs to sign in (RFC 9728). */
export async function handleWellKnown(request: Request, deps: Deps): Promise<Response> {
  if (request.method !== "GET" && request.method !== "HEAD") return notAllowed("GET, HEAD");
  const config = await loadConfig(deps.sql);
  const issuer = normalizedIssuer(config.settings.provider.issuer);
  if (!config.enabled || !issuer) return text(404, "Not found.\n");
  return json(200, { resource: originOf(request, deps) + "/mcp", authorization_servers: [issuer], bearer_methods_supported: ["header"], resource_name: "NoahOS" });
}

/** `POST /mcp`: JSON-RPC, only from a caller that is known, and only from something that is not a web page (`MCPHTTPRouter`). */
export async function handleMcp(request: Request, deps: Deps): Promise<Response> {
  if (request.method !== "POST") return notAllowed("POST");
  if (request.headers.get("origin") !== null) return json(403, { error: "Requests from web pages are not accepted." });
  const config = await loadConfig(deps.sql);
  if (!config.enabled) return json(503, { error: "The cloud copy is switched off." });
  const origin = originOf(request, deps);
  const result = await deps.authenticator.authenticate(request.headers.get("authorization"), config.settings.provider, audiencesFor(origin, config));
  if (!result.granted) {
    if (result.reason !== NO_TOKEN) deps.log?.({ event: "refused", reason: result.reason });
    if (result.forbidden) return json(403, { error: "This sign-in is not allowed to use this workspace." });
    const issuer = normalizedIssuer(config.settings.provider.issuer);
    let challenge = 'Bearer realm="NoahOS"';
    if (issuer) challenge += `, resource_metadata="${metadataURL(origin)}"`;
    return json(401, { error: "A valid token is needed." }, { "WWW-Authenticate": challenge });
  }
  if (!request.headers.get("content-type")?.toLowerCase().startsWith("application/json")) return json(415, { error: "Send the request as application/json." });
  const body = await request.text();
  if (body.length > 1_000_000) return json(413, { error: "The request is too large." });
  const server = new RpcServer(deps.sql, config.settings, "cloud-1", deps.now, (tool, isError, client, bytes) => deps.log?.({ event: "tool", tool, isError, client, bytes }));
  const reply = await server.handle(body, result.principal);
  return reply.kind === "accepted" ? new Response(null, { status: 202, headers: HEADERS }) : json(200, reply.body);
}
