import postgres from "postgres";
import type { Sql } from "./sql.js";

let shared: Sql | undefined;

/** The production connection: Supabase's pooler (IPv4, transaction mode), one connection per function instance. */
export function database(): Sql {
  if (shared) return shared;
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set");
  const client = postgres(url, { max: 1, prepare: false, idle_timeout: 20, connect_timeout: 10, ssl: "require" });
  shared = {
    async query<T>(text: string, params: unknown[] = []) {
      return (await client.unsafe(text, params as never[])) as unknown as T[];
    },
  };
  return shared;
}
