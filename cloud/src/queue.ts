import type { Sql } from "./sql.js";
import type { Policy } from "./settings.js";
import { json } from "./store.js";
import { BACKOFF_MINUTES, COLUMNS, MAX_ATTEMPTS, stageAppend, stageCreate, stageReplace, type ContributionRow } from "./contributions.js";

// What the Mac does with the contributions waiting for it (`CloudContributionApplier`): asks for them, says how each ended, and the person's choices in Settings.
// Every contribution is in exactly one state; none is dropped, and a text that could not be applied stays here with the reason.

const isSha = (s: unknown): s is string => typeof s === "string" && /^[0-9a-f]{64}$/.test(s);
const STATES = ["applied", "skipped_edited", "skipped_duplicate", "retry", "failed"];
const WAITING = ["pending", "retry"];

/** The operations the Mac is to apply now, oldest first: new ones, and those to retry whose time has come. */
export async function pendingOps(sql: Sql, now: Date, limit = 25) {
  const rows = await sql.query<ContributionRow>(
    `select ${COLUMNS} from contributions where status = 'pending' or (status = 'retry' and (retry_after is null or retry_after <= $1::timestamptz))
     order by created_at, contribution_id limit $2`, [now.toISOString(), limit]);
  return {
    ok: true,
    ops: rows.map((r) => ({
      id: r.contribution_id, tool: r.tool, kind: String(r.op.kind ?? ""), source: r.source, connection: r.connection, path: r.path,
      title: r.op.title ?? null, folder: r.op.folder ?? null, text: r.op.text ?? null, section: r.op.section ?? null,
      expectedSha: r.op.expectedSha ?? null, expectBodySha: r.op.expectBodySha ?? null, bodySha: r.body_sha,
      createdAt: new Date(r.created_at).toISOString(), attempts: r.attempts,
    })),
  };
}

/** How an operation ended on the Mac. Said twice, it counts once. */
export async function acknowledge(sql: Sql, now: Date, body: Record<string, unknown>) {
  const id = typeof body.id === "string" ? body.id : "";
  const state = typeof body.state === "string" ? body.state : "";
  if (!id || !STATES.includes(state)) return { ok: false, error: "An id and a state are needed." };
  const row = (await sql.query<ContributionRow>(`select ${COLUMNS} from contributions where contribution_id = $1`, [id]))[0];
  if (!row) return { ok: false, error: "No such contribution." };
  if (!WAITING.includes(row.status)) return { ok: true, ignored: true, status: row.status };

  const reason = typeof body.error === "string" && body.error ? body.error.slice(0, 500) : null;
  const path = typeof body.path === "string" && body.path ? body.path : row.path;
  const fileSha = isSha(body.sha) ? body.sha : null;
  const written = isSha(body.bodySha) ? body.bodySha : null;
  const kind = String(row.op.kind ?? "");
  let status = state, attempts = row.attempts, retryAfter: Date | null = null, op = row.op;

  if (state === "retry") {
    attempts++;
    if (attempts >= MAX_ATTEMPTS) status = "failed";
    else retryAfter = new Date(now.getTime() + (BACKOFF_MINUTES[Math.min(attempts - 1, BACKOFF_MINUTES.length - 1)] ?? 60) * 60_000);
  }
  // The text was changed here (an `update`) while the Mac was writing the earlier one: what it wrote is not what is wanted now, so the change is made next.
  if (state === "applied" && (kind === "create" || kind === "replace") && written && written !== row.body_sha) {
    status = "pending"; attempts = 0;
    op = { ...row.op, kind: "replace", path, expectBodySha: written };
  }
  const done = await sql.query(
    `update contributions set status = $2, path = $3, attempts = $4, last_error = $5, retry_after = $6::timestamptz, op = $7::text::jsonb,
       applied_at = case when $2 in ('pending', 'retry') then null else $8::timestamptz end
     where contribution_id = $1 and status in ('pending', 'retry') returning contribution_id`,
    [id, status, path, attempts, reason, retryAfter?.toISOString() ?? null, json(op), now.toISOString()]);
  if (!done.length) return { ok: true, ignored: true };
  // Made under another name than the copy showed (a note of that name came from another device): what waits to be added to it goes to the note made, never to the other one.
  if (kind === "create" && status === "applied" && row.path && path !== row.path) {
    await sql.query(
      `update contributions set path = $2, op = jsonb_set(op, '{path}', to_jsonb($2::text))
       where status in ('pending', 'retry') and op->>'kind' in ('append', 'replace') and op->>'path' = $1`, [row.path, path]);
    // What the copy showed under the first name was only ever the AI's (an upload never replaces a marked note): the Mac's next upload brings both true notes.
    await sql.query("delete from notes where path = $1 and pending_contribution_id is not null", [row.path]);
  }
  await settle(sql, row, status, path, fileSha);
  return { ok: true, status };
}

