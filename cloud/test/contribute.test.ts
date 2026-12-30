import { beforeEach, describe, expect, it } from "vitest";
import type { Sql } from "../src/sql.js";
import { handleMcp, type Deps } from "../src/http.js";
import { handleSync } from "../src/sync.js";
import { QUEUE_LIMIT, bodyHash, sha256 } from "../src/contributions.js";
import { pruneContributions } from "../src/queue.js";
import { ORIGIN, SETTINGS, deviceToken, fakeProvider, rpcRequest, sha, testDatabase, upload } from "./helpers.js";

// Phase 2: what an AI adds while the Mac is off (`create_note`, `append_to_note`), the queue the Mac applies it from, and every way an operation can end.

let sql: Sql;
let deps: Deps;
let clock: Date;
let provider: Awaited<ReturnType<typeof fakeProvider>>;
const device = deviceToken();

async function sync(op: string, body: unknown = {}) {
  const res = await handleSync(new Request(`${ORIGIN}/api/sync/${op}`, { method: "POST", headers: { authorization: "Bearer " + device.token }, body: JSON.stringify(body) }), deps);
  return { status: res.status, body: (await res.json()) as any };
}
async function tool(name: string, args: unknown = {}) {
  const res = await handleMcp(rpcRequest("tools/call", { name, arguments: args }, await provider.token()), deps);
  const answer = (await res.json()) as any;
  return { value: JSON.parse(answer.result.content[0].text), isError: answer.result.isError as boolean };
}
const create = (args: Record<string, unknown> = {}) => tool("create_note", { title: "Sleep review", content: "Slept badly twice.", source: "Claude", ...args });
const row = async (path: string) => (await sql.query<any>("select * from notes where path = $1", [path]))[0];
const contribution = async (id: string) => (await sql.query<any>("select * from contributions where contribution_id = $1", [id]))[0];
const pending = async () => (await sync("pending")).body.ops as any[];
const ack = (id: string, state: string, extra: Record<string, unknown> = {}) => sync("ack", { id, state, ...extra });

beforeEach(async () => {
  ({ sql } = await testDatabase());
  provider = await fakeProvider();
  clock = new Date("2026-12-11T09:30:00Z");
  deps = { sql, authenticator: provider.authenticator(), now: () => clock };
  await sql.query("update config set device_token_hash = $1", [device.hash]);
  await sync("settings", { settings: SETTINGS });
  await sync("notes", { notes: [
    upload("Areas/Health/Sleep.md", "# Sleep\nThe person sleeps badly on Sundays.\n"),
    upload("Areas/Garden.md", "Tomatoes.\n"),
    upload("AI/Instructions/General.md", "Be kind.\n"),
  ] });
});

