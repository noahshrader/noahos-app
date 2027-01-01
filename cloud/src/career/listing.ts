import { decodeEntities } from "./feeds.js";

/** What every adapter returns, whatever the source: one role as it was published. Nothing here is the person's; the profile decides what is kept (`rules.ts`). */
export interface Listing {
  /** Stable within its source (the source's own id, or the address of the posting). */
  key: string;
  company: string;
  title: string;
  /** The posting, or the source's page for it: what the person opens. */
  url: string;
  applyUrl: string | null;
  /** The place as the source words it ("Remote - US", "Anywhere in the World", "New York, NY"). */
  location: string;
  /** The source's own word on whether it is remote, when it has one: true, false, or null when only the text says. */
  remote: boolean | null;
  salaryText: string | null;
  /** The published yearly pay in dollars when the source says it as one (converted from hours or months; null for another currency or none). */
  salaryMin: number | null;
  salaryMax: number | null;
  postedAt: string | null;
  /** The posting's text as plain text, cut to `MAX_DESCRIPTION`: what a model is given to read (never stored). Empty when the source gives none. */
  description: string;
}

export const MAX_DESCRIPTION = 6000;

/** HTML (or text with a little) as plain text: tags gone, line breaks and list items kept as lines, entities decoded, cut to the length a model is given. */
export function plainText(html: unknown, max = MAX_DESCRIPTION): string {
  if (typeof html !== "string") return "";
  const text = decodeEntities(html.replace(/<(script|style)\b[\s\S]*?<\/\1>/gi, " ").replace(/<(br|\/p|\/div|\/li|\/h[1-6]|\/tr)\b[^>]*>/gi, "\n").replace(/<li\b[^>]*>/gi, "- ").replace(/<[^>]+>/g, " "))
    .replace(/[ \t\u00a0]+/g, " ").replace(/ ?\n ?/g, "\n").replace(/\n{3,}/g, "\n\n").trim();
  return text.length > max ? text.slice(0, max).trimEnd() + "…" : text;
}

/** A published pay as a yearly amount in dollars, or null: another currency, or a period it does not know, is never guessed at. */
export function yearlyDollars(value: unknown, currency: unknown, period: unknown): number | null {
  const n = typeof value === "string" ? Number(value.replace(/[,\s]/g, "")) : value;
  if (typeof n !== "number" || !Number.isFinite(n) || n <= 0) return null;
  const c = typeof currency === "string" ? currency.trim().toUpperCase() : "";
  if (c !== "" && c !== "USD" && c !== "$") return null;
  const p = typeof period === "string" ? period.toLowerCase() : "";
  if (p === "" || /year|annual|yr/.test(p)) return n;
  if (/month/.test(p)) return n * 12;
  if (/hour/.test(p)) return n * 2080;
  return null;
}

/** An ISO time from whatever a source gives (a date string, or seconds or milliseconds since 1970), or null. */
export function isoTime(value: unknown): string | null {
  let d: Date;
  if (typeof value === "number") d = new Date(value < 1e11 ? value * 1000 : value);
  else if (typeof value === "string" && value.trim() !== "") d = new Date(/^\d+$/.test(value.trim()) ? (Number(value) < 1e11 ? Number(value) * 1000 : Number(value)) : value);
  else return null;
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

export const str = (v: unknown): string => (typeof v === "string" ? v.trim() : typeof v === "number" ? String(v) : "");
