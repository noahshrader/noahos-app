import { isNote, isWithin, pathKey, trimAll } from "./text.js";

/** The sign-in provider (`MCPOAuthSettings`). */
export interface ProviderSettings {
  issuer: string;
  audience: string;
  allowedSubjects: string[];
  scope: "read" | "contribute";
}

/** What the Mac pushes (`MCPSettings`, plus what the server cannot know). Everything is optional on the wire and defaults as the Swift decoder does. */
export interface CloudSettings {
  readAll: boolean;
  writeAll: boolean;
  readFolders: string[];
  writeFolders: string[];
  inboxFolder: string;
  instructionsFolder: string;
  provider: ProviderSettings;
  publicURL: string;
  cloudAll: boolean;
  cloudFolders: string[];
  timeZone: string;
  defaultInstructions: string;
}

const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

/** Settings from the JSON the Mac pushed. A missing key keeps the default `MCPSettings.init(from:)` gives it. */
export function parseSettings(raw: unknown): CloudSettings {
  const o = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const p = (o.provider && typeof o.provider === "object" ? o.provider : {}) as Record<string, unknown>;
  return {
    readAll: o.readAll === true,
    writeAll: o.writeAll === true,
    readFolders: strings(o.readFolders),
    writeFolders: strings(o.writeFolders),
    inboxFolder: typeof o.inboxFolder === "string" ? o.inboxFolder : "AI/Inbox",
    instructionsFolder: typeof o.instructionsFolder === "string" ? o.instructionsFolder : "AI/Instructions",
    provider: {
      issuer: typeof p.issuer === "string" ? p.issuer : "",
      audience: typeof p.audience === "string" ? p.audience : "",
      allowedSubjects: strings(p.allowedSubjects),
      scope: p.scope === "read" ? "read" : "contribute",
    },
    publicURL: typeof o.publicURL === "string" ? o.publicURL : "",
    cloudAll: o.cloudAll !== false,
    cloudFolders: strings(o.cloudFolders),
    timeZone: typeof o.timeZone === "string" && o.timeZone ? o.timeZone : "UTC",
    defaultInstructions: typeof o.defaultInstructions === "string" ? o.defaultInstructions : "",
  };
}

// MARK: Path rules (`VaultOperations.validName`, `MCPPolicy`)

function validName(raw: string): string | null {
  const name = trimAll(raw);
  if (!name || name.includes("/") || name.includes(":") || name.startsWith(".")) return null;
  if (new TextEncoder().encode(name).length > 200) return null;
  return name;
}

/** `MCPPolicy.validFolder`: a folder path a provider may name, or null. */
export function validFolder(raw: string): string | null {
  const parts = trimAll(raw).split("/");
  if (parts.length === 0 || parts.some((p) => p === "") || parts.length > 12) return null;
  for (const part of parts) if (validName(part) === null || part === "." || part === "..") return null;
  return parts.map((p) => p.replace(/^[ \t]+|[ \t]+$/g, "")).join("/");
}

/** `MCPPolicy.folder(ofNote:)`: the folder of a note path a provider may name (never the vault's root), or null. */
export function folderOfNote(id: string): string | null {
  const parts = id.split("/");
  const last = parts[parts.length - 1];
  if (parts.length < 2 || last === undefined || !isNote(last)) return null;
  if (parts.some((p) => p === "" || p.startsWith("."))) return null;
  return parts.slice(0, -1).join("/");
}

/** `MCPPolicy.isNotePath`: a Markdown note path a provider may name anywhere in the vault. */
export function isNotePath(id: string): boolean {
  const parts = id.split("/");
  const last = parts[parts.length - 1];
  if (last === undefined || !isNote(last)) return false;
  return !parts.some((p) => p === "" || p.startsWith(".") || p === "..");
}

function clean(folders: string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const f of folders) {
    const valid = validFolder(f);
    if (valid && !seen.has(pathKey(valid))) {
      seen.add(pathKey(valid));
      out.push(valid);
    }
  }
  return out;
}

const within = (path: string, folder: string) => isWithin(pathKey(path), pathKey(folder));

/** What a connection may touch (`MCPPolicy`). */
export class Policy {
  constructor(readonly settings: CloudSettings) {}

  get readsEverything(): boolean { return this.settings.readAll || this.settings.writeAll; }
  get writesEverything(): boolean { return this.settings.writeAll; }
  get readableFolders(): string[] { return clean([...this.settings.readFolders, ...this.settings.writeFolders, this.settings.inboxFolder]); }
  get writableFolders(): string[] { return clean([...this.settings.writeFolders, this.settings.inboxFolder]); }
  get inbox(): string { return clean([this.settings.inboxFolder])[0] ?? "AI/Inbox"; }

  canRead(noteID: string): boolean {
    if (this.readsEverything) return isNotePath(noteID);
    const folder = folderOfNote(noteID);
    return folder !== null && this.readableFolders.some((f) => within(folder, f));
  }

  canWrite(noteID: string): boolean {
    if (this.settings.writeAll) return isNotePath(noteID);
    const folder = folderOfNote(noteID);
    return folder !== null && this.writableFolders.some((f) => within(folder, f));
  }

  canReadFolder(folder: string): boolean {
    if (this.readsEverything) return validFolder(folder) !== null;
    const path = clean([folder])[0] ?? "";
    return path !== "" && this.readableFolders.some((f) => within(path, f));
  }

  /** Whether a note is stored in the cloud copy at all: in the person's cloud scope, and one an AI could read, or an instruction note. */
  inCloudScope(noteID: string): boolean {
    if (!isNotePath(noteID)) return false;
    const folder = noteID.includes("/") ? noteID.slice(0, noteID.lastIndexOf("/")) : "";
    const chosen = this.settings.cloudAll || (folder !== "" && this.settings.cloudFolders.some((f) => { const v = validFolder(f); return v !== null && within(folder, v); }));
    if (!chosen) return false;
    return this.canRead(noteID) || (validFolder(this.settings.instructionsFolder) !== null && folder === validFolder(this.settings.instructionsFolder));
  }
}