describe("create_note", () => {
  it("renders the note as the Mac would write it, shows it at once, and queues it", async () => {
    const r = await create({ contribution_id: "review/1", kind: "observation", related: ["Garden"], properties: { goal: "Health" } });
    expect(r.isError).toBe(false);
    expect(r.value).toMatchObject({ status: "created", path: "AI/Inbox/Sleep review.md", link: "[[Sleep review]]", sync: "pending" });
    const text = "---\nsource: \"Claude\"\nkind: observation\ncontributed: 2026-12-11T09:30\ncontribution_id: \"review/1\"\nconnection: \"ChatGPT\"\ngoal: \"Health\"\n---\n\nSlept badly twice.\n\n## Related\n\n- [[Garden]]\n";
    expect(r.value.version).toBe(sha(text));
    expect((await tool("read_note", { path: "AI/Inbox/Sleep review.md" })).value).toMatchObject({ text: text, version: sha(text) });
    expect((await tool("search_notes", { query: "badly twice" })).value.results.map((x: any) => x.path)).toEqual(["AI/Inbox/Sleep review.md"]);
    expect((await tool("list_notes", { folder: "AI/Inbox" })).value.total).toBe(1);
    const ops = await pending();
    expect(ops).toHaveLength(1);
    expect(ops[0]).toMatchObject({ id: "review/1", tool: "create_note", kind: "create", title: "Sleep review", folder: "AI/Inbox", text, source: "Claude", connection: "ChatGPT" });
    expect((await row("AI/Inbox/Sleep review.md")).pending_contribution_id).toBe("review/1");
  });

  it("answers a repeat of the same id with a duplicate and adds nothing", async () => {
    await create({ contribution_id: "k" });
    const again = await create({ contribution_id: "k", content: "Different words." });
    expect(again.value).toMatchObject({ status: "duplicate", path: "AI/Inbox/Sleep review.md" });
    expect(again.isError).toBe(false);
    expect((await sql.query("select 1 from contributions")).length).toBe(1);
    expect((await sql.query("select 1 from notes where folder = 'AI/Inbox'")).length).toBe(1);
  });

  it("makes one contribution of concurrent identical calls", async () => {
    const answers = await Promise.all(Array.from({ length: 6 }, () => create({ contribution_id: "same" })));
    expect(answers.map((a) => a.value.status).sort()).toEqual(["created", "duplicate", "duplicate", "duplicate", "duplicate", "duplicate"]);
    expect((await sql.query("select 1 from contributions")).length).toBe(1);
    expect((await sql.query("select 1 from notes where folder = 'AI/Inbox'")).length).toBe(1);
  });

  it("keys a contribution without an id by its title and text", async () => {
    expect((await create()).value.status).toBe("created");
    expect((await create()).value.status).toBe("duplicate");
    expect((await create({ content: "Another text." })).value).toMatchObject({ status: "created", path: "AI/Inbox/Sleep review 2.md", link: "[[Sleep review 2]]" });
    expect((await contribution("content:" + sha("Sleep review\nSlept badly twice.")))).toBeTruthy();
  });

  it("names a second note with the same title as the workspace would, and says when the name is not the note's alone", async () => {
    await create({ contribution_id: "a" });
    const second = await create({ contribution_id: "b", folder: "Areas" });
    expect(second.value.path).toBe("Areas/Sleep review.md");
    expect(second.value.link).toBe("[[AI/Inbox/Sleep review]]".replace("AI/Inbox", "Areas"));
    expect(second.value.similar_notes).toEqual(["AI/Inbox/Sleep review.md"]);
    const three = await create({ contribution_id: "c", title: "sleep REVIEW" });
    expect(three.value.path).toBe("AI/Inbox/sleep REVIEW 2.md");     // a name that differs by case is taken on a volume that does not tell them apart
  });

  it("refuses what the Swift tool refuses, in its words", async () => {
    expect((await create({ content: "  " })).value.error).toBe("`content` is needed.");
    expect((await create({ source: "" })).value.error).toContain("`source` is needed");
    expect((await create({ kind: "joke" })).value.error).toBe("`kind` must be one of observation, recommendation, decision, fact, learning, obstacle, next_step.");
    expect((await create({ title: "a/b" })).value.error).toBe("`title` is not a name a note can have: A name can’t contain “/” or “:”.");
    expect((await create({ title: ".x" })).value.error).toContain("start with a period");
    expect((await create({ title: "   " })).value.error).toContain("can’t be empty");
    expect((await create({ folder: "../etc" })).value.error).toBe("“../etc” is not a folder you may write in. Leave `folder` out to use the inbox.");
    expect((await create({ on_duplicate: "x" })).value.error).toBe("`on_duplicate` must be `skip` or `update`.");
    expect((await create({ properties: { source: "x" } })).value.error).toBe("“source” can’t be a property name here.");
    expect((await create({ properties: { a: 1 } })).value.error).toContain("must be text of 500 characters");
    expect((await create({ contribution_id: "x\ny" })).value.error).toContain("more than one line");
    expect((await create({ content: "x".repeat(100_001) })).value.error).toContain("too long");
    expect((await sql.query("select 1 from contributions")).length).toBe(0);
  });

  it("writes only where the person allows, and only where the cloud copy has the folder", async () => {
    await sync("settings", { settings: { ...SETTINGS, writeAll: false, readAll: true, writeFolders: ["Areas"] } });
    expect((await create({ folder: "Areas/Health", contribution_id: "ok" })).value.path).toBe("Areas/Health/Sleep review.md");
    expect((await create({ folder: "Private", contribution_id: "no" })).isError).toBe(true);
    expect((await tool("get_context")).value.writable_folders).toEqual(["Areas", "AI/Inbox"]);
    // Only Areas is copied, and the inbox is not: the inbox cannot take a note the copy would not hold.
    await sync("settings", { settings: { ...SETTINGS, writeAll: false, readAll: true, writeFolders: ["Areas"], cloudAll: false, cloudFolders: ["Areas"] } });
    const outside = await create({ contribution_id: "inbox" });
    expect(outside.isError).toBe(true);
    expect(outside.value.error).toContain("not part of the copy");
    expect((await tool("get_context")).value.writable_folders).toEqual(["Areas"]);
    expect(await contribution("inbox")).toBeUndefined();
  });

  it("refuses a connection that may only read", async () => {
    await sync("settings", { settings: { ...SETTINGS, provider: { ...SETTINGS.provider, scope: "read" } } });
    const r = await create();
    expect(r.value.error).toBe("This connection can read but not contribute.");
    expect((await tool("get_context")).value).toMatchObject({ can_contribute: false });
  });

  it("stops taking contributions when the queue is full", async () => {
    for (let i = 0; i < QUEUE_LIMIT; i++) await sql.query("insert into contributions (contribution_id, tool, source, connection, op) values ($1, 'create_note', 's', 'c', '{}')", ["q" + i]);
    const r = await create({ contribution_id: "over" });
    expect(r.isError).toBe(true);
    expect(r.value.error).toContain("200 contributions are waiting");
    expect(await contribution("over")).toBeUndefined();
    // A repeat of one already queued is still answered.
    expect((await create({ contribution_id: "q3" })).value.status).toBe("duplicate");
  });
});

