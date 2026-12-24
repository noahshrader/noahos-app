import { database } from "../src/db.js";
import { pruneContributions } from "../src/queue.js";

/** Run daily by Vercel's cron: one trivial query, so that a free Supabase project that nobody has used for a week is not paused; and the old texts of applied contributions are dropped. */
export async function GET(request: Request) {
  const secret = process.env.CRON_SECRET;
  if (!secret || request.headers.get("authorization") !== `Bearer ${secret}`) return new Response("Unauthorized", { status: 401 });
  const sql = database();
  await sql.query("select 1");
  await pruneContributions(sql, new Date());      // the text of what was applied long ago
  return new Response("ok", { headers: { "Cache-Control": "no-store" } });
}
