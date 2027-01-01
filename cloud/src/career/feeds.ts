/** A small, tolerant reader for RSS and Atom: enough for job feeds, without a dependency. It reads what is there and never runs or follows anything in it. */
export interface FeedItem {
  title: string;
  link: string;
  id: string;
  published: string;
  /** The elements that say where a role is and what it is (without their prefix): `region`, `country`, `state`, `description`, `summary`. */
  fields: Record<string, string>;
}

const ENTITIES: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };

export function decodeEntities(s: string): string {
  return s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] === "#") {
      const code = e[1]!.toLowerCase() === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
      return Number.isFinite(code) && code > 0 && code < 0x110000 ? String.fromCodePoint(code) : m;
    }
    return ENTITIES[e.toLowerCase()] ?? m;
  });
}

const text = (raw: string): string => decodeEntities(raw.replace(/^\s*<!\[CDATA\[([\s\S]*?)\]\]>\s*$/, "$1").trim());

function firstTag(block: string, name: string): string {
  const m = new RegExp(`<(?:[\\w-]+:)?${name}(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[\\w-]+:)?${name}>`, "i").exec(block);
  return m ? text(m[1]!) : "";
}

export function parseFeed(xml: string): FeedItem[] {
  const out: FeedItem[] = [];
  const blocks = xml.match(/<(item|entry)(?:\s[^>]*)?>[\s\S]*?<\/\1>/gi) ?? [];
  for (const block of blocks) {
    const atomLink = /<link\b[^>]*\bhref=["']([^"']+)["'][^>]*>/i.exec(block);
    const link = firstTag(block, "link") || (atomLink ? decodeEntities(atomLink[1]!) : "");
    const fields: Record<string, string> = {};
    for (const name of ["region", "country", "state", "description", "summary"]) {
      const v = firstTag(block, name);
      if (v) fields[name] = v;
    }
    out.push({
      title: firstTag(block, "title"),
      link,
      id: firstTag(block, "guid") || firstTag(block, "id") || link,
      published: firstTag(block, "pubDate") || firstTag(block, "published") || firstTag(block, "updated"),
      fields,
    });
  }
  return out;
}