describe("append_to_note", () => {
  it("shows the section at once and queues it", async () => {
    const r = await tool("append_to_note", { path: "Sleep", content: "Slept well on Monday.", source: "Claude", kind: "next_step", contribution_id: "ap/1" });
    const section = "## Next Step from Claude, 2026-12-11\n\nSlept well on Monday.\n";
    expect(r.value).toMatchObject({ status: "appended", path: "Areas/Health/Sleep.md", sync: "pending" });
    const body = "# Sleep\nThe person sleeps badly on Sundays.\n".replace(/\n+$/, "") + "\n\n" + section;
    expect(r.value.version).toBe(sha(body));
    expect((await tool("read_note", { path: "Areas/Health/Sleep.md" })).value).toMatchObject({ text: body, version: sha(body) });
    expect((await pending())[0]).toMatchObject({ id: "ap/1", kind: "append", path: "Areas/Health/Sleep.md", section, expectedSha: null });
    expect((await row("Areas/Health/Sleep.md")).pending_contribution_id).toBe("ap/1");
  });

  it("checks the version it is given, the permission, duplicates and text already there", async () => {
    const append = (args: Record<string, unknown>) => tool("append_to_note", { path: "Areas/Garden.md", content: "More tomatoes.", source: "Claude", ...args });
    expect((await append({ expected_version: "0".repeat(64) })).value.error).toBe("The note has changed since you read it. Read it again and decide what to add.");
    expect((await append({ path: "Nope" })).value.error).toBe("There is no note “Nope” that you may read.");
    expect((await append({ content: "Tomatoes." })).value).toMatchObject({ status: "duplicate", message: "That text is already in the note, so nothing was added." });
    const first = await append({ contribution_id: "x", expected_version: sha("Tomatoes.\n") });
    expect(first.value.status).toBe("appended");
    expect((await append({ contribution_id: "x", content: "Other." })).value).toMatchObject({ status: "duplicate", message: "This was already added, so nothing was written." });
    expect((await pending())[0].expectedSha).toBe(sha("Tomatoes.\n"));
    await sync("settings", { settings: { ...SETTINGS, writeAll: false, readAll: true, writeFolders: ["AI"] } });
    expect((await append({ contribution_id: "y", content: "Zzz" })).value.error).toBe("You may not add to “Areas/Garden.md”. Use create_note to put what you have in the inbox.");
  });

  it("answers concurrent identical appends with one section", async () => {
    const answers = await Promise.all(Array.from({ length: 5 }, () => tool("append_to_note", { path: "Areas/Garden.md", content: "Water daily.", source: "Claude", contribution_id: "w" })));
    expect(answers.filter((a) => a.value.status === "appended")).toHaveLength(1);
    expect((await sql.query("select 1 from contributions")).length).toBe(1);
    const body = (await row("Areas/Garden.md")).body as string;
    expect(body.match(/Water daily\./g)).toHaveLength(1);
  });

  it("keeps both of two different appends to the same note in the copy", async () => {
    await Promise.all([
      tool("append_to_note", { path: "Areas/Garden.md", content: "First.", source: "Claude", contribution_id: "a1" }),
      tool("append_to_note", { path: "Areas/Garden.md", content: "Second.", source: "Claude", contribution_id: "a2" }),
    ]);
    const body = (await row("Areas/Garden.md")).body as string;
    expect(body).toContain("First.");
    expect(body).toContain("Second.");
    expect(await pending()).toHaveLength(2);
  });
});