/** The copy after an operation ended: what was shown for it is made true, or taken away, and the next upload from the Mac is let in again. */
async function settle(sql: Sql, row: ContributionRow, status: string, realPath: string, fileSha: string | null) {
  if (WAITING.includes(status)) return;      // still to be applied: the copy keeps showing it
  const kind = String(row.op.kind ?? "");
  const shown = kind === "create" ? row.path : String(row.op.path ?? row.path);
  if (!shown) return;
  const others = await sql.query<{ contribution_id: string }>(
    "select contribution_id from contributions where path = $1 and status in ('pending', 'retry') and contribution_id <> $2 order by created_at desc", [shown, row.contribution_id]);
  if (others.length) {      // another contribution still waits on this note: it keeps the mark
    await sql.query("update notes set pending_contribution_id = $2 where path = $1 and pending_contribution_id = $3", [shown, others[0]!.contribution_id, row.contribution_id]);
    return;
  }
  if (kind === "create") {
    if (status === "applied" && realPath === shown) {
      await sql.query("update notes set pending_contribution_id = null, sha = case when sha = $3 then sha else '' end where path = $1 and pending_contribution_id = $2", [shown, row.contribution_id, fileSha ?? ""]);
    } else {
      // Not made, or made under another name: the Mac's next upload brings the true note.
      await sql.query("delete from notes where path = $1 and pending_contribution_id = $2", [shown, row.contribution_id]);
      await sql.query("update notes set linked_from = array_remove(linked_from, $1) where $1 = any(linked_from)", [shown]);
    }
    return;
  }
  // An addition or a replacement: the note exists; what the copy shows is right only if the Mac wrote exactly that.
  const exact = status === "applied" && fileSha !== null;
  await sql.query("update notes set pending_contribution_id = null, sha = case when $3 and sha = $4 then sha else '' end where path = $1 and pending_contribution_id = $2",
    [shown, row.contribution_id, exact, fileSha ?? ""]);
}

/** What Settings lists: waiting, failed and refused contributions, with the reason. */
export async function listContributions(sql: Sql) {
  const rows = await sql.query<ContributionRow>(
    `select ${COLUMNS} from contributions where status in ('pending', 'retry', 'failed', 'skipped_edited') order by created_at desc, contribution_id limit 50`);
  const counts = await sql.query<{ status: string; n: number }>("select status, count(*)::int as n from contributions group by status");
  return {
    ok: true,
    counts: Object.fromEntries(counts.map((c) => [c.status, c.n])),
    items: rows.map((r) => {
      const kind = String(r.op.kind ?? "");
      return {
        id: r.contribution_id, tool: r.tool, kind, source: r.source, status: r.status, path: kind === "create" ? r.path : String(r.op.path ?? r.path),
        title: r.op.title ?? null, lastError: r.last_error, attempts: r.attempts, createdAt: new Date(r.created_at).toISOString(),
        canRetry: r.status === "failed" || (r.status === "skipped_edited" && kind === "append"),
        canPutInInbox: kind === "create" && r.tool === "create_note" && r.status === "failed",
      };
    }),
  };
}

