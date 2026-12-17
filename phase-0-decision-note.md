# Phase 0 decision note

Date: 2026-12-16. Code: `Spikes/` (throwaway, Apple frameworks only). Test data: duplicate vault at `~/Documents/NoahOS-TestVault` (2,125 notes, 2.2 GB, no dot-directories, so no plugin config or keys). The original vault was only read; nothing was written to it.

Reproduce: `cd Spikes && swift build`, then `.build/debug/spike <roundtrip|edits|conflict|watch> ~/Documents/NoahOS-TestVault`.

## Direction change (2026-12-16)

The app will not run on the Obsidian vault. It gets its own vault folder in its own iCloud container, and Obsidian is a reference only (see the plan's direction update). Effects on the results below:
- 0A: Obsidian Sync and the writer list are no longer decision inputs. The duplicate vault stays as the test and import corpus.
- 0B and 0C: unchanged and still apply. Byte-exact editing and conflict-safe writes matter for imported notes and for iCloud across devices.
- 0D: deferred to Phase 5. Phase 1 is macOS only with a plain local folder (optionally in iCloud Drive): no iCloud capability, no paid account. The iCloud container needs the paid Apple Developer Program (about $99 a year; free Personal Teams cannot use it) and stays an optional later storage location. The picker prototype stays the free path for iOS.
- Phase 1 item 4 (reading Notebook Navigator settings) is dropped; defaults are chosen by the app.
- New open item: a one-time import from a copy of the old vault.

## Gate summary

- Editor: source text stays the buffer; style it with attributes on a TextKit 2 `NSTextView` (macOS), later `UITextView`. No rich document model. Start with plain AppKit, no dependency.
- File safety: coordinated read, hash-compare, atomic `replaceItemAt`, read-back verify. Detect external changes with FSEvents.
- iOS: not proven. Evidence says a folder picker plus bookmark should work. Needs a physical device (prototype provided).
- Go for Phase 1 (read-only). Phase 2 (write-enabled) is go only after the open items below are closed.

## 0A Vault and sync

Observed (read-only):
- iCloud Drive container is active and caught up; no dataless or `.icloud` placeholder files on this Mac.
- Obsidian is running now. The Sync core plugin is enabled, but there is no `.obsidian/sync.json` and nothing about sync in Obsidian's log. I could not confirm whether a remote vault is connected. Open: check Obsidian Settings > Sync yourself.
- Writers seen in the last 7 days (by modified time): the NoahOS plugin folder (83 files), `Unsorted` (48, clippings), `Projects` (25), `Areas` (12), daily notes (10), `Meetings` (5, Granola), 163 attachments. A 75 second live FSEvents watch of the real vault was silent, so live writer timing is not measured.
- Conflict-looking names such as `... 2.md` exist; not touched.

Concurrent-write scenarios the app must handle:
1. Obsidian edits the open note (in place or atomic replace).
2. Granola sync rewrites a meeting note (it has `preserveLocalEdits`).
3. NoahOS plugin rewrites a note (link titles, cleanup, image links).
4. iCloud delivers another device's edit, or an eviction.
5. A clipper creates files in `Unsorted` while the list is open.
6. The note is renamed, moved or deleted while open.

## 0B Editor fidelity

Measured, headless, on the duplicate vault:
- Round trip with no edits through `NSTextStorage` and a TextKit 2 `NSTextView`: 2,125 of 2,125 byte-identical, including 399 files with no final newline, emoji and decomposed Unicode names. No CR, BOM, NUL or invalid UTF-8 exists in the vault.
- Attribute-only styling (frontmatter, headings, wikilinks, tasks) changes no bytes in any file.
- Targeted edit through `NSTextView.insertText` on 303 sampled notes: saved bytes equal the original spliced at the edit point in all 303; the changed span is exactly the 4 inserted bytes. Undo restored the original bytes in all 303.
- Largest note (103 KB): styling about 1 ms, TextKit 2 layout 17 ms.

Requirements this implies: turn off smart quotes, smart dashes, text replacement, spelling correction and link/data detectors on the text view, use plain text mode, never touch `.layoutManager` (it silently downgrades TextKit 2 to TextKit 1), never regenerate Markdown from a parse.

Libraries (research, current as of 2026-12-16; details and sources in the research report in the session):
- swift-markdown 0.9.0 (Apache-2.0): good for read-only structure and source ranges. Never use its formatter. Ranges are line and UTF-8 column, so convert to UTF-16. No front matter or wikilink support.
- STTextView 2.4.1: strong TextKit 2 base, but GPL v3 or paid licence. Not needed yet.
- MarkdownUI (maintenance) and Textual: read-only renderers, not editors.
- SwiftUI `TextEditor` with `AttributedString`: buffer is attributed, not source. Prototype only.
- nodes-app/swift-markdown-engine (Apache-2.0, macOS only, pre-1.0): useful reference for hiding markers over source.
- CodeMirror 6 in a web view: credible on macOS (MarkEdit does it), weaker on iOS for IME and VoiceOver. Fallback only.
- Known risk: TextKit 2 has reported layout and scroll bugs on long documents. This vault's largest note is 103 KB, so that matters less here.

Rendering compromises: today this is styled source, not Apple Notes style rich text. Hiding Markdown markers (live preview) is not proven and is the next editor risk.

Not verified (needs a person at the keyboard): IME and marked text (Japanese, Chinese), VoiceOver, selection and scroll feel, paste behaviour, typing latency in a real window.

Decision: styled source editing on plain `NSTextView` is the Phase 2 baseline. Try marker concealment as a bounded spike first; if it cannot stay byte-safe, ship source editing.

## 0C External change and safe write

Results on scratch copies:
- Save refuses when disk content differs from what was loaded (compared by SHA-256, not mtime): external edit blocked and external content kept; a bare `touch` or an identical rewrite is not a conflict; a deleted file is reported, not recreated.
- Save strategies: `FileManager.replaceItemAt` kept permissions and extended attributes (new inode); `Data.write(.atomic)` lost the extended attribute; in-place write kept everything but is not crash-safe. Use `replaceItemAt` inside `NSFileCoordinator` with `.forReplacing`.
- Change detection against uncoordinated writers (`>>`, truncate, atomic replace, `touch`):
  - FSEvents saw all of them in about 10 to 50 ms. Use it, on the vault root.
  - `NSFilePresenter` also fired for all, but about 0.9 to 1.1 s late. A coordinated atomic replace from another process arrived as delete plus change. Treat delete as "recheck", not "gone".
  - A per-file kqueue source goes stale after a rename or replace.
- Strategy: FSEvents on the root, on event for the open note re-read and compare hash with the loaded snapshot. Clean buffer: reload. Dirty buffer: show a conflict choice. Re-check right before every save.
- Residual risk: a writer that does not coordinate (Obsidian) can still write between the final check and the rename. The window is milliseconds; reduce it, cannot close it. Autosave stays off until this has been tried against a live Obsidian.

## 0D iOS access

Not tested on a device. The simulator cannot reach this Mac's real iCloud container (and iCloud Drive in iOS 27 simulators was reported unreliable), so a simulator result would prove nothing.
- Prototype: `Spikes/iOSAccess/VaultAccessSpike.swift` (typechecks against the iOS SDK; not run). Picks a folder, saves a bookmark, re-resolves it after relaunch, times enumeration, counts placeholders, does coordinated reads, logs `NSFilePresenter` events. Read-only unless the write toggle is on (use a copy).
- Research (secondary sources, medium-high confidence): a folder from `UIDocumentPicker` or `fileImporter` gives recursive security-scoped access without entitlements; iA Writer reportedly opens Obsidian's iCloud vaults this way; `NSMetadataQuery` is unreliable outside the app container, so use `NSFilePresenter` plus a rescan on foreground; evicted files need coordinated reads or `startDownloadingUbiquitousItem`.
- To run on device: create an iOS App in Xcode, replace its source files with this one, run on a phone, pick a copy of the vault in iCloud Drive, kill and relaunch, then edit a note on the Mac while the app is open.
- If the vault is moved to Obsidian Sync (stored on-device), access from another app is unconfirmed.

## Open items before write-enabled Phase 2

1. Check Obsidian Settings > Sync, and whether a second sync is on for this vault.
2. Hand-test IME, VoiceOver, paste and typing feel in a real editor window.
3. Concealment spike (hide markers while keeping source bytes).
4. Run the iOS prototype on a device.
5. Try the save and conflict path against a live Obsidian editing the same duplicate note.

## Minimal Phase 1 plan

Design rule (decided 2026-12-16): the shell is the newest OS design system (Liquid Glass), 100% native. Standard components only, built with the latest SDK; no custom chrome, colors, fonts, icons or glass effects unless no system component can do the job, and each exception is written down.

1. Multiplatform Xcode project with a macOS target on the latest SDK; `VaultStore` over a chosen folder (persist a security-scoped bookmark).
2. In-memory index: path, title from filename, dates, tag and frontmatter summary; rebuild from disk; FSEvents refresh. Reading 2,125 files and styling them took about 0.9 s here.
3. Three-column `NavigationSplitView` with the standard sidebar, system toolbar and search, system lists and SF Symbols; read-only detail in a TextKit 2 `NSTextView` using system text styles and semantic colors (the Phase 0 styler's hard-coded font sizes get replaced by system styles).
4. Folder order, counts, sort and pins are the app's own defaults, modelled on how Notebook Navigator behaves. Nothing is read from Obsidian configuration.
5. Test: open all notes, assert no file's bytes or mtime changed.
6. Design audit: list every custom view, color, font or effect in the shell; the expected list is empty.

## Status after Phase 1 (2026-12-16)

Phase 1 (read-only macOS shell) is built in the separate `NoahOS` repo (`~/Documents/NoahOS`): standard three-column `NavigationSplitView`, folder tree with counts, tags, Apple Notes style date sections, read-only TextKit 2 source view, attachments inspector, FSEvents refresh. Indexing the 2,125-note test vault takes about 0.3 s. Sandbox access is read-only, so the OS itself blocks writes in this phase.

## Carry-overs into Phase 2 (from review of the Phase 0 spikes)

- Verify before replacing: write the new bytes to the temporary file, read that file back and compare, and only then replace the note. The spike verified after the replace, which can leave bad bytes in the note.
- Compare-then-replace is best-effort against writers that do not use file coordination: a write that lands between the hash check and the rename is overwritten without a conflict. Keep the window small, and re-check the hash immediately before the replace.
- Do not hide evicted-file placeholders: the Phase 0 iOS prototype skipped `.name.icloud` entries. Revisit with Phase 5 (modern macOS iCloud Drive uses ordinary names for evicted files).
- The Phase 0 styler ignored frontmatter and code fences. The app's `SourceStyle` and `TagParser` now share one scanner (`MarkdownBlocks`) that handles both.

## Status after Phase 2 (2026-12-16)

Phase 2 (safe editing) is built in the `NoahOS` repo, branch `phase-2-editing`. The text buffer is the source of truth and styling is attributes only, so nothing the person did not type is rewritten.

- Saving: a note is replaced only if its SHA-256 still matches what was read (not its date). The new bytes are staged and read back first, then swapped in with `replaceItemAt`, so a failure leaves the note untouched. The carry-overs above are done, including the re-check immediately before the swap.
- Conflicts: if something else changed or deleted the note, nothing is overwritten. The person chooses to keep their version, use the disk version, or save theirs as a copy. On quit or note switch, edits that cannot be saved go to "Name (my edits).md" and the person is told.
- Read-only notes: files that are not clean UTF-8, or contain CR or NUL bytes, open read-only rather than being normalised.
- Editing: autosave after 1.5 s, on switching notes, on leaving the app and on quit; formatting (bold, italic, code, strikethrough, headings, lists, checklists) as minimal splices with undo; Return continues lists.
- Bug found and fixed by testing: `NSString.lineRange` splits lines on U+2028 and U+0085, which silently deleted those characters in edits. Lines now end only at "\n".
- Verified: 35 unit tests, including all 2,125 notes opening editable and about 530 sampled notes round-tripping with no write on an unchanged save; a sandboxed scenario in the real app (edit, bold, undo, autosave, conflict, keep mine, external change, deletion) passes 18 checks; styling a 300 K-character note takes about 16 ms. A Release build compiles.
- Folder access: Phase 1 bookmarks are read-only and refuse saves, so the app asks once for the folder again.

Known issues and not yet hand-tested:

- A scripted test that switched notes in code and then typed crashed inside SwiftUI hit-testing (a freed view). Typing after switching notes by hand does not crash, and the cause was not found. Zombie and Address Sanitizer runs showed nothing. Revisit if it ever appears in normal use.
- Still to hand-test: IME composition, VoiceOver, paste, and typing feel.
- Not done: concealing Markdown markers (optional spike), pinned notes, custom folder order, search, wikilink following (Phase 3).
- Editing the live Obsidian vault is out of scope. Use a scratch copy such as `~/Documents/NoahOS-TestVault`.

## Status after Phase 3 (2026-12-16)

Phase 3 (everyday workflow) is built in the `NoahOS` repo, branch `phase-3-workflow`, not yet committed.

- Search: in memory, no database. Note texts are folded (case, accents, width) once when indexed and a query is a byte search over about 13 MB; 8 to 95 ms per query on the 2,125-note vault in a debug build. Every word must match the title or the text; title matches come first.
- Links: `[[path]]`, `[[name]]`, with heading and alias, with or without `.md`; same-folder then shallowest path wins and a tie is reported as ambiguous, never guessed. Links in frontmatter properties and table cells (`\|`) count; code does not. Backlinks come from the index. Following a link scrolls to its heading; a missing target offers to create the note where the link points.
- App state (pins, sort per folder, daily note settings) is `<vault>/.noahos/state.json`: plain JSON beside the notes, skipped by the indexer, tolerant of missing keys, and never overwritten if it cannot be read.
- Operations never overwrite: new notes take "Name 2" if the name is taken; rename refuses an existing name and recovers from a failed case-only rename; trash goes to the system Trash.
- Rename and links: the file is renamed first, then only the target part of each link that resolved to it is rewritten (aliases, headings and all other bytes untouched), each with a hash-checked save. A note that changed meanwhile, or is read-only, is skipped and listed. The pin moves with the note.
- Daily note: from the vault's template, in a folder with the current year (`{yyyy}`), opened if it already exists.
- Independent review found and we fixed: links in properties and table cells not following a rename, a stranded file after a failed case-only rename, a state file that was replaced by defaults when only unreadable, an endless "create note" prompt for `[[Folder/Note]]`, search cancellation not reaching the scan, a spurious "(my edits)" copy when renaming during an autosave, stale index at rename time, daily-note date read twice, a hidden note whose first read failed staying unsearchable.
- Verified: 74 unit tests (including the real-vault integration tests); the editing scenario (18 checks) and a new workflow scenario (33 checks) pass in the real sandboxed app; Debug and Release builds compile.

Known gaps and not yet hand-tested:

- Folders cannot be renamed or moved; only notes. `[text](Note.md)` links are not followed or rewritten. Empty folders are not shown (a new folder starts with an "Untitled" note). Notes that are still iCloud placeholders are not searched or checked for links; rename says so.
- Renaming the open note reopens it, so caret position and undo history are lost.
- Whether a plain click follows a link in the editable text view needs a hand test; ⌘↩ (Open Link) is the guaranteed path. Also to hand-test: the rename and new-folder prompts, the focus after New Note, shortcuts against the system menus, IME, VoiceOver, paste.
- Phase 3.5 (live-preview editor) is planned in the main plan and not started.

## Status after Phase 3.5 (2026-12-16)

Phase 3.5 (live-preview editor) is built in the `NoahOS` repo on `main`. The spike question was whether syntax can be hidden on TextKit 2 without touching the stored text. It can: markers get a zero-size font and clear color (measured zero width through `enumerateTextSegments`), caret positions inside them are skipped, and a custom `NSTextLayoutFragment` draws bullets, checkboxes, quote bars, rules and code backgrounds. CodeMirror was not needed and the editor stays the system text view.

- One mode: no source, code or reading view. Typing Markdown formats because the parser reads the source; a toolbar Format menu and the Format menu bar item apply the same formatting. Copy gives Markdown. Unedited notes and caret moves change no bytes (checked in the real text view).
- Found on the way: AppKit sends no change notification when the undo manager undoes or redoes, so edits made by undo were not marked dirty and would not have autosaved. The editor now watches the text storage's edit notification. `WikiLinkFinder` was also slow (a locale-aware search per link and a linear scan of code spans per match): a 350 K-character note parses in about 30 ms instead of 370 ms, which speeds up indexing too.
- Cost on a 300 K-character note in a debug build: full style about 200 ms (at load), a caret move 2 ms, a keystroke about 60 ms (only changed lines are restyled).
- Verified: 114 unit tests; three sandbox scenarios in the real app (editing 18, workflow 33, live preview 34 checks); Debug and Release builds compile.

Not done, and not yet hand-tested:

- Inline images, a Properties block for frontmatter, tables and callouts rendered; they stay as source or dimmed source.
- VoiceOver reads the hidden marker characters. IME composition near hidden markers, mouse selection across hidden text, a plain click on a link, and dragging need a hand test.
- Formatting's line parser (`TextEdits`) and the preview's line parser (`LivePreview`) both recognise list, heading and quote lines. They agree on everything tested; merging them is a worthwhile cleanup.

## Change after Phase 3.5: markers never show (2026-12-16)

Decision from hands-on use: the editor does not reveal Markdown under the caret, unlike Obsidian. Headings, quotes, lists, rules and emphasis show only styled; formatting is created by typing the trigger (`## `, `- [ ] `, `**x**`) or from the Format menu, and removed with Backspace at the start of a line or the Format menu. Cost: the caret has to be kept out of hidden markers (arrow keys step over them; Backspace/Delete next to a span edit what is visible). A link's address is the one thing still revealed while the caret is in the link, since it can only be edited as text.