describe("the Mac's side of the queue", () => {
  it("never lets an upload overwrite or remove a note a waiting contribution made, and the acknowledgement lets it in again", async () => {
    await create({ contribution_id: "k" });
    const path = "AI/Inbox/Sleep review.md";
    const overlay = await row(path);
    // The Mac's upload of a note that is not the one on its disk yet, and a manifest that does not list the note.
    expect((await sync("notes", { notes: [upload(path, "Something else.\n")] })).body.stored).toBe(0);
    const manifest = (await sync("manifest", { entries: [] })).body;
    expect(manifest.stale).not.toContain(path);
    expect((await sync("remove", { paths: [path] })).body.removed).toBe(0);
    expect((await row(path)).body).toBe(overlay.body);

    const op = (await pending())[0];
    const answer = await ack("k", "applied", { path, sha: overlay.sha, bodySha: op.bodySha });
    expect(answer.body).toMatchObject({ ok: true, status: "applied" });
    expect((await row(path)).pending_contribution_id).toBeNull();
    expect((await contribution("k"))).toMatchObject({ status: "applied", path });
    // What the Mac now lists is what the copy has: nothing to send.
    expect((await sync("manifest", { entries: [{ path, sha: overlay.sha, links: "" }] })).body).toMatchObject({ need: [], stale: expect.not.arrayContaining([path]) });
    expect(await pending()).toHaveLength(0);
  });

  it("corrects the copy when the Mac wrote the note under another name or with other bytes", async () => {
    await create({ contribution_id: "k" });
    await ack("k", "applied", { path: "AI/Inbox/Sleep review 2.md", sha: sha("whatever"), bodySha: (await pending())[0].bodySha });
    expect(await row("AI/Inbox/Sleep review.md")).toBeUndefined();
    expect((await contribution("k")).path).toBe("AI/Inbox/Sleep review 2.md");
    const manifest = (await sync("manifest", { entries: [{ path: "AI/Inbox/Sleep review 2.md", sha: sha("whatever"), links: "" }] })).body;
    expect(manifest.need).toEqual(["AI/Inbox/Sleep review 2.md"]);

    await tool("append_to_note", { path: "Areas/Garden.md", content: "More.", source: "Claude", contribution_id: "ap" });
    await ack("ap", "applied", { path: "Areas/Garden.md", sha: sha("not what the copy shows") });
    const garden = await row("Areas/Garden.md");
    expect(garden.pending_contribution_id).toBeNull();
    expect((await sync("manifest", { entries: [{ path: "Areas/Garden.md", sha: sha("not what the copy shows"), links: "" }] })).body.need).toEqual(["Areas/Garden.md"]);
  });

  it("sends what was added to a new note to the note the Mac made, when it made it under another name", async () => {
    await create({ contribution_id: "k" });
    await tool("append_to_note", { path: "AI/Inbox/Sleep review.md", content: "And once more.", source: "Claude", contribution_id: "ap" });
    // Another device made "Sleep review" meanwhile: the Mac makes the AI's note as "Sleep review 2".
    const op = (await pending()).find((o) => o.id === "k");
    await ack("k", "applied", { path: "AI/Inbox/Sleep review 2.md", sha: sha(op.text), bodySha: op.bodySha });
    const append = (await pending()).find((o) => o.id === "ap");
    expect(append.path).toBe("AI/Inbox/Sleep review 2.md");
    expect((await contribution("ap")).path).toBe("AI/Inbox/Sleep review 2.md");
    // The copy no longer shows a note under the name another device's note has.
    expect(await row("AI/Inbox/Sleep review.md")).toBeUndefined();
  });

  it("counts an acknowledgement said twice once, and ignores one for what is not waiting", async () => {
    await create({ contribution_id: "k" });
    await ack("k", "applied", { path: "AI/Inbox/Sleep review.md", sha: (await row("AI/Inbox/Sleep review.md")).sha });
    expect((await ack("k", "failed", { error: "late" })).body).toMatchObject({ ok: true, ignored: true });
    expect((await contribution("k")).status).toBe("applied");
    expect((await ack("nope", "applied")).body.ok).toBe(false);
    expect((await ack("k", "exploded")).body.ok).toBe(false);
  });

  it("retries with backoff, then gives up and keeps the text, taking the note out of the copy", async () => {
    await create({ contribution_id: "k" });
    for (let attempt = 1; attempt <= 4; attempt++) {
      expect(await pending()).toHaveLength(1);
      expect((await ack("k", "retry", { error: "The file is not downloaded." })).body.status).toBe("retry");
      expect(await pending()).toHaveLength(0);                       // not before its time
      clock = new Date(clock.getTime() + 61 * 60_000);
    }
    expect((await row("AI/Inbox/Sleep review.md")).pending_contribution_id).toBe("k");   // still shown while it is tried
    expect((await ack("k", "retry", { error: "Still not." })).body.status).toBe("failed");
    const failed = await contribution("k");
    expect(failed).toMatchObject({ status: "failed", attempts: 5, last_error: "Still not." });
    expect(failed.op.text).toContain("Slept badly twice.");
    expect(await row("AI/Inbox/Sleep review.md")).toBeUndefined();   // a note that is not coming is not in the copy
    expect(await pending()).toHaveLength(0);
  });

  it("lists what needs the person, and Retry, Put in Inbox and Dismiss each do what they say", async () => {
    await create({ contribution_id: "r", folder: "Areas", title: "Retry me" });
    await create({ contribution_id: "i", folder: "Areas", title: "Inbox me" });
    await create({ contribution_id: "d", folder: "Areas", title: "Dismiss me" });
    for (const id of ["r", "i", "d"]) await ack(id, "failed", { error: "The folder is no longer allowed." });
    const listed = (await sync("contributions")).body;
    expect(listed.items.map((x: any) => [x.id, x.status, x.canRetry, x.canPutInInbox, x.lastError])).toEqual([
      ["d", "failed", true, true, "The folder is no longer allowed."], ["i", "failed", true, true, "The folder is no longer allowed."], ["r", "failed", true, true, "The folder is no longer allowed."]]);
    expect(await row("Areas/Retry me.md")).toBeUndefined();

    expect((await sync("resolve", { id: "r", action: "retry" })).body).toMatchObject({ ok: true, status: "pending" });
    expect((await row("Areas/Retry me.md")).pending_contribution_id).toBe("r");
    expect((await sync("resolve", { id: "i", action: "inbox" })).body.ok).toBe(true);
    const ops = await pending();
    expect(ops.map((o) => [o.id, o.folder])).toEqual([["i", "AI/Inbox"], ["r", "Areas"]]);       // the clock is fixed here, so the same time is told by id
    expect((await row("AI/Inbox/Inbox me.md")).pending_contribution_id).toBe("i");
    expect((await sync("resolve", { id: "d", action: "dismiss" })).body.status).toBe("dismissed");
    expect((await contribution("d")).status).toBe("dismissed");
    // A dismissed contribution keeps its id: a repeat is a duplicate of a note that is not there, and is not made again.
    expect((await create({ contribution_id: "d", folder: "Areas", title: "Dismiss me" })).value).toMatchObject({ status: "duplicate", note_deleted: true });
    expect((await sync("resolve", { id: "r", action: "dismiss" })).body.ok).toBe(true);       // a waiting one can be let go too
    expect(await row("Areas/Retry me.md")).toBeUndefined();
    expect((await sync("resolve", { id: "i", action: "retry" })).body.ok).toBe(false);        // a waiting one is not "retried"
    expect((await sync("resolve", { id: "nope", action: "retry" })).body.ok).toBe(false);
  });

  it("says note_deleted when an applied contribution's note has left the copy", async () => {
    await create({ contribution_id: "k" });
    await ack("k", "applied", { path: "AI/Inbox/Sleep review.md", sha: (await row("AI/Inbox/Sleep review.md")).sha });
    await sync("remove", { paths: ["AI/Inbox/Sleep review.md"] });
    expect((await create({ contribution_id: "k" })).value).toMatchObject({ status: "duplicate", note_deleted: true });
    expect((await sql.query("select 1 from notes where folder = 'AI/Inbox'")).length).toBe(0);
  });

  it("drops the text of long-applied contributions and keeps their ids", async () => {
    await create({ contribution_id: "k" });
    await ack("k", "applied", { path: "AI/Inbox/Sleep review.md", sha: (await row("AI/Inbox/Sleep review.md")).sha });
    await create({ contribution_id: "f", title: "Failed one" });
    await ack("f", "failed", { error: "x" });
    expect(await pruneContributions(sql, new Date(clock.getTime() + 10 * 86_400_000))).toBe(0);
    expect(await pruneContributions(sql, new Date(clock.getTime() + 31 * 86_400_000))).toBe(1);
    expect((await contribution("k")).op).toEqual({});
    expect((await contribution("f")).op.text).toContain("Slept badly twice.");     // a failed one keeps its text
    expect((await create({ contribution_id: "k" })).value.status).toBe("duplicate");
  });
});