/** The person's choice for a contribution that was not applied: try again, put a new note in the inbox, or let it go (its id stays, so a repeat is still a duplicate). */
export async function resolve(sql: Sql, now: Date, policy: Policy, body: Record<string, unknown>) {
  const id = typeof body.id === "string" ? body.id : "";
  const action = typeof body.action === "string" ? body.action : "";
  const row = (await sql.query<ContributionRow>(`select ${COLUMNS} from contributions where contribution_id = $1`, [id]))[0];
  if (!row) return { ok: false, error: "No such contribution." };
  const kind = String(row.op.kind ?? "");

  if (action === "dismiss") {
    if (row.status === "applied" || row.status === "dismissed") return { ok: false, error: "That one is done." };
    await sql.query("update contributions set status = 'dismissed', applied_at = $2::timestamptz, retry_after = null where contribution_id = $1", [id, now.toISOString()]);
    await settle(sql, row, "dismissed", row.path, null);
    return { ok: true, status: "dismissed" };
  }

  const canRetry = row.status === "failed" || (row.status === "skipped_edited" && kind === "append");
  if (action === "retry" && canRetry) {
    // An addition the note had changed under is added anyway: it only ever adds a section.
    const op = kind === "append" ? { ...row.op, expectedSha: null } : row.op;
    return requeue(sql, now, row, op, row.path);
  }
  if (action === "inbox" && row.tool === "create_note" && kind === "create" && row.status === "failed") {
    return requeue(sql, now, row, { ...row.op, folder: policy.inbox }, "");
  }
  return { ok: false, error: "That can't be done to this contribution now." };
}

async function requeue(sql: Sql, now: Date, row: ContributionRow, op: Record<string, any>, path: string) {
  const done = await sql.query(
    "update contributions set status = 'pending', op = $2::text::jsonb, path = $3, attempts = 0, last_error = null, retry_after = null, applied_at = null where contribution_id = $1 and status = $4 returning contribution_id",
    [row.contribution_id, json(op), path, row.status]);
  if (!done.length) return { ok: false, error: "It changed meanwhile." };
  const kind = String(op.kind ?? "");
  // Shown in the copy again, if the copy holds that folder.
  if (kind === "create") {
    const folder = String(op.folder ?? "");
    const staged = await stageCreate(sql, now, row.contribution_id, String(op.title ?? ""), folder, String(op.text ?? ""));
    if (staged) await sql.query("update contributions set path = $2 where contribution_id = $1", [row.contribution_id, staged.path]);
  } else if (kind === "append") {
    await stageAppend(sql, now, row.contribution_id, String(op.path ?? row.path), String(op.section ?? ""));
  } else if (kind === "replace") {
    await stageReplace(sql, now, row.contribution_id, String(op.path ?? row.path), String(op.text ?? ""));
  }
  return { ok: true, status: "pending" };
}

/** What is kept of a contribution once it is long done: its id, path and hash, so that a repeat is still a duplicate, but not its text. */
export async function pruneContributions(sql: Sql, now: Date, days = 30) {
  const before = new Date(now.getTime() - days * 86_400_000).toISOString();
  return (await sql.query("update contributions set op = '{}'::jsonb where status in ('applied', 'skipped_duplicate', 'dismissed') and applied_at < $1::timestamptz and op <> '{}'::jsonb returning contribution_id", [before])).length;
}

/**
 * The Mac's own record of what AI tools contributed through it (its workspace ledger), taken in as contributions that are done: so that an id the Mac's MCP accepted before is a duplicate
 * here too, and `on_duplicate: update` can still replace the AI's own text. Rows already here are never changed (an id decides once). Nothing is shown or queued for the Mac.
 */
export async function seedLedger(sql: Sql, body: Record<string, unknown>) {
  const list = Array.isArray(body.entries) ? body.entries.slice(0, 500) : [];
  const rows: Record<string, string>[] = [];
  for (const item of list) {
    const e = item as Record<string, unknown> | null;
    if (!e || typeof e.id !== "string" || !e.id || e.id.length > 200 || e.id.includes("\n")) continue;
    if (e.tool !== "create_note" && e.tool !== "append_to_note") continue;
    if (typeof e.path !== "string" || !e.path || e.path.length > 1024 || !isSha(e.sha)) continue;
    const at = typeof e.at === "string" && !Number.isNaN(Date.parse(e.at)) ? new Date(e.at).toISOString() : new Date(0).toISOString();
    rows.push({ id: e.id, tool: e.tool, source: typeof e.source === "string" ? e.source.slice(0, 60) : "", path: e.path, sha: e.sha, at });
  }
  if (!rows.length) return { ok: true, added: 0 };
  const done = await sql.query(
    `insert into contributions (contribution_id, tool, source, connection, status, op, path, body_sha, created_at, applied_at)
     select id, tool, source, 'NoahOS', 'applied', '{}'::jsonb, path, sha, at::timestamptz, at::timestamptz
     from jsonb_to_recordset($1::text::jsonb) as r(id text, tool text, source text, path text, sha text, at text)
     on conflict (contribution_id) do nothing returning contribution_id`, [json(rows)]);
  return { ok: true, added: done.length };
}
