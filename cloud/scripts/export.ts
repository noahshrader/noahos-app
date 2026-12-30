// Writes what the cloud holds to a file you keep: the contributions (every state, with the text of those not yet long applied), the settings the Mac pushed (without the device token's
// hash) and a list of the notes. The notes' text is only a copy of the workspace and is included only with --notes. The file is private to you (mode 600).
// Usage: DATABASE_URL=... npx tsx scripts/export.ts <file.json> [--notes]
import { writeFileSync, chmodSync } from "node:fs";
import postgres from "postgres";

const file = process.argv[2];
if (!file || file.startsWith("--")) throw new Error("Usage: npx tsx scripts/export.ts <file.json> [--notes]");
const withNotes = process.argv.includes("--notes");
const url = process.env.DATABASE_URL;
if (!url) throw new Error("DATABASE_URL is not set");
const sql = postgres(url, { max: 1, ssl: "require", prepare: false });
try {
  const config = (await sql.unsafe("select enabled, settings, updated_at from config where id = 1"))[0];
  const contributions = await sql.unsafe("select contribution_id, tool, source, connection, status, op, path, body_sha, attempts, last_error, created_at, applied_at from contributions order by created_at, contribution_id");
  const notes = await sql.unsafe(`select path, sha, title, modified, created, linked_from${withNotes ? ", body" : ""} from notes order by path`);
  writeFileSync(file, JSON.stringify({ exportedAt: new Date().toISOString(), config, contributions, notes }, null, 1), { mode: 0o600 });
  chmodSync(file, 0o600);
  console.log(`Wrote ${contributions.length} contributions and ${notes.length} notes${withNotes ? " (with text)" : ""} to ${file}`);
} finally {
  await sql.end();
}