describe("on_duplicate: update", () => {
  const update = (args: Record<string, unknown> = {}) => create({ contribution_id: "u", on_duplicate: "update", content: "Slept badly three times.", ...args });
  const applyAll = async () => {
    for (const op of await pending()) await ack(op.id, "applied", { path: op.path, sha: (await row(op.kind === "create" ? op.path : op.path)).sha, bodySha: op.bodySha });
  };

  it("replaces the text still waiting for the Mac", async () => {
    await create({ contribution_id: "u" });
    const r = await update();
    expect(r.value).toMatchObject({ status: "updated", path: "AI/Inbox/Sleep review.md", sync: "pending" });
    const ops = await pending();
    expect(ops).toHaveLength(1);
    expect(ops[0].kind).toBe("create");
    expect(ops[0].text).toContain("Slept badly three times.");
    expect(ops[0].text).toContain("contributed: 2026-12-11T09:30\nupdated: 2026-12-11T09:30\n");
    expect((await row("AI/Inbox/Sleep review.md")).body).toBe(ops[0].text);
    expect((await update()).value.status).toBe("duplicate");       // the same again changes nothing
  });

  it("keeps a waiting note ahead of what was added to it when its text is replaced", async () => {
    await create({ contribution_id: "u" });
    clock = new Date(clock.getTime() + 60_000);
    await tool("append_to_note", { path: "AI/Inbox/Sleep review.md", content: "And once more.", source: "Claude", contribution_id: "ap" });
    clock = new Date(clock.getTime() + 60_000);
    expect((await update()).value.status).toBe("updated");
    const ops = await pending();
    expect(ops.map((o) => o.id)).toEqual(["u", "ap"]);
    expect(ops[0].createdAt).toBe("2026-12-11T09:30:00.000Z");   // the time the Mac checks its ledger against
  });

  it("replaces the AI's own text in a note the Mac has applied, with the first contribution date kept, by a replace the Mac checks", async () => {
    await create({ contribution_id: "u" });
    await applyAll();
    clock = new Date("2026-12-12T08:00:00Z");
    const r = await update();
    expect(r.value).toMatchObject({ status: "updated", path: "AI/Inbox/Sleep review.md", sync: "pending" });
    const [op] = await pending();
    expect(op).toMatchObject({ id: "u", kind: "replace", path: "AI/Inbox/Sleep review.md" });
    expect(op.text).toContain("contributed: 2026-12-11T09:30\nupdated: 2026-12-12T08:00\n");
    expect(op.bodySha).toBe(bodyHash(op.text));                    // what the Mac checks the note against is what the first contribution wrote, not this one
    expect(op.expectBodySha).not.toBe(op.bodySha);
    expect(r.value.version).toBe(sha(op.text));
    expect((await row("AI/Inbox/Sleep review.md")).body).toBe(op.text);
    await ack("u", "applied", { path: op.path, sha: sha(op.text), bodySha: op.bodySha });
    expect((await row("AI/Inbox/Sleep review.md")).pending_contribution_id).toBeNull();
    expect((await contribution("u")).status).toBe("applied");
  });

  it("refuses with edited_by_person when the note is not what the AI wrote, and writes nothing", async () => {
    await create({ contribution_id: "u" });
    await applyAll();
    const body = (await row("AI/Inbox/Sleep review.md")).body as string;
    const edited = { modified: "2026-12-12T10:00:00Z" };      // the person's edit comes after the AI's note
    await sync("notes", { notes: [upload("AI/Inbox/Sleep review.md", body + "\nThe person added a line.\n", edited)] });
    const r = await update();
    expect(r.value).toMatchObject({ status: "duplicate", edited_by_person: true });
    expect(await pending()).toHaveLength(0);
    // Editing only the properties is not editing the text.
    await sync("notes", { notes: [upload("AI/Inbox/Sleep review.md", body.replace("kind: observation\n", "").replace("source:", "reviewed: yes\nsource:"), edited)] });
    expect((await update()).value.status).toBe("updated");
  });

  it("makes the change after a write that was under way when the text changed", async () => {
    await create({ contribution_id: "u" });
    const [op] = await pending();                                  // the Mac has fetched the first text
    await update();                                                // the text changes before the Mac acknowledges
    const answer = await ack("u", "applied", { path: op.path, sha: sha(op.text), bodySha: op.bodySha });
    expect(answer.body.status).toBe("pending");                    // what the Mac wrote is not what is wanted now
    const [next] = await pending();
    expect(next).toMatchObject({ kind: "replace", expectBodySha: op.bodySha });
    expect(next.text).toContain("three times");
  });

  it("only updates the AI's own notes, never an append", async () => {
    await tool("append_to_note", { path: "Areas/Garden.md", content: "More.", source: "Claude", contribution_id: "u" });
    expect((await create({ contribution_id: "u", on_duplicate: "update" })).value).toMatchObject({ status: "duplicate" });
  });
});

