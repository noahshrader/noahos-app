# NoahOS

A personal, native macOS notes app over a plain folder of Markdown files. The files are the source of truth; the app never needs a server or a proprietary format. Design rule: standard system components only (Liquid Glass comes from the OS, nothing custom unless no system component can do the job).

## Layout

- `NoahOS/` — the app target (folder reference: new files are picked up automatically).
  - `Core/` — Foundation-only logic: vault index, tag and embed parsing, Markdown block scanner, note decoding, safe saving (`NoteWriter`), text edits and formatting (`TextEdits`), wiki links and resolution (`WikiLinks`), search (`Search`), list grouping (`NoteListing`), app-owned vault state (`VaultState`), file operations (`VaultOperations`) and link-safe rename (`NoteRenamer`), FSEvents watcher. Nothing here touches the UI.
  - `*.swift` — SwiftUI views, `VaultStore` (vault and selection) and `NoteEditor` (one open note: buffer, autosave, conflicts).
- `Package.swift`, `Tests/` — a command-line test harness that compiles `NoahOS/Core` only.

## Build and test

```
xcodebuild -project NoahOS.xcodeproj -scheme NoahOS -destination 'platform=macOS' build
swift test        # unit tests, plus integration tests against a copy of a real vault
```

Integration tests read `~/Documents/NoahOS-TestVault` (override with `NOAHOS_TEST_VAULT`) and are skipped if it is missing.

## Debug launch options (Debug builds only)

`-devVault <path>` opens a folder without the picker; `-devNote <relative path>` also selects a note; `-devSearch <text>` searches. A sandboxed app can only open paths inside its container this way (for example `~/Library/Containers/com.noahshrader.NoahOSNotes/Data/Documents`).

`-devScenario` (with the two flags above) drives the real editor and text view through edit, format, undo, autosave, external-change, conflict and deletion cases, prints `SCENARIO PASS/FAIL` lines and exits. It overwrites the chosen note, so point it at a disposable copy.

`-devWorkflow` (with `-devVault`, no note needed) runs the Phase 3 scenario against a disposable copy of a vault: search, pins, per-folder sort, new note and folder, rename with link rewriting and pin migration, link following, trash, the daily note and a damaged state file. Both scenarios need the app activated, so launch with `open -n --stderr <log> -a NoahOS.app --args …` and read the log.

## Editing safety

- The text buffer is the source of truth; styling is attributes only, so nothing is rewritten that the user did not type.
- A save never replaces a file whose contents changed since it was read (compared by SHA-256, not modification time). On a conflict the user chooses; edits are never dropped, and on quit or note switch they are saved as `Name (my edits).md` instead.
- Writes are coordinated, staged and read back before `replaceItemAt`, which keeps permissions and extended attributes.
- Notes that are not clean UTF-8, or contain CR or NUL, open read-only.

## Everyday workflow (Phase 3)

- **Search** (⌥⌘F or the toolbar field): every word must match the title or text; case and accents are ignored. Texts are folded once when indexed, so a query is a byte search in memory.
- **Links**: `[[Note]]`, `[[Folder/Note#Heading|Alias]]` and `![[attachment]]` resolve by path, path ending or name, with or without `.md`. Click a link or press ⌘↩ with the caret in it. A link to a missing note offers to create it. The inspector lists backlinks and attachments.
- **App state** lives in `<vault>/.noahos/state.json`: pins, sort order per folder and the daily note settings (folder with `{yyyy}`, template). A file that is not valid JSON is set aside as `state.unreadable-<time>.json`; one that cannot be read is left alone and not used that session.
- **New note / folder** (⌘N, ⇧⌘N), **daily note** (⌘D), **pin** (⇧⌘P), **rename** (⌥⌘R) and **Move to Trash**. Nothing is ever overwritten. Rename moves the file and then rewrites only the target part of each `[[link]]` that pointed at it (hash-checked saves; a note that changed meanwhile is skipped and reported), and moves the pin.

Known gaps: folders cannot be renamed or moved; `[text](Note.md)` links are not followed or rewritten; empty folders are not shown; renaming the open note reopens it, losing caret position and undo history; links in notes that are still iCloud placeholders are not seen until they download.
