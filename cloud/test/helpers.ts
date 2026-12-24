import { PGlite } from "@electric-sql/pglite";
import { readdirSync, readFileSync } from "node:fs";
import { createHash, randomBytes } from "node:crypto";
import { SignJWT, exportJWK, generateKeyPair, type JWK } from "jose";
import type { Sql } from "../src/sql.js";
import { Authenticator } from "../src/auth.js";
import type { Deps } from "../src/http.js";

/** A real Postgres in the test process, with the real migration applied. */
export async function testDatabase(): Promise<{ sql: Sql; db: PGlite }> {
  const db = new PGlite();
  // The public API roles, with the privileges Supabase gives them on every new table, so that the migrations run as they do there.
  await db.exec("create role anon; create role authenticated; alter default privileges in schema public grant all on tables to anon, authenticated;");
  const dir = new URL("../supabase/migrations/", import.meta.url);
  for (const file of readdirSync(dir).filter((f) => f.endsWith(".sql")).sort()) await db.exec(readFileSync(new URL(file, dir), "utf8"));
  const sql: Sql = { async query<T>(text: string, params: unknown[] = []) { return (await db.query(text, params as never[])).rows as T[]; } };
  return { sql, db };
}

export const ISSUER = "https://noahos.example.authkit.app";
export const AUDIENCE = "client_TEST";
export const ORIGIN = "https://notes.example.com";

/** A stand-in for the sign-in provider: it signs tokens and publishes its keys, and counts how often it was asked. */
export async function fakeProvider() {
  const { publicKey, privateKey } = await generateKeyPair("RS256", { modulusLength: 2048 });
  const jwk: JWK = { ...(await exportJWK(publicKey)), kid: "k1", use: "sig", alg: "RS256" };
  const other = await generateKeyPair("RS256", { modulusLength: 2048 });
  const calls: string[] = [];
  const fetchJSON = async (url: string) => {
    calls.push(url);
    if (url === ISSUER + "/.well-known/oauth-authorization-server") return { issuer: ISSUER, jwks_uri: ISSUER + "/jwks" };
    if (url === ISSUER + "/jwks") return { keys: [jwk] };
    throw new Error("404");
  };
  async function token(claims: Record<string, unknown> = {}, opts: { key?: CryptoKey; issuer?: string; audience?: string; expires?: string | number; kid?: string } = {}) {
    let jwt = new SignJWT({ client_id: "https://chatgpt.com/connector", ...claims })
      .setProtectedHeader({ alg: "RS256", kid: opts.kid ?? "k1" })
      .setIssuer(opts.issuer ?? ISSUER).setAudience(opts.audience ?? AUDIENCE).setIssuedAt();
    if (!("sub" in claims)) jwt = jwt.setSubject("user_1");
    jwt = jwt.setExpirationTime(opts.expires ?? "10m");
    return jwt.sign(opts.key ?? privateKey);
  }
  return { token, fetchJSON, calls, forgedKey: other.privateKey, authenticator: () => new Authenticator(fetchJSON) };
}

export function deviceToken() {
  const token = randomBytes(24).toString("hex");
  return { token, hash: createHash("sha256").update(token).digest("hex") };
}

export const SETTINGS = {
  readAll: true, writeAll: true, readFolders: [], writeFolders: [], inboxFolder: "AI/Inbox", instructionsFolder: "AI/Instructions",
  provider: { issuer: ISSUER, audience: AUDIENCE, allowedSubjects: ["user_1"], scope: "contribute" },
  publicURL: ORIGIN, cloudAll: true, cloudFolders: [], namesComplete: true, timeZone: "UTC", defaultInstructions: "# Default instructions",
};

export const sha = (s: string) => createHash("sha256").update(s).digest("hex");

/** A note as the Mac uploads it. */
export function upload(path: string, body: string, extra: Record<string, unknown> = {}) {
  return { path, sha: sha(body), body, modified: "2026-12-10T10:00:00Z", created: "2026-12-01T10:00:00Z", linkedFrom: [], linksHash: "", ...extra };
}

export function rpcRequest(method: string, params: unknown, token: string | null, id = 1): Request {
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (token) headers.authorization = "Bearer " + token;
  return new Request(ORIGIN + "/mcp", { method: "POST", headers, body: JSON.stringify({ jsonrpc: "2.0", id, method, params }) });
}

export type { Deps };
