# NoahOS

A personal, native macOS notes app over a plain folder of Markdown files. The files are the source of truth; the app never needs a server or a proprietary format. Design rule: standard system components only (Liquid Glass comes from the OS, nothing custom unless no system component can do the job).

## Layout

- `NoahOS/` — the app target (folder reference: new files are picked up automatically).
  - `Core/` — Foundation-only logic: vault index, tag and embed parsing, Markdown block scanner, safe file reading, FSEvents watcher. Nothing here touches the UI.
  - `*.swift` — SwiftUI views and `VaultStore`.
- `Package.swift`, `Tests/` — a command-line test harness that compiles `NoahOS/Core` only.

## Build and test

```
xcodebuild -project NoahOS.xcodeproj -scheme NoahOS -destination 'platform=macOS' build
swift test        # unit tests, plus integration tests against a copy of a real vault
```

Integration tests read `~/Documents/NoahOS-TestVault` (override with `NOAHOS_TEST_VAULT`) and are skipped if it is missing.

## Debug launch options (Debug builds only)

`-devVault <path>` opens a folder without the picker; `-devNote <relative path>` also selects a note. A sandboxed app can only open paths inside its container this way (for example `~/Library/Containers/com.noahshrader.NoahOSNotes/Data/Documents`).
