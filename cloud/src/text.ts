// Text rules shared with the Mac app (NoahOS/Core): how names are compared, searched and shown. Each function says which Swift it follows.

/** One character as search compares it: lowercase, no accents, no width or compatibility variants (`NoteSearch.fold`). Per character, so that a match in the folded text maps back to a place in the original. */
function foldChar(ch: string): string {
  return ch.normalize("NFKD").replace(/\p{M}/gu, "").toLowerCase();
}

export function fold(text: string): string {
  let out = "";
  for (const ch of text) out += foldChar(ch);
  return out;
}

/** Case-insensitive, Unicode-normalized key for names and paths (`PathKey.normalize`). */
export function pathKey(text: string): string {
  return text.normalize("NFC").toLowerCase();
}

export const NOTE_SUFFIX = ".md";

/** `NotePath.isNote` */
export function isNote(name: string): boolean {
  return name.toLowerCase().endsWith(NOTE_SUFFIX);
}

/** `NotePath.withoutSuffix` */
export function withoutSuffix(name: string): string {
  return isNote(name) ? name.slice(0, -NOTE_SUFFIX.length) : name;
}

export function titleOf(path: string): string {
  return withoutSuffix(path.split("/").pop() ?? path);
}

export function parentOf(path: string): string {
  const i = path.lastIndexOf("/");
  return i < 0 ? "" : path.slice(0, i);
}

/** `FolderPath.isWithin`: `path` is `folder` or inside it. */
export function isWithin(path: string, folder: string): boolean {
  return path === folder || path.startsWith(folder + "/");
}

const WHITESPACE_AND_NEWLINES = /^[\s\u0085\u2028\u2029]+|[\s\u0085\u2028\u2029]+$/g;
export function trimAll(text: string): string {
  return text.replace(WHITESPACE_AND_NEWLINES, "");
}
export function trimNewlines(text: string): string {
  return text.replace(/^\n+|\n+$/g, "");
}

/** `MCPNoteText.withoutProperties`: the text without its leading `---` header, as `MarkdownBlocks.scan` finds one. */
export function withoutProperties(text: string): string {
  if (!text.startsWith("---")) return text;
  if (!(text.startsWith("---\n") || text.startsWith("---\r\n"))) return text;
  let offset = text.indexOf("\n") + 1;
  while (offset <= text.length) {
    let end = text.indexOf("\n", offset);
    if (end < 0) end = text.length;
    const line = text.slice(offset, end).replace(/\r$/, "");
    const trimmed = line.trim();
    if (trimmed === "---" || trimmed === "...") {
      return trimNewlines(text.slice(offset + line.length));
    }
    if (end >= text.length) break;
    offset = end + 1;
  }
  return text; // never closed: not a header
}

/** `MCPToolbox.cut`: at most `limit` characters. */
export function cut(text: string, limit: number): [string, boolean] {
  const chars = Array.from(text);
  return chars.length > limit ? [chars.slice(0, limit).join(""), true] : [text, false];
}

/** `NoteSearch.words` */
export function words(query: string): string[] {
  return query.split(/\s+/).filter((w) => w.length > 0);
}

/** `NoteSearch.snippet(in:words:)`: the line holding the first match of any word, trimmed to a window around it. */
export function snippet(text: string, queryWords: string[], radius = 70): string | null {
  const chars = Array.from(text);
  let folded = "";
  const origin: number[] = []; // for each UTF-16 unit of `folded`, the index in `chars` it came from
  chars.forEach((ch, i) => {
    const f = foldChar(ch);
    folded += f;
    for (let k = 0; k < f.length; k++) origin.push(i);
  });
  let at = -1;
  for (const w of queryWords) {
    const needle = fold(w);
    if (!needle) continue;
    const found = folded.indexOf(needle);
    if (found >= 0 && (at < 0 || found < at)) at = found;
  }
  if (at < 0) return null;
  const i = origin[at] ?? 0;
  let lineStart = i;
  while (lineStart > 0 && chars[lineStart - 1] !== "\n") lineStart--;
  let lineEnd = i;
  while (lineEnd < chars.length && chars[lineEnd] !== "\n") lineEnd++;
  const from = Math.max(i - radius, lineStart);
  const to = Math.min(i + radius, lineEnd);
  const body = chars.slice(from, to).join("").replace(/^[ \t]+|[ \t]+$/g, "");
  return (from > lineStart ? "…" : "") + body + (to < lineEnd ? "…" : "");
}