describe("a contribution that ended unapplied", () => {
  it("shows a skipped addition's note as the Mac's next upload says, and offers Retry for it", async () => {
    await tool("append_to_note", { path: "Areas/Garden.md", content: "More.", source: "Claude", contribution_id: "ap", expected_version: sha("Tomatoes.\n") });
    await ack("ap", "skipped_edited", { error: "The note changed since the AI read it." });
    const garden = await row("Areas/Garden.md");
    expect(garden.pending_contribution_id).toBeNull();
    expect((await sync("manifest", { entries: [{ path: "Areas/Garden.md", sha: sha("Tomatoes.\n"), links: "" }] })).body.need).toEqual(["Areas/Garden.md"]);   // the true text comes back
    const item = (await sync("contributions")).body.items[0];
    expect(item).toMatchObject({ id: "ap", status: "skipped_edited", canRetry: true, canPutInInbox: false });
    await sync("resolve", { id: "ap", action: "retry" });
    expect((await pending())[0]).toMatchObject({ id: "ap", expectedSha: null });
  });

  it("does not offer Retry for a replacement the person's edit refused", async () => {
    await create({ contribution_id: "u" });
    await ack("u", "applied", { path: "AI/Inbox/Sleep review.md", sha: (await row("AI/Inbox/Sleep review.md")).sha, bodySha: (await pending())[0].bodySha });
    await create({ contribution_id: "u", on_duplicate: "update", content: "New words." });
    await ack("u", "skipped_edited", { error: "The note was edited." });
    expect((await sync("contributions")).body.items[0]).toMatchObject({ status: "skipped_edited", canRetry: false });
    expect((await sync("resolve", { id: "u", action: "retry" })).body.ok).toBe(false);
  });
});

