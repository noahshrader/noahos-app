# NoahOS

A personal, native macOS notes app over a plain folder of Markdown files. The files are the source of truth; the app never needs a server or a proprietary format. Design rule: standard system components only (Liquid Glass comes from the OS, nothing custom unless no system component can do the job).

## Layout

- `NoahOS/` — the app target (folder reference: new files are picked up automatically).
  - `Core/` — Foundation-only logic: vault index, tag and embed parsing, Markdown block scanner, note decoding, safe saving (`NoteWriter`), text edits and formatting (`TextEdits`), FSEvents watcher. Nothing here touches the UI.
  - `*.swift` — SwiftUI views, `VaultStore` (vault and selection) and `NoteEditor` (one open note: buffer, autosave, conflicts).
- `Package.swift`, `Tests/` — a command-line test harness that compiles `NoahOS/Core` only.

## Build and test

```
xcodebuild -project NoahOS.xcodeproj -scheme NoahOS -destination 'platform=macOS' build
swift test        # unit tests, plus integration tests against a copy of a real vault
```

Integration tests read `~/Documents/NoahOS-TestVault` (override with `NOAHOS_TEST_VAULT`) and are skipped if it is missing.

## Debug launch options (Debug builds only)

`-devVault <path>` opens a folder without the picker; `-devNote <relative path>` also selects a note. A sandboxed app can only open paths inside its container this way (for example `~/Library/Containers/com.noahshrader.NoahOSNotes/Data/Documents`).

`-devScenario` (with the two flags above) drives the real editor and text view through edit, format, undo, autosave, external-change, conflict and deletion cases, prints `SCENARIO PASS/FAIL` lines and exits. It overwrites the chosen note, so point it at a disposable copy.

## Editing safety

- The text buffer is the source of truth; styling is attributes only, so nothing is rewritten that the user did not type.
- A save never replaces a file whose contents changed since it was read (compared by SHA-256, not modification time). On a conflict the user chooses; edits are never dropped, and on quit or note switch they are saved as `Name (my edits).md` instead.
- Writes are coordinated, staged and read back before `replaceItemAt`, which keeps permissions and extended attributes.
- Notes that are not clean UTF-8, or contain CR or NUL, open read-only.
