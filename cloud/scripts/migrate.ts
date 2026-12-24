// Applies the schema in supabase/migrations to the database in DATABASE_URL. The files only create what is missing, so running it again is harmless.
// Usage: DATABASE_URL=... npx tsx scripts/migrate.ts
import { readdirSync, readFileSync } from "node:fs";
import postgres from "postgres";

const url = process.env.DATABASE_URL;
if (!url) throw new Error("DATABASE_URL is not set");
const sql = postgres(url, { max: 1, ssl: "require", prepare: false, onnotice: () => {} });
const dir = new URL("../supabase/migrations/", import.meta.url);
for (const file of readdirSync(dir).filter((f) => f.endsWith(".sql")).sort()) {
  await sql.unsafe(readFileSync(new URL(file, dir), "utf8"));
  console.log("applied", file);
}
await sql.end();
