// Makes a new device token for the Mac and stores its hash (never the token) in the database. The token is printed once: paste it into NoahOS, Settings,
// Cloud copy, Connection. Running it again replaces the token, so the old one stops working.
// Usage: DATABASE_URL=... npx tsx scripts/pair.ts
import { createHash, randomBytes } from "node:crypto";
import postgres from "postgres";

const url = process.env.DATABASE_URL;
if (!url) throw new Error("DATABASE_URL is not set");
const sql = postgres(url, { max: 1, ssl: "require", prepare: false });
const token = randomBytes(32).toString("hex");
await sql.unsafe("update config set device_token_hash = $1, updated_at = now() where id = 1", [createHash("sha256").update(token).digest("hex")]);
console.log("Device token (shown once):\n" + token);
await sql.end();