describe("the Mac's earlier contributions (its ledger)", () => {
  const entry = (id: string, extra: Record<string, unknown> = {}) => ({ id, tool: "create_note", path: "AI/Inbox/Old.md", sha: sha("old"), source: "Claude", at: "2026-11-01T08:00:00Z", ...extra });

  it("makes an id the Mac accepted before a duplicate here, and queues nothing for the Mac", async () => {
    const r = await sync("ledger", { entries: [entry("old/1"), entry("old/2", { tool: "append_to_note", path: "Areas/Garden.md" })] });
    expect(r.body).toEqual({ ok: true, added: 2 });
    expect((await create({ contribution_id: "old/1" })).value).toMatchObject({ status: "duplicate", path: "AI/Inbox/Old.md" });
    expect((await tool("append_to_note", { path: "Areas/Garden.md", content: "More.", source: "Claude", contribution_id: "old/2" })).value.status).toBe("duplicate");
    expect(await pending()).toEqual([]);
    expect((await sql.query("select 1 from notes where path = 'AI/Inbox/Old.md'")).length).toBe(0);
  });

  it("keeps a deleted note deleted: an old id, an update of it, the same text without an id, and an id whose note was outside the copy", async () => {
    const text = sha256("Old\nMade earlier.");
    await sync("ledger", { entries: [entry("old/1"), entry(`content:${text}`), entry("old/out", { path: "Private/Secret.md" })] });
    expect((await sync("ledger", { entries: [] })).body.added).toBe(0);
    for (const args of [{ contribution_id: "old/1" }, { contribution_id: "old/1", on_duplicate: "update", content: "Changed my mind." }, {}]) {
      const r = await create({ title: "Old", content: "Made earlier.", ...args });
      expect(r.value, JSON.stringify(args)).toMatchObject({ status: "duplicate", path: "AI/Inbox/Old.md", note_deleted: true });
    }
    expect((await create({ contribution_id: "old/out", folder: "AI/Inbox" })).value).toMatchObject({ status: "duplicate", note_deleted: true });
    // An addition to a note that is gone is refused before the id is even looked at (as the Mac's own tool does): an error, nothing written, nothing queued.
    await sync("ledger", { entries: [entry("old/gone", { tool: "append_to_note", path: "Areas/Deleted note.md" })] });
    const gone = await tool("append_to_note", { path: "Areas/Deleted note.md", content: "This should never be added.", source: "Claude", contribution_id: "old/gone" });
    expect(gone.isError).toBe(true);
    expect(gone.value.error).toBe("There is no note “Areas/Deleted note.md” that you may read.");
    expect(await pending()).toEqual([]);
    expect((await sql.query("select path from notes where path in ('AI/Inbox/Old.md', 'Private/Secret.md', 'Areas/Deleted note.md')")).length).toBe(0);
    // A note of the same name made now, by a new contribution, is a different matter and is allowed.
    expect((await create({ title: "Old", content: "Something new.", contribution_id: "new/1" })).value.status).toBe("created");
  });

  it("never changes a contribution that is already here, and says the same twice once", async () => {
    await create({ contribution_id: "k" });
    expect((await sync("ledger", { entries: [entry("k", { path: "Elsewhere.md" })] })).body.added).toBe(0);
    expect((await contribution("k")).status).toBe("pending");
    expect((await sync("ledger", { entries: [entry("new")] })).body.added).toBe(1);
    expect((await sync("ledger", { entries: [entry("new")] })).body.added).toBe(0);
  });

  it("takes in only well-formed entries, at most 500 at a time", async () => {
    const bad = [entry("a", { tool: "delete_note" }), entry("b", { sha: "nope" }), entry("c\nd"), { id: "e" }, null, entry("f", { path: 5 }), entry("g".repeat(201)), entry("h", { path: "x".repeat(1025) }), entry("i", { path: "" })];
    expect((await sync("ledger", { entries: bad })).body.added).toBe(0);
    const many = Array.from({ length: 600 }, (_, i) => entry(`many/${i}`));
    expect((await sync("ledger", { entries: many })).body.added).toBe(500);
  });

  it("lets on_duplicate: update replace the AI's own unedited text in a note the Mac's MCP made", async () => {
    const original = "---\nsource: \"Claude\"\ncontributed: 2026-11-01T08:00\ncontribution_id: \"old/u\"\nconnection: \"ChatGPT\"\n---\n\nSlept badly twice.\n";
    await sync("notes", { notes: [upload("AI/Inbox/Old.md", original)] });
    await sync("ledger", { entries: [entry("old/u", { sha: bodyHash(original) })] });
    const r = await create({ contribution_id: "old/u", title: "Old", on_duplicate: "update", content: "Slept badly three times." });
    expect(r.value).toMatchObject({ status: "updated", path: "AI/Inbox/Old.md" });
    expect((await pending())[0]).toMatchObject({ kind: "replace", path: "AI/Inbox/Old.md" });
  });

  it("refuses the ledger without the device token", async () => {
    const res = await handleSync(new Request(`${ORIGIN}/api/sync/ledger`, { method: "POST", headers: { authorization: "Bearer wrong" }, body: JSON.stringify({ entries: [entry("x")] }) }), deps);
    expect(res.status).toBe(401);
  });
});

