import { database } from "../src/db.js";

/** Run daily by Vercel's cron: one trivial query, so that a free Supabase project that nobody has used for a week is not paused. */
export async function GET(request: Request) {
  const secret = process.env.CRON_SECRET;
  if (!secret || request.headers.get("authorization") !== `Bearer ${secret}`) return new Response("Unauthorized", { status: 401 });
  await database().query("select 1");
  return new Response("ok", { headers: { "Cache-Control": "no-store" } });
}
