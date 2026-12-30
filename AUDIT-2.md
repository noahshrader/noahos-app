# NoahOS second audit: reliability, performance, consistency

A read of the whole app after `AUDIT-PLAN.md` (Phases 0 to 7, all done) was finished, with three independent reviewers (reliability, performance, consistency and sharing). Nothing here repeats what that plan fixed. The iOS navigation findings (N1 to N3) were checked against the code a second time; the rest are as sure as the confidence given. **Costs are estimates from reading the code, not measurements**, and the plan starts by measuring.

Rank: **H** loses data or breaks something you do every day; **M** you would notice on a big workspace or in an edge case; **L** cleanliness.

---

## 1. Verdict

The foundations hold: Core is pure and tested, file writes are hash-checked, no force-unwrap touches user data, observers are balanced, and there is almost no dead code. What is left falls into four groups:

1. **The iPhone's note navigation is a state machine with a hole in it.** It explains "I tap a note and nothing opens", and "it is open when I come back". (Section 2.)
2. **A few data-loss windows** in the note file session, all narrow, all fixable with unit tests. (Section 3.)
3. **The editor does whole-note work on every key.** Fine for ordinary notes, a stutter for long ones (Granola transcripts). Nothing measures it yet. (Section 4.)
4. **Shared-component and copy drift** between the Mac and the phone: alerts, empty states, radii, fills, pickers, menus. (Section 5.)

---

## 2. The iPhone's note navigation (what you have been seeing)

`FolderBrowser` (`WorkspaceSplitView.swift`) decides what is on screen from two values that nothing keeps in step: `note` (`PhoneWorkspace.noteSelection`) and `column` (`preferredCompactColumn`). `column` is written only from `.onChange(of: note)` and `.onAppear`. `note` is **never cleared when you go back out of a note**; the screen is popped and the selection stays set. A row tap (`.opening`, `CardRow.swift`) only assigns `note`.

| # | Rank | Finding | Sure |
|---|---|---|---|
| N1 | H | **Confirmed in the simulator (Phase A).** **Opening the note that is already selected does nothing.** Open A, go back, tap A again (or open it from Search or a link): `noteSelection = id` assigns the same value, `onChange` does not fire, `column` never becomes `.detail`. The Mac handles this case explicitly (`WorkspaceStore`); the phone and `FolderTab` do not. `PhoneWorkspace.swift:233`. | mechanism 85% |
| N2 | H? | **Not reproduced in the simulator (Phase A): with a programmatic Back, the next note opened.** **After a swipe back, `column` may still read `.detail`.** Then the next tap changes `note`, but `column = .detail` is a no-op and nothing is pushed: "tap another note, it doesn't open". Depends on whether SwiftUI writes `.content` back to the binding on an interactive pop; needs a device repro. | 55% |
| N3 | H | **Confirmed in the simulator (Phase A).** **`.onAppear { if note != nil { column = .detail } }` is why the note is "open when I come back".** `note` was never cleared, so showing the Notes tab again pushes the old note uninvited. | 75% |
| N4 | M | **`.task(id: index.notes.count)` forces `column = .content`** in a workspace with no folders, on every change of note count (a new note, a sync). It can eject you from a note, and race the `.detail` set for a new note. `WorkspaceSplitView.swift:42`. | 80% |
| N5 | M | **A transient scan clears the open note.** `leaveWhatIsGone` sets `noteSelection = nil` the moment one scan lacks the note (iCloud stub and download transitions, the snapshot-to-scan handover), which moves `column` to the list. Same for folder and stack steps. `PhoneWorkspace.swift:178`. | 60% |

**Root cause and fix.** "Show this note" is a side effect of a value changing, so repeating it, or returning from it, does nothing. Make it one explicit state: the detail is shown if and only if the note is shown, and leaving the detail clears the note.

- One `DetailPresentation` (Shared or phone) that owns `note` and `column` together: `open(id)` sets both; a pop (observed through `column != .detail` in the compact size class, or `navigationDestination(item:)` on the content stack) clears `note`.
- `onAppear` re-pushes only for a selection made while the tab was off screen (clear it once consumed).
- `PhoneWorkspace.open(noteID:)`, a tap, a search result, a link and `FolderTab` all go through it.
- N4 runs once per workspace, not per note count; N5 clears only when the note is missing in two consecutive scans (or `ICloudFile.availability == nil`).
- Verify N2 first with a device probe (as was done for the heading droop) so the fix is for the real cause.

---

## 3. Reliability: data and concurrency