describe("the storage limit", () => {
  it("refuses a note that would pass it, says why, and still takes one that replaces a note within it", async () => {
    process.env.CLOUD_MAX_BYTES = "400";
    try {
      const body = (n: number) => "x".repeat(n);
      const first = (await sync("notes", { notes: [upload("Areas/Big.md", body(200))] })).body;
      expect(first.stored).toBe(1);
      const over = (await sync("notes", { notes: [upload("Areas/Bigger.md", body(300))] })).body;
      expect(over.stored).toBe(0);
      expect(over.rejected).toEqual([{ path: "Areas/Bigger.md", reason: "the cloud copy is full (free storage limit)" }]);
      // The same note replaced by a longer text does not count its old text twice.
      expect((await sync("notes", { notes: [upload("Areas/Big.md", body(250))] })).body.stored).toBe(1);
    } finally { delete process.env.CLOUD_MAX_BYTES; }
  });
});

describe("more than one device sending notes", () => {
  it("keeps the newer version of a note: one sent from a device that has not caught up is not stored over it", async () => {
    const newer = upload("Areas/Shared.md", "Edited on the phone.\n", { modified: "2026-12-26T14:00:00Z" });
    const older = upload("Areas/Shared.md", "As it was in the morning.\n", { modified: "2026-12-26T09:00:00Z" });
    expect((await sync("notes", { notes: [newer] })).body.stored).toBe(1);
    const late = (await sync("notes", { notes: [older] })).body;
    expect(late.stored).toBe(0);
    expect(late.rejected).toEqual([]);
    expect((await sync("manifest", { entries: [{ path: older.path, sha: older.sha, links: "" }] })).body.need).toEqual([older.path]);
    // A later version from either device is stored.
    expect((await sync("notes", { notes: [upload("Areas/Shared.md", "Edited on the Mac.\n", { modified: "2026-12-26T15:00:00Z" })] })).body.stored).toBe(1);
  });
});