/** `MCPToolbox.timestamp`: ISO 8601 with the offset of the time zone (`Z` at UTC), whole seconds. */
export function timestamp(date: Date, timeZone: string): string {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
  }).formatToParts(date);
  const get = (type: string) => Number(parts.find((p) => p.type === type)?.value ?? 0);
  const asUTC = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"), get("second"));
  const wholeSeconds = Math.floor(date.getTime() / 1000) * 1000;
  const offsetMinutes = Math.round((asUTC - wholeSeconds) / 60000);
  const pad = (n: number, width = 2) => String(n).padStart(width, "0");
  const local = `${pad(get("year"), 4)}-${pad(get("month"))}-${pad(get("day"))}T${pad(get("hour"))}:${pad(get("minute"))}:${pad(get("second"))}`;
  if (offsetMinutes === 0) return local + "Z";
  const sign = offsetMinutes < 0 ? "-" : "+";
  const abs = Math.abs(offsetMinutes);
  return `${local}${sign}${pad(Math.floor(abs / 60))}:${pad(abs % 60)}`;
}

/** `MCPToolbox.weekday` */
export function weekday(date: Date, timeZone: string): string {
  return new Intl.DateTimeFormat("en-US", { weekday: "long", timeZone }).format(date);
}

/** `JSONValue.prettyText`: sorted keys, indented, for text a model reads. */
export function prettyText(value: unknown): string {
  const sorted = (v: unknown): unknown => {
    if (Array.isArray(v)) return v.map(sorted);
    if (v && typeof v === "object") {
      return Object.fromEntries(Object.entries(v as Record<string, unknown>).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([k, x]) => [k, sorted(x)]));
    }
    return v;
  };
  return JSON.stringify(sorted(value), null, 2);
}

/** `naturalOrder` (localizedStandardCompare): numbers by value, case and accents ignored at first. */
export function naturalCompare(a: string, b: string): number {
  return a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" }) || (a < b ? -1 : a > b ? 1 : 0);
}

// MARK: Writing (`NoteProperties`, `MCPToolbox`)

/** Whether `text` has more than `limit` characters, as a person counts them (`String.count`). Text with no more UTF-16 units than that cannot. */
export function exceeds(text: string, limit: number): boolean {
  if (text.length <= limit) return false;
  let n = 0;
  for (const _ of new Intl.Segmenter().segment(text)) if (++n > limit) return true;
  return false;
}

/** `NoteProperties.quoted`: a value in double quotes. */
export function quoted(text: string): string {
  return '"' + text.replaceAll("\\", "\\\\").replaceAll('"', '\\"').replaceAll("\n", "\\n").replaceAll("\t", "\\t") + '"';
}

/** `NoteProperties.written`: `2026-12-15`, or with a time `2026-12-15T09:30`, in the time zone. */
export function written(date: Date, timeZone: string, hasTime: boolean): string {
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" }).formatToParts(date);
  const get = (type: string) => parts.find((p) => p.type === type)?.value ?? "00";
  const day = `${get("year")}-${get("month")}-${get("day")}`;
  return hasTime ? `${day}T${get("hour")}:${get("minute")}` : day;
}

/** `String.capitalized` for a kind such as `next_step` once its underscores are spaces. */
export function capitalizedWords(text: string): string {
  return text.split(" ").map((w) => (w ? w[0]!.toUpperCase() + w.slice(1).toLowerCase() : w)).join(" ");
}

/** `MCPToolbox.property`: the value of a property in a note's header, as written. */
export function propertyValue(text: string, name: string): string | null {
  if (!(text.startsWith("---\n") || text.startsWith("---\r\n"))) return null;
  let offset = text.indexOf("\n") + 1;
  while (offset <= text.length) {
    let end = text.indexOf("\n", offset);
    if (end < 0) end = text.length;
    const line = text.slice(offset, end).replace(/\r$/, "");
    const trimmed = line.trim();
    if (trimmed === "---" || trimmed === "...") return null;
    if (line.startsWith(name + ":")) return line.slice(name.length + 1).replace(/^[ \t]+|[ \t]+$/g, "");
    if (end >= text.length) break;
    offset = end + 1;
  }
  return null;
}
