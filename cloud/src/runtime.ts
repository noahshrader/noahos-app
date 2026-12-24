import { database } from "./db.js";
import { Authenticator } from "./auth.js";
import type { Deps } from "./http.js";

const authenticator = new Authenticator(); // keeps the provider's keys between calls on a warm instance

export function deps(): Deps {
  return {
    sql: database(),
    authenticator,
    publicURL: process.env.PUBLIC_URL || undefined,
    // Names and outcomes only: never note text, queries or tokens.
    log: (line) => console.log(JSON.stringify(line)),
  };
}