| # | Rank | Finding | Sure |
|---|---|---|---|
| B1 | H | **Keystrokes typed during a merge write are lost or left un-saved.** `NoteFileSession.mergeWithDisk` checks the buffer equals `mine`, awaits the write, then unconditionally sets `isDirty = false`, `baseText = merged` and may replace the text. Text typed in between is wiped, or left unsaved with `isDirty == false` so `close()` skips it. `performSave` already re-checks `liveText()`; the merge path does not. `NoteFileSession.swift:188-216`. | code 95%; needs an external change plus typing in a short window |
| B2 | M | A save in flight at `close()` can write the pre-merge buffer over the merged file, silently reverting the other device's lines (`:376`). | 60% |
| B3 | M | `close()` while held overwrites earlier left edits (`leftEdits = nil`), and if `close()` runs after `saveBeforeMove` finished nobody writes them (`:380`). | 80% |
| B4 | M | **The iPhone never wires `didSave`**, so its own saves do not patch the index (the Mac does, `WorkspaceStore.swift:204`). Index text, title and sort date stay stale until the watcher reports (about 1 s), and reopening a note in that window seeds the editor with the old text. `NoteEditorScreen.swift:116`. | 95% |
| B5 | M | **A folder rename, move or trash does not follow open notes on the phone** (`relocateOpenNotes` is Mac-only). The editor keeps writing to the old URL, edits typed during the file work are reported lost, and the Inbox and Planner tab notes show "No note selected". Matters most on iPad. | 85% |
| B6 | M | Folder trash is not excluded from note operations: a note can be renamed or created inside the folder being trashed (a create re-makes the folder). `WorkspaceCore+Operations.swift:25`. | 70% |
| B7 | M | **Backgrounding with a conflict or a held session leaves typing unsaved** (`saveNow` returns early; the Mac writes a copy). The background task has no expiration handler. | 80% |
| B8 | L | iPhone settings are not flushed on backgrounding (the Mac flushes on terminate). | 70% |
| B9 | L | One hung coordinated write (an iCloud download) holds `isOperating` and so every scan: the workspace stops updating until restart. No timeout. | 50% |
| C1 | L | **Not reproduced in the simulator (Phase A): a tab switch keeps the same text view and session, and typing after it was saved.** **A tab switch may rebind the editor's session without rebinding its text view.** `NoteTextView.Coordinator` keeps the first `session`; `open()` has no `guard session == nil`; `onDisappear` closes it. If SwiftUI keeps the reader across the tab switch, typing goes to a closed session and `performSave` writes nothing. `OpenReaders.swift:20` shows the authors expected this path. **Verify on a device before anything else:** type in the Scratchpad, switch tab, return, type, force-quit. | 35% |
| C2 | M | `open()` does not stop when cancelled: leaving while a note is made, renamed or downloaded still registers a ghost session that `discardIfBlank` and `saveAll` then trip over. | 75% |
| C3 | L | `discardIfBlank` also fires on a tab switch, so glancing away from a blank new note trashes it. | 50% |
| C4 | L | A workspace switch resets the readers without flushing them first (the Mac flushes). | 60% |
| C5 | L | `NoteWriter.read` turns any read error into "missing": a transient iCloud error shows "This Note Is Gone". `NoteWriter.swift:50`. | 90% |
| C6 | L | Queued watcher callbacks from the old workspace can reconcile against the new root. `WorkspaceCore.swift:195`. | 50% |
| E1 | M | **The phone never shows `errorMessage` as an alert.** Refused renames, moves and deletes, "more than one note is called…" and failed saves land in `errorMessage`, whose only phone display is a red text on the root folder list (`WorkspaceSplitView.swift:106`), invisible anywhere else and never cleared. (Phase 6's note says it is an alert on the phone too; it is not.) | 95% |

---

## 4. Performance

| # | Rank | Finding |
|---|---|---|
| P1 | H | **Measured (Phase A): 13 ms a key at 50 KB, 30 ms at 200 KB, the growth all parse.** **Every keystroke re-parses and re-diffs the whole note on the main thread** (`LivePreviewStyler.textChanged` to `LivePreviewModel.parse`: about a dozen whole-text passes including eight regexes, then a line diff and `blockLooks` for old and new). Only the styling is incremental. Probably under 2 ms at 5 to 10 KB; a guess of 10 to 40 ms per key at 100 KB. **Nothing measures typing today** (`-devBench` is workspace actions only). |
| P2 | H | **Opening a note, or changing the type scale, styles the whole note on main** (`restyleAll`): a new paragraph style and decoration per line, fonts rebuilt uncached (`platformFont`, `font.with(bold:)` through `NSFontManager`), ordered items measured twice. Part of the 38 ms first draw. |
| P3 | M | A second whole-note scan per key just to decide a menu item (`FormattingSession.textChanged` to `NoteProperties.change`, for any note with frontmatter). Derive it from the model just parsed. |
| P4 | M | The Return key re-parses up to twice more (`listReturn`, `bareLink`, `unwrap`, `fenceTyped`, `toggleCodeBlock` each call `parse`). Pass `styler.model` when it is not stale, as `backspace` already does. |
| P5 | M | After every autosave the open note re-reads, re-hashes and asks iCloud for versions (`diskMayHaveChanged`), because the app's own save changes the record the task is keyed on. Record the save's modified date and size as ours. |
| P6 | M | Mac editor rebuilt on every index change: `updateNSView` assigns `header` unconditionally, forcing a text-view layout per autosave. |
| P7 | M | iOS: every decoded picture invalidates the layout of the whole document (`NoteTextView.swift:151`); the Mac only redraws. N pictures means N full relayouts and scroll-height jumps. |
| P8 | M | Every width change (live resize, rotation) restyles all tables and embeds, with 3 to 4 file-system calls per embed on main. Debounce to the end of live resize; cache embed inputs by path and modified date. |
| P9 | M | The Mac scans the whole workspace at `.userInitiated` on every app activation, redundantly (`DailiesModel.roll` starts with `refreshIndex()` while the planner is on), cancelling a scan in flight. Contradicts the plan's "watcher scans are `.utility`". |
| P10 | M | iOS runs a full scan on every foreground return, and the iCloud conflict check queries every note after any scan more than 60 s after the last. About 1.2 s of utility IO at 1,500 notes, repeatedly; a battery cost. |
| P11 | M | The Mac decodes the snapshot on the main thread at launch (linear: about 100 ms at 10,000 notes). iOS already does it off main. |
| P12 | M | Granola sync does O(total workspace text) on the main actor every sync (`attendeeLinks`). Do it off main, or index emails while scanning. |
| P13 | M | iOS never patches the index after its own save (see B4); `WorkspaceIndex.replacing` is O(workspace) on main per save. |
| P14 | M | `index` is republished even when nothing changed, and many views read the whole property (`adopt`, `WorkspaceCore.swift:329`): the unfinished part of R9. Skip equal results; expose tags, counts and thumbnails as small observed values. |
| P15 | M | Thumbnail decoding is serial and cannot be cancelled: a flick through a long list queues a decode per passed row. |
| P16 | L | Per-draw allocations in `PreviewFragment.draw` (checkbox and chevron symbol images, `enumerateAttribute` per paragraph); Mermaid reads a multi-MB script on main and caches without bound; Mac `mouseMoved` does 3 to 4 layout hit tests per event; iOS `layoutSubviews` measures the title every scroll frame; a few quadratic scans (`blocked.contains`, `table(containingLine:)`); search re-runs on every index change while open; restyle one run-loop turn after the edit (two layouts per key). |

---

## 5. Consistency and shared components

| # | Rank | Finding |
|---|---|---|
| S1 | M | **Alert and empty-state copy differs by platform.** Notice alert "Please Note" (Mac) versus "NoahOS" (phone); save error "Couldn't Save" versus "Couldn’t Finish That". Empty states are Title Case on the Mac and sentence case on the phone ("No Notes" / "No notes", "No Note Selected" / "No note selected"); the failed-note state is written twice on the phone with different icons. One `Copy` enum in Shared and one casing rule (decided: Title Case, Phase H). |
| S2 | M | **About 20 user-facing strings use a straight apostrophe** where the rest use a curly one (`NoteDetailView`, `NoteSessionAlerts`, `NoteContent`, `CloudSettingsView`, `WorkspaceSettingsSections`, `TimelinePage`, `PlannerScreen`, `InboxScreen`, `NoteConflictSheet`, Granola, Cloud, MCP). Messages also mix "could not", "couldn’t", "can’t" and "cannot". Pick one. |
| S3 | M | **Plurals are hand-rolled** (ternaries in six places) or missing ("1 notes are not downloaded"). Use Foundation inflection or one `plural` helper in Core. |
| S4 | M | **The Reminders access notice and banner are built twice** with different copy (Mac "Open Privacy Settings", phone "Open Settings"; "Nothing leaves your Mac" versus "…your devices"). The List and Repeat pickers are copied verbatim between `TaskDetails` and `TasksScreen`. Put the copy in Core and the two pickers beside `ReminderRepeatOptions`. |
| S5 | M | **Faint fills are five different alphas** (0.04, 0.05, 0.08, 0.1, 0.12) of `Palette.label` or `Color.primary` in the editor's boxes and in SwiftUI chrome. Name three or four in `Palette`. |
| S6 | M | **Corner radii are literals** (2, 4, 6, 7, 8, 10, 20, 22); a row's shape is 10 in three places (9.5 in another); only `SectionCard` and `CardRow` use `.continuous`. A small `Radius` enum with one corner style. |
| S7 | M | The fold chevron is hand-built three times on the Mac (and again on the phone with its own size). A shared `FoldChevron`. |
| S8 | M | Mac settings notes (`Text(...).font(.callout).foregroundStyle(...)`, about 20 times) bypass `Form` footers that `WorkspaceSettingsSections` uses. One `SettingsNote(.secondary / .problem / .warning)`. |
| S9 | M | The note context menu is half shared (`NoteListView` hand-builds Open in New Window, Pin, Rename, Delete around `NoteMenuItems`); the pin label and symbol logic is in two places and `Button("Delete", systemImage: "trash", role: .destructive)` is written eight times. `PinButton` and `DeleteButton` beside `NoteMenuItems`. |
| S10 | M | The phone's folder menu is defined twice (SwiftUI `FolderMenuItems` and UIKit `SidebarList.menu(forFolder:)`), with the inbox-protect rule repeated in the swipe. One `FolderMenuAction` enum both read. |
| S11 | M | The phone's "Clean Up Formatting" result uses its own `notice` state and alert, where the Mac routes through the store's notice. Use `workspace.addNotice`. |
| S12 | L | `Noticing` sits in `InboxGuard.swift`; the type scale is `Typography` roles on the Mac but system text styles on the phone (25 or more uses), so the roles apply to the Mac only (decided: on purpose, Phase H); the editor inset 25 is a literal that restates `gutter + lineFragmentPadding`; bottom padding 24 repeats `SectionCard.gap` five times; the top-strip fade is duplicated (`NotePanel`, `NoteWindow`); fold animations are bare `withAnimation`. |
| S13 | L | Two different `NoteRowModel` and `NoteRow` types share a name across targets (and `NoteEditorScreen` is defined twice, the Mac one in `NoteDetailView.swift`); a stale comment in `NoteDateStyle` says the phone adds the time; `choose(_:)` differs between the stores (the phone releases the security scope on failure, the Mac does not; the copy differs); prompt confirm labels differ ("OK" versus "Rename"). |
| S14 | L | The `Binding(get: { x != nil }, set: { if !$0 { x = nil } })` alert pattern is repeated nine times; mixed `Task.sleep` APIs in two files; `#if DEBUG` launch handling still sits in a few production views. |
| S15 | L | **Large files that mix responsibilities:** `NoteTextView.swift` (787: representable, `NoteUITextView`, title view and delegate, undo stand-in), `TasksScreen.swift` (500: list, rows, sheets, calendar), `NoteListView.swift` (443: list, row, header, AppKit shims), `AppShell.swift`, `PhoneLists.swift`. The big Core and parser files are cohesive and stay. |

---

## 6. Implementation plan

Each phase ends with the app working, tests green, and both apps installed. A phase is a chunk to ask for on its own. Order is by what you feel and what can lose work, not by size. Sizes: S about a day, M a few days.

### Phase A: Find out (S). Measure before building. Done (2026-12-25)

1. **Probes for C1** (type, switch tab, return, type) **and N1 to N3** (open, Back, tap the same, tap another, change tab and return): `-devNavigation`, which does what a person does and prints what is on the screen. The result decides how big Phases B and C are.
2. **A typing benchmark** (`-devTyping`, Mac and phone): types into a generated 5 KB, 50 KB and 200 KB note with signposts around `parse`, `blockLooks`, `apply` and layout; prints milliseconds. Record today's numbers here. This decides how far P1 and P2 go.

*Done when:* C1 and N2 are confirmed or dropped, and the typing numbers are in this file.

#### Phase A: results

**The typing numbers.** `-devTyping` (Mac and phone, shared note generator `TypingBench`) opens a generated note of 5, 50 and 200 KB (frontmatter, headings, emphasis, links, lists, tasks, a quote, code, a table) in the real text view and times a key from the call until the characters are in, the note is styled and the visible lines are laid out. Build with `SWIFT_OPTIMIZATION_LEVEL=-O`: `xcodebuild … -configuration Debug SWIFT_OPTIMIZATION_LEVEL=-O`, then run with `-devWorkspace <folder> -devTyping` (the folder is made if it is empty; the Mac's must be inside the app's container). The phone figures are the simulator's, on the Mac's processor: a phone is slower. Median in ms (95th percentile in brackets):

| | Mac 5 KB | Mac 50 KB | Mac 200 KB | Phone 5 KB | Phone 50 KB | Phone 200 KB |
|---|---|---|---|---|---|---|
| Parse alone | 0.4 | 4.1 | 19.7 | 0.4 | 4.4 | 18.9 |
| A character at the start | 7.4 (9) | 12.7 (15) | 29.9 (34) | 4.7 (16) | 12.3 (15) | 32.0 (37) |
| A character in the middle | 9.2 (11) | 14.4 (17) | 29.0 (33) | 6.5 (15) | 14.0 (23) | 32.1 (69) |
| A character at the end | 5.1 (9) | 12.7 (23) | 27.0 (30) | 3.9 (12) | 10.5 (12) | 28.5 (31) |
| Return in the middle | 8.5 (18) | 14.4 (25) | 46.3 (51) | 10.5 (15) | 21.9 (49) | 57.1 (61) |
| Note open, until shown and laid out | 229 (cold) | 50 | 112 | 1,774 (cold) | 297 | 369 |

What they say:

- **The cost grows with the note and the parse is all of the growth.** From 5 to 200 KB a key costs about 20 ms more, and the parse alone costs 19 ms more. The position of the key does not matter: the whole note is parsed wherever you type.
- **A frame is 16 ms (8 on a ProMotion phone).** A key is inside one at 5 KB, about at it at 50 KB (13 to 14 ms, the simulator's phone figure; a real phone will be over), and two frames over at 200 KB. So a long note, a Granola transcript or a pasted document, stutters while typing, and an ordinary note does not.
- **Return costs 1.5 to 2 times a character** at 200 KB (46 and 57 ms): the extra parses of P4.
- **A note opens in 50 to 110 ms on the Mac and 300 to 370 ms on the phone** at 50 and 200 KB (P2); the first note after launch is slower still (the cold figures).

**What this decides.** Phase E (P3, P4) is worth doing for all notes, and P4 alone takes a Return at 200 KB from 46 ms toward 30. Phase F is only for notes over about 100 KB: for them the incremental parse is the whole cure (a parse of the edited block only costs under a millisecond), so do it if you keep notes that long, and skip it otherwise. Also ask what your longest real note is.

**N1 to N3 and C1, in the simulator** (`-devNavigation`, which chooses notes, goes Back, and changes tab as a person does, and prints `NAV` lines):

| Probe | Result |
|---|---|
| A note chosen from the list shows | yes |
| After Back, the note is gone from the screen, and `noteSelection` is still set | yes, yes (the root of N1 and N3) |
| N2: another note chosen after Back shows | **yes: not reproduced** |
| N1: the note just left, chosen again, shows | **no: confirmed** |
| N3: returning to the Notes tab after Back brings the old note back uninvited | **yes: confirmed** |
| C1: typing before and after a tab switch is saved, in the same text view and one session | **yes: not reproduced** |

N1 and N3 together are exactly the first thing you described: tap the note you just left, nothing opens; go to another view and come back, and it is open. N2 did not reproduce with a programmatic Back; it may need the interactive swipe or a tap landing while the pop animates, which the simulator cannot be driven to do here. **Phase B's fix does not depend on N2** (it makes "show this note" an explicit state and clears it on leaving, which removes the cases N2 could be), but if you still see "tap another note after Back, nothing" once Phase B is in, tell me how you went back (swipe or button). C1 is dropped for a tab switch (the tab view keeps the screen); leave its fix in Phase B as a guard (`guard session == nil`) only.

Both probes were run on the simulator's iOS, not the phone's; the first run of Phase B should repeat them on the device (`devicectl device process launch --console`).

### Phase B: The iPhone opens what you tap (M). Done (2026-12-25)

1. One `DetailPresentation` owning `note` and `column` (section 2): `open(id)` sets both, a pop clears `note`, `onAppear` re-pushes only an unconsumed selection. Route taps, Search, links and `FolderTab` through it.
2. N4 once per workspace; N5 two-scan rule.
3. C1 did not reproduce, so only the guard: `guard session == nil` in `open()`, and the text view's identity follows the session. Fix C2 and C3 (a ghost session after a cancelled open; a blank note discarded on disappearance) with it.
4. Scenario tests in the simulator (`-devPhoneOps`): tap, back, tap the same, tap another, switch tabs and return; a scan that drops the note once.

*Done when:* the scenarios pass (the `-devNavigation` probes become checks: N1 shows, N3 does not), and you cannot reproduce "tap and nothing opens".

#### Phase B: done

**The fix is one rule in one place:** a note is open exactly while its screen is shown (`ShowingDetail`, `WorkspaceSplitView.swift`, which the Notes tab and the Inbox and Planner tabs both use). A note chosen shows the detail (as before); the detail left (the back button or a swipe, which does write `.content` back to the binding: N2 was never a separate bug) closes the note, in a stack only, so an iPad's columns keep the note open when a folder is chosen. So choosing the same note again is a change and shows it (N1), and showing the tab again has no note to put back (N3). N4: the no-folders jump to the list no longer runs while a note is open (it would now close it).

**Also:** `NoteReader.open()` stops if its screen was left while the note was being made, renamed or downloaded (C2: it opened a session on a screen that had gone), and a reader that is left drops its session (`session = nil`), so a screen that comes back is bound to a new session and text view and not to a closed one (the C1 guard).

**Not done, with the reason:** N5 (a transient scan clearing the open note): no case of it was found and a two-scan rule would be a guess; the note is still cleared at the first scan that lacks it, as it was. C3 (a blank note discarded when another tab is shown): the tab view does not disappear the screen (the C1 probe), so there is no case.

**The checks:** `-devNavigation` is now eight checks that fail before the change (the note just left did not show, the tab brought it back uninvited, Back left the note open) and pass after, and `-devEdit` still passes whole. The Inbox and Planner tabs share the modifier and were not driven separately, and neither was the iPad's regular width; run them on the device.

### Phase C: No lost typing (M). Done (2026-12-25), with what is left below

1. B1 (re-read the buffer after the merge write, loop), B2, B3 in `NoteFileSession`, each with a unit test that types during the write.
2. B7: flush a held or conflicted session on backgrounding (copy if needed), with an expiration handler. B8: flush settings.
3. B4 and P13: wire `didSave` on the phone, so its saves patch the index; reopening seeds from the saved text.
4. B5 and B6: the phone follows folder moves, renames and trashes (`relocateOpenNotes`, tab notes, held sessions); folder trash registers its notes with the operations ledger. C4, C5 (read errors are not "missing"), C6.
5. B9: a timeout that surfaces "still working" and releases the ledger.

*Done when:* each window has a failing-before test, and `-devPhoneOps` and `-devSequences` pass.

#### Phase C: done

**Fixed, each with a check that fails without it.**

- **B1** (`NoteFileSession.mergeWithDisk`): text typed while a merge is written was wiped from the view or left unsaved. The buffer is looked at again after the write; if it changed, the baseline stays the file that was merged with (the buffer is never saved over the other side's lines: a save is refused and merges), and what was typed goes in on the next pass, so what was typed is in the file with both sides' changes. **B2** is the same fix (a close while the merge is written finds the baseline unmoved, and merges); it has no test of its own, since the timing cannot be made exact.
- **B3**: a second `close()` while the file moves no longer erases the edits the first left, and edits left after the write for the move are written when the file is released (`release`), not never.
- **B4** and the phone half of **P13**: the phone's own saves patch the index (`didSave`), as the Mac's do, so a note reopened at once is seeded with what was saved.
- **B5**: a folder renamed or moved (both apps) holds the sessions of the notes in it from the first save until the files are where they are going, as a note's rename does, and the screens follow in the same step that shows the notes in their new places. The phone's screens follow (`PhoneWorkspace.relocateOpenNotes`): the same text view stays, with what was typed before and during, saved in the new place and not as a copy. A folder trashed holds and then discards them as a note's trash does.
- **B8**: the settings are in the file before the app is suspended (`BackgroundWork`, which keeps the app running until the write is done or the system takes the time back). **B7**, the part that is safe: the save on leaving the front uses the same helper, which has the expiration handler the old call lacked.
- **C4**: opening another workspace writes what is typed first, while the old one is still reachable (the Mac does).
- **C5**: a read that failed while the file is there is no longer "This Note Is Gone".

**Not done, with the reason.**

- **B6** remainder: a note renamed, or made, inside a folder while it is being trashed is not refused. It needs a state for "a folder operation is on the way" that the note operations read; the ledger cannot be used (the folder's own scan waits for it). A window of about the length of a trash; no case seen.
- **B7** remainder: a held or conflicted session is not written when the app leaves the front. A conflict is the person's to resolve, and writing a copy under it would change what the sheet offers when they return; a held session is released within a second or so. Neither loses text unless the app is also killed at that moment.
- **B9** (a timeout on file work that hangs) and **C6** (a watcher callback from the workspace just left): no case seen, and a timeout that gave up on a coordinated write would be a guess at what a safe time is.

**Checks.** 4 new unit tests (826 pass), 4 new phone checks in `-devPhoneOps` (the folder rename under an open note; the "same text view" and "saved in the new place" checks fail on the old code), `-devEdit`, `-devNavigation`, and on the Mac `-devSequences` and `-devWindows` pass; `-devSidebar` passes its folder-move checks and fails two mouse-click timing checks (a click that took 3 s to select), which this does not touch.

### Phase D: Errors are seen on the phone (S). Done (2026-12-25)

1. Move `WorkspaceMessages` (Mac `ContentView`) to Shared as a generic modifier over `WorkspaceCore`; the phone uses it at the root; delete the red text overlay. E1.
2. S11 (one notice channel for Clean Up Formatting) and the one `Binding.isPresent` helper (S14).

*Done when:* a refused rename on the phone shows an alert anywhere in the Notes tab.

#### Phase D: done

- **E1**: `WorkspaceMessages` is in Shared (`showsWorkspaceMessages(of: WorkspaceCore)`), the Mac's windows use it as before, and the phone has it once, over the tabs (`PhoneTabs`), so a refused rename, move or delete, "More than one note is called…" and a failed save are an alert in any tab, as on the Mac, and are cleared when answered. The red text over the root folder list is gone, and so is `errorMessage` as the no-workspace screen's description (the same alert says it, over that screen too). The phone's notices now have the Mac's titles ("Please Note", "Couldn’t Finish That"); Phase H does the rest of the copy.
- **S11**: Clean Up Formatting on the phone says what it found through `workspace.addNotice`, like the Mac, and the notice is shown by the one alert (the editor's own state and alert are gone). Two notices said together are one alert, as paragraphs.
- **S14**: `Binding.isPresent` (`BindingIsPresent.swift`) replaces the `Binding(get: { x != nil }, set: …)` written out at every alert.

**Checks.** `-devPhoneOps` has 3 new checks (32 pass): a refused folder rename sets the message, a `UIAlertController` titled "Couldn’t Finish That" with that message is on screen, and it is gone when the message is cleared. `-devNavigation` and, on the Mac, `-devSequences`, `-devWindows` and `-devCleanup` pass; `swift test` (826) passes.

### Phase E: Cheap typing and activation wins (M). Done (2026-12-25), with what was measured and left below

The safe fixes that do not change the architecture: P2's caching half (`platformFont` roles, the bold and italic variants, `plainParagraph` per `Typography`, ordered-number widths: it helps every note and opening is its main cost), P3, P4 (pass `styler.model`: a Return at 200 KB should go from about 50 ms toward 30), P5, P6 (guard the header assignment), P7 (iOS redraw instead of relayout), P9 (the Mac scans on activation only if the day changed or today's note is missing), P12 (Granola off main), P15 (cancel before decode), P16's small items. Re-run Phase A's benchmark after.

*Done when:* the numbers moved, and typing for a minute shows no extra scans or reads in the signposts.

#### Phase E: done

**Done.**

- **P4** (the Return key): `Formatting.returnKey(in:caret:model:)` reads the line from the model the editor has already parsed, when it is current (`!modelIsStale`), on both platforms, so a Return parses once (the restyle) and not twice. A Return at 200 KB: Mac 46 to 29 ms, phone 57 to 36 ms, which is what a character costs.
- **P3**: the menu's Enable/Disable Properties is decided from the model just parsed (`NoteProperties.change(for:shown:)`, `FormattingSession.textChanged(to:propertiesShown:)`), not by scanning the note again for every key; the text-only form stays for loads, and both say the same (tested).
- **P5**: the session notes what the file looked like right after its own save (`FileStamp`, modification date and size) and does not read, hash and ask iCloud about the note again when the index reports exactly that (`diskMayHaveChanged(indexHolds:)`). The app coming forward, the watcher and every other caller pass no stamp and still look. A test fails without it.
- **P6**: the Mac text view lays out again for a new header only if the header's height changed (every autosave hands it a new one).
- **P7**: the phone lays the document out again once for the pictures that arrive within 50 ms of each other, not once for each. Checked in the simulator: a note with a picture still shows it.
- **P9**: a roll of the planner (opening the app, the day changing, turning it on) scans the workspace first only if it was not done already for this workspace, day and planner folder with today's note in the index; bringing the app forward is otherwise no scan (the watcher keeps the index).
- **P12**: the Granola sync reads the notes' text for attendee links off the main thread, at utility priority.
- **P15**: a thumbnail whose row has gone is not decoded (the loader checks for cancellation at its turn), and a cancelled one is not shown as a failure.
- **P16, the Mermaid cache**: it holds 32 diagrams, the longest unused let go (each edit of a diagram's source was a new, kept, pair of PDF pages).

**Measured and not done.**

- **P2's caching half.** A profile of the Mac (`sample` while `-devTyping` opened and typed in notes of 5 to 200 KB) puts fonts at about 7% of styling a note (`NSFontManager`, 5 of 75 samples under `restyleAll`) and the rest in TextKit; a font cache would move opening by a few milliseconds. Not built: the audit's guess was wrong. What is large is the parse's regular expressions (about a fifth of all the time spent), which is Phase F.
- **P16's other small items** (checkbox and chevron images per draw, the iOS title measured in `layoutSubviews`, search re-run on index changes, the restyle one turn after the edit): the checkbox image is 1 of 35 samples of drawing; none shows in the profile or in a measured number, so none was touched.

**The numbers** (median ms, before in brackets; `-devTyping`, `-O`):

| | 5 KB | 50 KB | 200 KB |
|---|---|---|---|
| Mac, a character in the middle | 8.9 (9.2) | 13.1 (14.4) | 29.6 (29.0) |
| Mac, Return in the middle | 8.1 (8.5) | 15.1 (14.4) | **28.7 (46.3)** |
| Phone (simulator), a character in the middle | 9.7 (6.5) | 12.8 (14.0) | 29.4 (32.1) |
| Phone (simulator), Return in the middle | 9.6 (10.5) | 16.4 (21.9) | **35.5 (57.1)** |

A character is where it was (the parse, Phase F's). Opening a note is not changed either (the Mac's 42 and 149 ms at 50 and 200 KB against 50 and 112 before, within the run-to-run spread).

**Checks.** 5 new unit tests (831 pass; the stamp test fails without the fix); `-devTyping` on both; the phone's `-devPhoneOps` (32), `-devNavigation` and `-devEdit`; on the Mac `-devSequences`, `-devWindows`, `-devDailies`, `-devGranola` and `-devCleanup` pass. `-devProperties` fails 15 checks, the same 15 on the code before this phase (with a fixture made from its description; not looked into).

### Phase F: Typing and opening in long notes (L). Done (2026-12-25), with what was left below

Deferred at first (a key was 13 ms at 50 KB and about 30 ms at 200 KB, fine for ordinary notes, and the incremental parse is the riskiest change in this plan; P2's caching half moved to Phase E), then done on request, with the property test below as the guard.

1. (Moved to Phase E: P2's caching.)
2. P1: reparse only the edited block, extended to its fence, frontmatter or table, and splice into the previous model; skip `blockLooks` when its inputs are unchanged; inline regexes only on the block. Property-test it: the spliced model must equal a full parse for random edits (as the index patches are tested against a scan).
3. Style the viewport first and the rest in chunks on open; parse off main for the first load (`LivePreviewModel` is `Sendable`).
4. P8: debounce object restyles to the end of live resize and cache embed inputs.

*Done when:* typing in the 200 KB note stays under one frame of main-thread work, and the spliced-model property test holds.

#### Phase F: done

- **P1, the incremental parse** (`LivePreviewIncremental.swift`, Core). `LivePreviewModel.reparsed(text, edited:)`: a model's lines are each read from the line alone, except where a state runs from line to line (a code block, the frontmatter, a table), and a blank line outside all three starts none and ends none. So the text from the blank line before the edit to the blank line after it is read by itself (`parseLines`, the same function a whole parse uses), and the lines on either side are the old ones, moved by what the edit added; the headings, code blocks and diagrams are made from the lines as before, so they cannot differ. Where that does not hold the text is parsed whole, and that is the answer, not an approximation: an edit that opens or closes a code block for what follows (the window's last line is then not outside it), and anything that touches frontmatter or the first line of a note that starts as frontmatter does (a note whose frontmatter is not closed has no code blocks, so an edit that closes it, or destroys its opening line, changes lines far below). The styler passes the edit the text storage reported (`PendingEdit.range`, which is one edit or none).
- **The property test** (`LivePreviewIncrementalTests`): random notes from about 50 kinds of line (frontmatter, fences of three kinds, tables, lists, tasks, links, embeds, CRLF and LF, emoji), and 25 random edits in each (insert, delete, replace; `\n`, fences, `---`, `|`, `**`), each one's model compared with the whole parse, 15,000 in the suite and 375,000 over three other seeds when it was written; it found the unclosed-frontmatter case above in the first run. At least 60% of the edits are read in the window; the rest are whole parses. `-devVerifyParse` (Debug) does the same against the real text view after each edit, which checks what `editedRange` means in practice: no mismatch in `-devTyping`, `-devEdit`, `-devTables`, `-devCodeBlocks`, `-devMarkers` and `-devInline` (the four checks that fail in `-devInline`, the 13 in `-devTables` and the two in `-devFolds` fail the same without this change: their fixtures here are not the ones they were written for, or they are older).
- **P8, width changes** (`StyledTextCoordinator.restyleObjectsSoon`). Making the tables, pictures and properties again took about 16 ms at 55 tables (200 KB) every time the width changed. It is now not done sooner than 4 times its own cost after the last time (a note with a few objects: every frame, as before; this one: every 70 ms), and always once for the last width. Twenty widths in a row (`-devTyping`, the window made 40 points wider and narrower): 780 ms before, 360 ms after at 200 KB, which is what the same takes at 5 KB (the window's own cost). The cache of embed inputs the plan asks for is there already: `EmbedPictures` keeps sizes and decoded pictures by path and modified date; what is left per embed is the `stat` calls of `ICloudFile.availability` and the stamp, a few microseconds each.

**The numbers** (median ms, before in brackets; `-devTyping`, `-O`; the 5 KB figures are the floor of the benchmark, the same before and after):

| | 5 KB | 50 KB | 200 KB |
|---|---|---|---|
| Mac, a character in the middle | 7.7 (9.0) | 9.1 (13.1) | **9.8 (29.4)** |
| Mac, a character at the start | 6.8 (7.0) | 4.8 (11.8) | **11.0 (29.3)** |
| Mac, Return in the middle | 7.7 (8.5) | 8.4 (13.3) | **9.3 (28.4)** |
| Phone (simulator), a character in the middle | 5.1 (9.5) | 9.1 (12.8) | **10.4 (29.4)** |
| Phone (simulator), Return in the middle | 5.3 (9.6) | 12.2 (16.4) | **12.5 (35.5)** |

A key at 200 KB is under one frame on both. The styler's whole share of a key at 200 KB is now about 2 ms (the parse 0.6 ms): the rest is TextKit.

**Not done.**

- **Styling the viewport first and the rest in turns on open** (item 3, 133 ms at 200 KB: parse 18, styling 59, the rest TextKit). It would make a long note appear in about 70 ms, but it styles what is out of sight later, and what it changes then (a heading is taller than a line, a table is taller than a row) is above the viewport when the note was opened somewhere other than the top: from a search hit, a link, or a reload that keeps the caret. TextKit places the viewport from estimated heights, so the person's place would move as the turns arrive, and the fix (finish styling before any jump) is a rule that every jump would have to keep. Opening at 200 KB is one wait of 133 ms; left until it is measured to matter.
- **The parse off the main thread** on a load (`LivePreviewModel` is `Sendable`): 18 ms of the 133, and the text would show unstyled until it returned, with a load that arrives while one is parsing to be dropped. Not worth the states.
- **Skipping `blockLooks` and the line comparison** when their inputs did not change: the styler's whole share of a key is 2 ms at 200 KB, of which they are a part.

### Phase G: Scans, launch and the index (M). Done (2026-12-25), with what was left below

P10 (skip the iOS foreground scan when away under about 30 s and the root is unchanged; slow the conflict check or run it only on iCloud workspaces), P11 (the Mac loads its snapshot off main as iOS does), P14 (skip republishing an equal index; observed small values for tags, counts, thumbnails), search re-run only when results could change.

*Done when:* a foreground return on the benchmark workspace costs no scan, and a scan that changes nothing redraws nothing.

#### Phase G: done

**Done.**

- **P14** (the half that makes "a scan that changes nothing redraws nothing" true): `adopt` does not set the index when the scan's has the same content (`WorkspaceIndex.hasSameContent(as:)`: the notes, folders, tags, files, texts, links and pictures, not the time the scan took), so nothing that reads the index is drawn again; `indexChanged` (the Mac's cloud copy) and the search follow only an index that changed (`indexRevision`). A phone check fails without it.
- **P10**: the phone scans on coming forward only after a stay of 30 s or more. Not after launch (its own scan is on the way: it used to cancel and restart it), and not after the notification shade, the app switcher or a call. The settings are still read each time. The iCloud conflict check of every note runs only for a workspace that is in iCloud (`ICloudFile.isInICloud`; a local workspace has no versions from another device), and no more than every 5 minutes, not every minute: a conflict is a change to a note, which the scans ask about, so this is the safety net.
- **P11**: the Mac reads the snapshot off the main thread, as the phone does (`startFirstScan`, now one function for both, showing the snapshot through `showScanned`, where the phone used to bypass its own and the list was not made until the scan).
- **Search** is not run again after a scan that changed nothing (the same `indexRevision`).

**Not done.**

- **P14's other half**: tags, counts and thumbnails as small observed values. The views that read the whole `index` are redrawn when it changes, which is now only when something did; splitting it would touch every list for a gain I have no measurement of.
- **P11 is not timed**: a snapshot of a few thousand notes decodes in a few milliseconds here; the 100 ms is the audit's figure for 10,000.

**Checks.** 3 new unit tests (834 pass). Phone, `-devPhoneOps` (37; 5 new: a scan that finds nothing new does not touch the index, which fails without the guard; no scan on coming forward at launch or after a moment away; a scan after a longer stay), `-devNavigation` and `-devEdit`. Mac: `-devRemember` (its snapshot check now waits for the snapshot, which is read off main), `-devLaunch`, `-devSharedState`, `-devSequences` and `-devWindows` pass. `-devChanges` fails "one note changed draws its row again and the others not" (4 or 5 rows against 1 to 2) the same way on the code before this phase, on 3 of 4 runs (it passed once with 2): not caused here, and not looked into. `-devWorkflow` was not run (it needs its own fixture).

### Phase H: One voice and one set of tokens (M). Done (2026-12-25), with what was left below

1. **Copy:** a `Copy` enum in Shared for titles and empty states, one casing rule (decided: **Title Case** for alert titles, empty-state titles, menu items and buttons, as Apple's apps and the Mac are; sentence case for descriptions and body copy and for the Settings rows, which are mostly that already, so "Enable Planner" and "Day Template" become "Enable planner" and "Day template"; about 15 phone strings change), one apostrophe (curly), one contraction style, one `plural` helper (S1 to S3). A unit test that scans string literals for a straight apostrophe so it stays so.
2. **Tokens:** `Palette` fills, a `Radius` enum with one corner style, spacing constants for the repeated 24, 25, 20 and 14 (S5, S6, S12). The phone's type: decided to **keep the system text styles** (Dynamic Type and accessibility sizing come with them; the phone's editor already has its own `.phone` typography). Nothing is unified there: one comment in `Typography` says the roles are the Mac's on purpose.
3. **Components:** `FoldChevron`, `SettingsNote`, `PinButton`, `DeleteButton`, `FolderMenuAction`, the Reminders notice copy and two pickers, `TopStripFade` (S4, S7 to S10).

*Done when:* the same value is written once, and a grep for the old literals finds only the definition.

#### Phase H: done

- **Copy.** The shared empty states are views, not a `Copy` enum (`EmptyStates.swift`: `NoNotesView`, `NoNoteSelectedView`, `UnreadableNoteView`), so the title, symbol and description are written once and both apps use them; the Reminders notice's words are `RemindersAccessCopy`. Title Case for titles and menu items, sentence case for the Settings rows (the phone's `Root.plist` too). One apostrophe, the curly one, in every string literal of the apps (`CopyTests` scans the sources and fails on a straight one; `MCPTools.swift` and the debug files are left out on purpose). `Plural.count` and `Plural.form` (Core) replace the hand-written plurals, which also fixes "1 notes are not downloaded".
- **Tokens.** `DesignTokens.swift`: `Radius` (one corner style, continuous), `Palette.Fill` (faint, soft, strong, tint), `SectionCard.gap` for the bottom padding that was 24 five times, `PreviewFragment.textLeading` for the header's 25. A comment in `Typography` says the roles are the Mac's on purpose.
- **Components.** `FoldChevron`, `SettingsNote` (`.settingsNote(.secondary / .warning / .problem)`), `PinButton` and `DeleteButton`, `WorkspaceMenuAction` (the words and symbols of a folder's and note's menu, read by the SwiftUI menus and the phone's UIKit sidebar), `ReminderListPicker` and `ReminderRepeatPicker`, `TopStripFade`.
- **Left as it is.** The scrim's 0.12, a task row's shadow 0.08 and `Palette.highlight` 0.35 are single uses, not repeated fills; the 20 and 14 paddings mean different things in their places (a sheet's inset, a search row, a sidebar gap) and are not one value; the formal "cannot" and "could not" sentences are not rewritten to contractions; the fold animations stay bare `withAnimation`, which is how every other animation is written.

**Checks.** 836 unit tests pass (2 new suites: `PluralTests`, `CopyTests`). Phone `-devPhoneOps` (37) and `-devNavigation` (8); Mac `-devSequences` (29) and `-devWindows` (9).

### Phase I: Tidy (S)

Split `NoteTextView.swift`, `TasksScreen.swift`, `NoteListView.swift`, `AppShell.swift`, `PhoneLists.swift` along the lines in S15; move `Noticing`; share the two `NoteRowModel`s' common fields; share the rest of `choose(_:)` (D8); fix the stale comments; move the remaining debug hooks to `Debug*.swift`.

*Done when:* no non-parser file is over about 450 lines and no two types share a name across the targets.

#### Phase I: done

- **Split.** `NoteTextView.swift` (801) into the representable and its coordinator, `NoteUITextView.swift` and `NoteTitleTextView.swift`; `EditorTextView.swift` (717) into the representable and `EditorNSTextView.swift`; `LivePreviewStyler.swift` (599) into the styler and `LivePreviewStyler+Lines.swift` (the line, inline, embed, table and property styling); `TasksScreen.swift` (493) and `ReminderSheets.swift`; `WorkspaceCore.swift` (505) and `WorkspaceCore+Folder.swift`. `AppShell.swift` (223) and `PhoneLists.swift` (145) were already small. A few `private` members became internal where the halves share them.
- **Shared.** `Noticing` has its own file. `NoteRowContent` (the note, its thumbnail URL, its symbol) is what both apps' row models hold, built by `WorkspaceCore.rowContent(of:symbol:)`. `WorkspaceCore.choose(_:)` is the one picker handler (`open`, `accessNotGrantedMessage` are the shells' parts), and the Mac's prompt confirm label is "Rename" as the phone's.
- **Names.** Phone `NoteRowModel` and `NoteRow` are `PhoneNoteRowModel` and `PhoneNoteRow`; the Mac's `NoteEditorScreen` is `NoteEditorPane`. No top-level type is defined in both targets.
- **Comments and hooks.** The `NoteDateStyle` comment no longer says the phone adds the time. The launch scenarios, the reminder-details and planner-view hooks of the phone are in `DebugLaunch.swift`; the one-line `#if DEBUG` dispatches at call sites stay, since moving them would cost a seam in production code.
- **Behaviour changes.** The phone now opens the workspace and then says a bookmark could not be kept (as the Mac did) rather than not opening it; the Mac now shows a picker error.
- **Left over 450.** Core's parsers (`LivePreview` 813, `FormatCleanup` 675, `TextEdits` 674) are cohesive; `MCPTools` (482) is the table of tool definitions. Under 450 and left: `WorkspaceIndex`, `NoteFileSession`, `NoteListView`, `NoteTextView`.

**Checks.** 838 unit tests pass. Phone `-devPhoneOps` (37), `-devNavigation` (8), `-devEdit` (49); Mac `-devSequences` (29), `-devWindows` (9), `-devVerifyParse` typing run (no mismatch). The picker has no scenario.

### Order and risk

A first, because B and F depend on what it finds. B and C change behaviour users hit, so they come next; both are small and test-led. D is small and independent, a good one to do between. E is safe. F, the only large one, is deferred (see it). H and I are mechanical and can run alongside any phase; if F is ever done, not alongside it in the same files (`LivePreviewStyler`, the text views). **All phases are done.**

**Decisions (2026-12-25):** (1) Title Case for titles and empty states in both apps, sentence case for sentences and Settings rows (Phase H); (2) the phone keeps the system text styles (Phase H); (3) Phase F was deferred and then done (2026-12-25): the incremental parse and the throttled objects, not the styling of the viewport first.
