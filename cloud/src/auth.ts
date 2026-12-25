import { createLocalJWKSet, jwtVerify, errors, type JSONWebKeySet } from "jose";
import type { ProviderSettings } from "./settings.js";
import type { Principal } from "./tools.js";

export type AuthResult =
  | { granted: true; principal: Principal; subject: string }
  | { granted: false; reason: string; forbidden: boolean };

export const NO_TOKEN = "no token";

/** `MCPOAuth.normalized`: an issuer without a trailing slash, if it is an HTTPS address a provider can have. */
export function normalizedIssuer(text: string): string | null {
  let s = text.trim();
  while (s.endsWith("/")) s = s.slice(0, -1);
  try {
    const url = new URL(s);
    if (url.search || url.hash || !url.hostname) return null;
    if (url.protocol === "https:" || (url.protocol === "http:" && (url.hostname === "127.0.0.1" || url.hostname === "localhost"))) return s;
  } catch { /* not an address */ }
  return null;
}

/** `MCPOAuth.label(forClient:)` */
export function clientLabel(client: string | undefined): string {
  const lower = (client ?? "").toLowerCase();
  if (lower.includes("chatgpt.com") || lower.includes("openai.com")) return "ChatGPT";
  if (lower.includes("claude.ai") || lower.includes("anthropic.com")) return "Claude";
  if (client) { try { return new URL(client).host || client; } catch { return client; } }
  return "OAuth client";
}

type Fetch = (url: string) => Promise<unknown>;

const defaultFetch: Fetch = async (url) => {
  const res = await fetch(url, { headers: { accept: "application/json" }, signal: AbortSignal.timeout(10_000) });
  if (!res.ok) throw new Error(`HTTP ${res.status}`);
  return res.json();
};

/**
 * Checks a provider's tokens (`MCPOAuthAuthenticator`): RS256 only, issuer, audience, expiry, a subject, and the person's allow list. The provider's
 * keys are kept an hour and asked for again, at most once a minute, when a token names one that is not held.
 */
export class Authenticator {
  private keys: JSONWebKeySet | undefined;
  private keysIssuer = "";
  private keysFetched = 0;
  private lastAttempt = 0;

  constructor(private fetchJSON: Fetch = defaultFetch, private now: () => number = () => Date.now()) {}

  async authenticate(header: string | null, provider: ProviderSettings, audiences: string[]): Promise<AuthResult> {
    if (!header) return { granted: false, reason: NO_TOKEN, forbidden: false };
    const parts = header.split(/ (.*)/s);
    if (parts.length < 2 || parts[0]?.toLowerCase() !== "bearer") return { granted: false, reason: "the token is not a bearer token", forbidden: false };
    const token = (parts[1] ?? "").trim();
    const issuer = normalizedIssuer(provider.issuer);
    if (!issuer) return { granted: false, reason: "no sign-in provider is set", forbidden: false };
    if (audiences.length === 0) return { granted: false, reason: "the public address is not set, so the token's audience cannot be checked", forbidden: false };
    if (token.split(".").length !== 3) return { granted: false, reason: "the token is not a signed token", forbidden: false };

    for (let attempt = 0; attempt < 2; attempt++) {
      if (this.keysIssuer !== issuer) { this.keys = undefined; this.keysFetched = 0; this.keysIssuer = issuer; }
      const stale = this.now() - this.keysFetched > 3_600_000;
      if (!this.keys || stale || attempt === 1) {
        const error = await this.refreshKeys(issuer, attempt === 1);
        if (error && !this.keys) return { granted: false, reason: error, forbidden: false };
      }
      try {
        const { payload } = await jwtVerify(token, createLocalJWKSet(this.keys ?? { keys: [] }), {
          issuer, audience: audiences, algorithms: ["RS256"], clockTolerance: 60, requiredClaims: ["exp", "sub"], currentDate: new Date(this.now()),
        });
        const subject = typeof payload.sub === "string" ? payload.sub : "";
        if (!subject) return { granted: false, reason: "the token names no one", forbidden: false };
        if (!provider.allowedSubjects.includes(subject)) {
          return { granted: false, reason: `sign-in by “${subject}” is not allowed`, forbidden: true };
        }
        const client = typeof payload.client_id === "string" ? payload.client_id : typeof payload.azp === "string" ? payload.azp : undefined;
        return { granted: true, principal: { label: clientLabel(client), scope: provider.scope, client: client?.slice(0, 200) }, subject };
      } catch (e) {
        if (e instanceof errors.JWKSNoMatchingKey && attempt === 0) continue; // a key may have been added since: ask once more
        return { granted: false, reason: reasonFor(e), forbidden: false };
      }
    }
    return { granted: false, reason: "the token is not a signed token", forbidden: false };
  }

  private async refreshKeys(issuer: string, force: boolean): Promise<string | null> {
    if (force && this.now() - this.lastAttempt < 60_000) return null;
    this.lastAttempt = this.now();
    for (const path of ["/.well-known/oauth-authorization-server", "/.well-known/openid-configuration"]) {
      try {
        const doc = (await this.fetchJSON(issuer + path)) as { issuer?: string; jwks_uri?: string };
        if (!doc.issuer || normalizedIssuer(doc.issuer) !== issuer) continue; // a provider's document must name itself (RFC 8414)
        if (!doc.jwks_uri || !normalizedIssuer(doc.jwks_uri.split("?")[0] ?? "")) continue;
        const set = (await this.fetchJSON(doc.jwks_uri)) as JSONWebKeySet;
        const rsa = (set.keys ?? []).filter((k) => k.kty === "RSA" && (k.use ?? "sig") === "sig" && typeof k.n === "string" && Buffer.from(k.n, "base64url").length >= 256);
        if (rsa.length === 0) return "the provider publishes no usable keys";
        this.keys = { keys: rsa };
        this.keysFetched = this.now();
        return null;
      } catch { /* try the next document */ }
    }
    return `the provider's keys could not be read from ${issuer}`;
  }
}

function reasonFor(e: unknown): string {
  if (e instanceof errors.JWTExpired) return "the token has expired";
  if (e instanceof errors.JWTClaimValidationFailed) {
    if (e.claim === "iss") return "the token is not from the provider set up";
    if (e.claim === "aud") return "the token is not for this server (its audience is not the address given to the provider)";
    if (e.claim === "nbf") return "the token is not valid yet";
    return `the token's “${e.claim}” is not acceptable`;
  }
  if (e instanceof errors.JWSSignatureVerificationFailed) return "the token's signature is wrong";
  if (e instanceof errors.JOSEAlgNotAllowed) return "the token is signed with an algorithm other than RS256";
  if (e instanceof errors.JWKSNoMatchingKey) return "the token is signed with a key the provider does not publish";
  return "the token is not a signed token";
}
