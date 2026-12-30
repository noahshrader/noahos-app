# NoahOS audit and cleanup plan

A review of the whole app (Mac, iPhone, and the Core and Shared code both compile), done with the goal of Apple Notes quality: **every action shows its result at once, and the work behind it follows.** This document has the findings and a phased plan. Phases 0, 1, 2, 3 and 4 are done (see them below); nothing else in it has been changed yet. The MCP work is outside it.

How sure each claim is: findings marked **(checked)** were confirmed by reading the code a second time; the rest come from a full read by two reviewers (one on responsiveness, one on dead code and duplication) and are as good as that read. Anything about how slow something is, is an estimate from reading the code; **Phase 0 measures it before anything is built on it.**

---

## 1. Verdict

The foundations are sound. The Core package is pure and tested (623 tests), the index and file-safety layers (`NoteFileSession`, `NoteWriter`, `TextMerge`) are careful, thumbnails and the conflict check are off the main thread, and there is almost no literally dead code. The folder move (`pendingFolderMove`) already shows the right pattern.

There are two real problems, and they explain most of what you feel:

1. **Every action waits for a full walk of the workspace.** Nothing is patched in memory. An action does its file work, then scans every file in the workspace, then replaces the whole index, then rebuilds everything derived from it. Rename does this twice. That is the stutter on rename and delete.
2. **The two apps are two copies of one design.** `WorkspaceStore` (Mac) and `PhoneWorkspace` (iPhone) repeat the same operation, scan and selection plumbing, and the copies have drifted: the iPhone copy has bugs the Mac copy does not, and the reverse.

Everything else (list rebuild cost, launch reads, over-broad observation, duplicated helpers) is real but smaller.

---

## 2. Why rename and delete are slow

### Mac rename (`WorkspaceStore+Operations.swift`, `relocatingNote`) **(checked)**

1. `saveOpenEditors()`: writes each open editor to disk, one at a time.
2. `refreshIndex()`: **full workspace scan #1**, forced even though the index is already fresh. It exists so the link rewriter sees current backlinks.
3. Off the main thread: the coordinated file move, then a coordinated read and write of every note that links to this one.
4. `refreshIndex()`: **full workspace scan #2**.
5. Only now: the pin is moved, windows follow, the note is selected under its new name.

The old title stays in the list, the editor header and the window for all of that. Worse, when scan #2 lands, `show()` finds the open note's id gone and **closes the editor**; the code then reopens it as a brand new editor that reloads from disk behind a spinner. Caret, scroll position and undo history are lost, which is the visible "stutter".

### Mac trash **(checked)**

Save, move to the Trash on disk, then a full scan, and only then does the row leave the list and the note close. No neighbouring note is selected afterwards (Apple Notes selects one), so you land on an empty pane. Typing in the note while it waits makes it dirty again; when it finally closes it is written back against a path that no longer exists.

### The same shape everywhere

| Action | What the user waits for before seeing the result |
|---|---|
| New note, new folder, today's note | file create, then a full scan |
| Move a note | same as rename: two scans plus link rewrites |
| iPhone delete, rename, move | same, and a second coordinated state-file write |
| iPhone pin, sort, fold | a coordinated read-modify-write of `.noahos/state.json` (slow on iCloud); the Mac applies these at once |
| Open the workspace (Mac) | a **blocking** coordinated read of `state.json` and the cached snapshot, on the main thread |

---

## 3. Findings

Rank: **H** changes what you feel or can lose data; **M** performance or reliability you would notice on a large workspace; **L** cleanliness.

### 3.1 Responsiveness and architecture

| # | Rank | Finding |
|---|---|---|
| R1 | H | **No optimistic updates for notes.** Create, rename, move and trash all wait for scans (section 2). Only folder moves are optimistic, and only on the Mac. |
| R2 | H | **Every autosave causes a full workspace walk.** Autosave (1.5 s) writes the file, the file watcher fires, `reload()` runs a full scan that stats every file and recomputes backlinks, path keys and folded titles for every note, then replaces `index` and rebuilds the list. The watcher reports no paths, so the app cannot tell its own save from someone else's. The iPhone has the same loop. |
| R3 | H | **The scan result waits on a settings read.** `startReindex` awaits a coordinated read of `state.json` before it shows the scan, so a slow iCloud read delays every action in section 2. |
| R4 | H | **Opening a workspace blocks the main thread** on `WorkspaceStateFile.load` (a coordinated read that can take seconds on iCloud), `flushState()`, and decoding the whole snapshot. The iPhone already shows a cached settings copy first; the Mac never uses it. |
| R5 | M | **A note opens behind a spinner every time**, although the index already holds its text in memory. The editor reads from disk first. Seeding it from the index and checking the file lazily would make switching notes instant. |
| R6 | M | **Switching folders does the list work twice** (`expandAncestors` rebuilds the list, then the selection change rebuilds it again) and writes the last place to UserDefaults on every arrow-key move. |
| R7 | M | **`refreshList()` runs on the main thread for state changes that cannot affect the list** (expanding a folder, folding a heading, Granola or Goals settings). It filters and sorts the whole workspace each time. |
| R8 | M | **Per-note date bucketing and title sorting are slow on large workspaces** (`DateBuckets` builds a calendar and a format style for each note; title sort uses `localizedStandardCompare`). Estimated, not measured. |
| R9 | M | **One observable `index` and one `state` per app.** Assigning either re-evaluates every view that reads any part of it (list, rows, sidebar, editor `.task`), whether or not the part they read changed. The iPhone assigns `state` unconditionally on every scan. |
| R10 | M | **Derived data is recomputed on every access:** `folderTree` (re-sorts each level; `childFolders` builds the whole tree to read one level, several times per list body), the planner rows, `noteCount`, `goalsContent`, `feedTopics`, `timelineSource`, each row's thumbnail lookup, and the iPhone's `FolderNotes` (a full filter, sort and bucket inside `body`). |
| R11 | M | **Main-thread file reads:** the daily-note template read, a `fileExists` in `ensureDailyNote`, and the iPhone's snapshot load in `open()`. |
| R12 | L | `DiskState.hash` builds its hex string with `String(format:)` per byte; it runs on every read and save. |
| R13 | L | The snapshot is rewritten in full whenever any note's modified date changes (every autosave of the open note). |
| R14 | L | Row context menus may build a destination tree per row (unconfirmed). |

### 3.2 Correctness and races

| # | Rank | Finding |
|---|---|---|
| C1 | H | **iPhone `refreshIndex` is broken under concurrency** **(checked)**. It calls `rescan()` then awaits the task that was current; if the watcher or a foreground scan starts another, the first is cancelled and `refreshIndex` returns *before* the index has the change. The result: a created note that never opens, a renamed note that shows "No note selected", and the queued selection rewrites never running. The Mac loops until the final scan; the iPhone must too. |
| C2 | H | **Moving a note always closes it**, on both apps. The code that is meant to keep it open "where it is still in the list" can never run, because the scan clears the selection first. Rename escapes only through a special case. |
| C3 | H | **iPhone settings writes race the scan** **(checked in part)**. `rescan` sets `state` from disk unconditionally; a pin written after the scan started is overwritten until the next scan. Concurrent writes assign in completion order, so an older result can win. The Mac guards this with `stateVersion` and a serial `WorkspaceStateWriter`. |
| C4 | M | **Edits typed during a pending rename, move or trash** sit in an editor that is later closed against a path that no longer exists, which can resurrect the note or save a copy. There is no per-note record of an operation in flight, so the same note can also be renamed or trashed twice. |
| C5 | M | **Pins and folds are fixed up after the scan**, so for a frame a pin points at a path that is not in the index and the pinned note drops out of the Pinned section. |
| C6 | M | **A scan landing mid-operation clears the selection** (notes are selected by path, which changes). The Mac only suppresses watcher scans for folder moves, not notes. The iPhone's `leaveWhatIsGone` can kick you out of a folder a scan transiently shows as missing. |
| C7 | L | After a trash, no next note is selected (Mac). |

### 3.3 Duplication to centralize

| # | Rank | What | Where |
|---|---|---|---|
| D1 | H | **File-operation plumbing** (`Outcome`, `perform` and its overloads, `relocateNote`, `relocate`, rename and move selection rules, `endFolderMove`, the "settings could not be moved" notice built three times) | `WorkspaceStore+Operations.swift` and `PhoneWorkspace+Operations.swift` |
| D2 | H | **Scan and refresh plumbing:** `refreshIndex`, the `beforeNextShow` queue, `checkConflictsIfDue`, search debounce and state, `refreshList`, snapshot flags | `WorkspaceStore.swift` and `PhoneWorkspace.swift` |
| D3 | H | **The two text-view coordinators** repeat whole methods: edit observation, the paragraph and layout-fragment delegates, stale-model tracking, `columnWidthChanged` and the deferred restyle, the load sequence, the cell wiring, backspace-into-title | `EditorTextView.swift` and `NoteTextView.swift` |
| D4 | H | **The two table-cell editors** share open, close (with the undo-registration dance), `go`, `addRow`, `change`, and the tab walk; some bodies are identical apart from a type name. Both targets have a class named `TableCellEditing` | `TableCellEditor.swift` and `NoahOSiOS/TableCellEditing.swift` |
| D5 | M | **The note context menu is defined twice.** The iPhone's `NoteMenuItems` says it is "one definition"; the Mac hand-builds the same items. Pin and unpin labels are in two more places | `NoteListView.swift`, `NoteMenuItems.swift`, `NoteRowSwipeActions.swift` |
| D6 | M | **Sidebar title and symbol** are switched over `SidebarItem` three times; the Mac version bypasses `FolderPath.name`. `SidebarItem.folderPath` and `sortKey` are identical, and `currentFolder` re-implements `folderPath` | `WorkspaceStore.swift`, `NoteListScreen.swift`, `NoteListing.swift` |
| D7 | M | The inbox and planner split of the folder tree (`separatingInbox` then `separatingFolder`) is done in the sidebar and again in `tabFolders` | `SidebarView.swift`, `PhoneWorkspace.swift` |
| D8 | M | **Workspace open and restore** (bookmark, stale refresh, security scope, reset-on-open) is duplicated, with different bookmark keys | `WorkspaceStore.swift`, `PhoneWorkspace.swift` |
| D9 | M | **Open a note and follow a link** are duplicated | both stores |
| D10 | M | **Note title from a URL or id is derived about eight ways; the `.md` suffix is stripped or added by hand in more than eight places;** raw `NSString` path code bypasses `FolderPath`, which says it is "the one place" | `NoteDetailView`, `NoteWindow`, `FormatCleanup`, `NoteFileSession`, `NoteWriter`, `WorkspaceIndex`, `WikiLinks`, `WorkspaceOperations`, `NoteRenamer`, `GranolaMeetingFiles`, `EmbedLook`, `Embeds`, `WorkspaceStore(+Operations)` |
| D11 | L | `yyyy-MM-dd` is produced or parsed five ways (two `String(format:)`, two `DateFormatter`s) | `WorkspaceState`, `Reminders`, `NoteProperties`, `GoalsText` |
| D12 | L | `feedTopics`, `goalsContent`, `isPinned`, `togglePin` are declared identically in both stores | both stores |
| D13 | L | Fifteen hand-written `Task.detached(priority: .userInitiated)` in `NoteFileSession`, and four hand-rolled debounce tasks with different delays | `NoteFileSession`, `WorkspaceStore`, `PhoneWorkspace`, `TasksModel`, `TimelinePage` |
| D14 | L | The Reminders views repeat copy and logic on each platform (`DraftRow`, access notices, `ReminderSheet` and `TaskDetailsForm`); only copy and logic are worth sharing, the layouts legitimately differ | `Tasks/`, `TasksScreen.swift`, `RightSidebarView.swift` |

### 3.4 Inconsistencies to reconcile

| # | Finding | Decision needed? |
|---|---|---|
| I1 | A failed file operation sets `errorMessage` on the Mac and `notice` on the iPhone, with different punctuation in one place | No: pick one |
| I2 | Sidebar expansion is stored in `state.json` (synced) on the Mac and per device in UserDefaults on the iPhone, although the `state.json` field's comment says it is for "another device" | **Yes** |
| I3 | The Mac remembers the last place (`LastPlace`); the iPhone deliberately does not | **Yes** |
| I4 | Two persistence models write the same `.noahos/state.json`: an in-memory state with a serial writer (Mac) and a read-modify-write per action (iPhone), plus a third entry point used by the Mac scan | No: converge on one |
| I5 | A note row's date reads "Dec 21, 2026" on the Mac and "Dec 21, 2026 at 3:04 PM" on the iPhone; the properties box and Timeline each build their own style | **Yes** (may be intended) |
| I6 | iPhone debug launch handling sits in production `PhoneWorkspace`; the Mac keeps its equivalent in `Debug*.swift` | No |
| I7 | `delete` and `deleteFolder` (iPhone) versus `trash` and `trashFolder` (Mac) name the same action | No: pick one |

### 3.5 Prune list (checked)

Small deletions, each verified to have no caller:

- `WorkspaceStore.selectedNote` **(checked)**, `CalendarDay.days(since:in:)` **(checked)**.
- `ResolvedEmbed` is used only by one test (it reads `.id`); remove it and change the test.
- The never-read `plannerFolderPath` and `journalFolderPath` fields in `GoalsDashboard.Sources`.
- Debug-only helpers in production files: `PropertyEditor.isChoosingDate`, `FakeReminders.changeExternally` (move under `#if DEBUG`).
- Unused parameters on `developmentPlan(in:on:calendar:)`.
- **Possible, needs your call:** migration code for things that may be done: the old read-only bookmark key (Mac), `Scratchpad.inPlanner` (the move out of the planner folder, once your workspace has been through it), and the tolerated legacy `folder` key in `WorkspaceState`.

---

## 4. Target architecture

Five rules. Every phase below applies one of them.

1. **Optimistic first.** A user action changes the in-memory model and the screen in the same turn, then does the disk work in the background, then reconciles. Failure rolls back with a notice. This is what the folder move already does, applied to notes, pins, sorts and folds on both apps.
2. **A scan is for what the app did not do itself.** After its own writes the app patches the index from the write's result. Full scans are for launch, returning to the foreground, and directory-level or external changes. The file watcher reports paths, so one changed file costs one file.
3. **One workspace core, two thin shells.** The operation, scan, selection, search, state and notice logic lives once (in Core, `@MainActor`, tested without a UI); `WorkspaceStore` and `PhoneWorkspace` hold only what is genuinely platform-specific (windows, tabs, security scope).
4. **Stable identity while something is in flight.** An open note keeps its identity through a rename or move: the editor's path and the selection are rewritten in place, and a per-note "pending operation" record stops a second rename, a trash, or typing from racing the first.
5. **Observe small pieces and derive once.** Lists, folder trees and counts are computed once per change of their inputs, off the main thread where they scale with the workspace, and rows take a small value, so one changed note redraws one row.

---

## 5. Phased plan

Each phase ends with the app working and shippable, tests green, and both apps installed. Phases 1 to 3 are what change how the app feels; 4 to 7 make it hold up and stay clean. Sizes are rough (S about a day, M a few days, L a week or more), for one person working with Claude.

### Phase 0 — Measure and fence (S)

Do not optimize blind, and do not refactor without a net.

- **A benchmark workspace:** a generated workspace of about 2,000 notes with links, images, folders and pins, and a debug scenario (like the existing `-devEdit` and `-devTables`) that times rename, trash, new note, folder switch, note switch and launch, and prints the milliseconds. Record today's numbers in this file.
- **A signpost around each action** (os_signpost), so Instruments shows where the time goes on a real workspace.
- **Scenario tests for the sequences the plan will change:** rename keeps the editor open with caret and undo; trash selects the neighbour; move keeps a note open where it stays listed; a scan racing an operation leaves the selection alone; a pin written during a scan survives it. These fail today for C1, C2, C3 and C7, which is the point.
- **Fix the two bugs that need no redesign** and can ship at once: the iPhone `refreshIndex` (follow the latest scan, as the Mac does) and the dead note-move selection rule.
- **Do the prune list** (3.5) except the migrations.

*Done when:* the numbers exist, the failing scenarios exist, and the two bugs are fixed.

#### Phase 0: done (2026-12-21)

**The numbers (today).** Mac, Debug build with `SWIFT_OPTIMIZATION_LEVEL=-O`, a generated workspace of 2,000 notes in 20 folders on the local disk (`-devBench`, three runs; each figure is the median of three actions). A real workspace in iCloud Drive is slower, because every read and write is coordinated; these are the floor.

| What the person waits for | Median | Worst | Main thread stalled up to |
|---|---|---|---|
| Open the workspace cold (no snapshot): the call returns | 3 ms | | the call blocks that long |
| …and the notes are shown | 337 to 348 ms | | |
| Open the workspace with a snapshot: the call returns and the notes are shown | 18 to 27 ms | | the call blocks that long |
| …and the scan has finished | 294 to 311 ms | | |
| Switch folder, until its list shows | 4 ms | 5 ms | 0 ms |
| Switch note, until its text is shown | 33 to 49 ms | 111 to 121 ms | 13 ms |
| New note, until it is open | 154 to 170 ms | 183 ms | 18 ms |
| Rename, until it shows under its new name | 350 to 395 ms | 429 to 475 ms | 28 ms |
| Trash, until it has left the list | 202 to 230 ms | 280 ms | 26 ms |
| Move to another folder, until the index has it there | 461 to 533 ms | 561 ms | 48 ms |

What they say. The target of one frame (16 ms) is missed by 10 to 30 times on every action that touches a file; **the wait is the problem, not a frozen main thread** (it never stalls for more than 50 ms in these runs), so Phase 1's patching is what moves these, and no cheaper fix will. Folder switch is already fast. Note switch is mostly reading the file (the index holds the text: R5). A cold scan of 2,000 notes takes about 350 ms; a re-scan, which reuses the notes that did not change, is shorter (about 150 ms, inferred from these figures, not measured on its own), and rename and move wait for two of them. Opening with a snapshot shows the notes at once, so launch is not the problem on the Mac; its call blocks the main thread for 18 to 27 ms here, and on an iCloud workspace that is the coordinated read of `state.json` (R4), which this workspace cannot show.

**How to run them again.** `xcodebuild -scheme NoahOS -configuration Debug SWIFT_OPTIMIZATION_LEVEL=-O build`, then run the binary with `-devWorkspace <folder in the app's container> -devBench` (the folder is made if it is empty or not there; `BenchWorkspace` makes the same workspace every time). It prints `BENCH` lines.

**Signposts.** `Signposts` (Shared) puts an interval around each of these, in Points of Interest: `index.scan`, `workspace.open`, `folder.switch`, `note.switch`, `note.create`, `note.relocate` (a rename or a move, with which one), `note.trash`. Record a real workspace in Instruments to see where the time goes there.

**The scenarios.** `-devSequences` (Mac) and `-devPhoneOps` (iPhone, in the simulator) drive the sequences through the real stores. What the plan says fails today shows as `OPEN [finding]` and does not fail the run; when a phase makes one pass, the run fails until it is turned into a `check`, so a phase is finished when none is left OPEN for it.

| Finding | Scenario | State |
|---|---|---|
| C2 | A rename keeps the same editor, caret and undo | OPEN (Mac) |
| C2 | A move that stays in the list keeps the same editor | OPEN (Mac) |
| C6 | The selection is never empty while a rename and a scan land | OPEN (Mac) |
| C7 | A trash selects the neighbouring note | OPEN (Mac) |
| C3 | A pin made during a scan is not undone by it | OPEN (iPhone); the Mac passes, as the plan said |
| C1 | `refreshIndex` waits for the change, though a newer scan replaced its scan | fixed: a check (failed before) |
| C2 | A move that stays in the list keeps the note open | fixed: a check (failed before, on both) |

**The two bugs.** The iPhone `refreshIndex` now waits until the scan it started is the latest one, as the Mac does. The move rule (a note that stays in the list stays open) read `noteSelection == id` after a scan had already cleared it; it now asks at the time of the move (`wasOpen`), on both. Each was run against the old code first and the scenario failed.

**The prune list (3.5)** is done except the migrations: `WorkspaceStore.selectedNote`, `CalendarDay.days(since:in:)`, `ResolvedEmbed` (its test now checks the two embeds' kinds), the two unread `Sources` fields, `PropertyEditor.isChoosingDate` under `#if DEBUG` (`FakeReminders` was already debug-only), and the two unused parameters of `developmentPlan`. The three migrations are still waiting for your call.

### Phase 1 — Instant notes (L). The main thing

Applies rules 1 and 4.

1. **Index patching in Core.** Add pure, tested operations on `WorkspaceIndex`: `renaming`, `moving`, `trashing`, `creating`. Each returns a new index with every derived map updated (`notesByID`, path keys, names, folded titles, backlinks, links), so no scan is needed to show the result. Unit-test each against a full scan of the same workspace: the patched index must equal the scanned one.
2. **A pending-operation record per note** (`pendingOps[id]`). While one is in flight the editor is read-only or queues typing, a second operation on the note is refused, and pins and folds are rewritten *with* the index in the same step (C5).
3. **Stable editor identity.** On rename or move the open editor keeps its text, caret, scroll and undo history; only its path changes. The scan that follows confirms the change and drops the pending record instead of closing the editor (C2, C6).
4. **Rename, move and trash become:** validate the name; patch the index, selection, windows and pins at once; do the file move and link rewrites in the background (no scan before it; the in-memory index already has what the rewriter needs); reconcile; on failure roll back and say why. Trash selects the neighbouring note and closes the editor without saving (C7).
5. **Create** inserts the record and opens it at once. **Link rewrites** stay in the background, one coordinated pass per backlinking note, and report once.
6. Mac first, behind the shared core (Phase 3 completes iPhone parity; start by writing the logic where both can use it, so it is not written twice).

*Done when:* in the benchmark workspace, rename, trash, move and create show their result in one frame (under 16 ms), the editor keeps its caret and undo through a rename, and the Phase 0 scenarios pass.

#### Phase 1: done (2026-12-21)

**The numbers (after).** The same benchmark, workspace and build as Phase 0, two runs. One correction first: Phase 0's rename, trash and move figures started their clock before the benchmark opened the note it then renamed, trashed or moved, so each included a note switch (about 50 ms). The benchmark now opens the note first and times only the action, so the "before" figures for those three are about 50 ms lower than the table above says (about 300 to 345, 150 to 180 and 410 to 480 ms); the conclusion is the same.

| What the person waits for | Before (Phase 0) | After | Worst after |
|---|---|---|---|
| New note, until it is open | 154 to 170 ms | 12 to 13 ms | 17 ms |
| Rename, until it shows under its new name | 350 to 395 ms | 7 to 8 ms | 11 ms |
| Trash, until it has left the list | 202 to 230 ms | 7 ms | 13 ms |
| Move to another folder, until the index has it there | 461 to 533 ms | 10 to 12 ms | 15 ms |

The medians are all under a frame; one run in six of a new note was over (17 ms). The file work and the confirming scan now happen after the result is shown, and no longer before it.

**What was built.**

1. *Index patching* (`WorkspaceIndexPatching.swift`, Core): `moving`, `removing`, `adding`, pure, each tested against a real operation followed by a scan of the same workspace (rename, move, name collisions and the path links they cause, case-only renames, a link that was missing and is found, the shallowest of two notes of a name, one of two trashed, names written in another form of the same letters). The backlinks are not made again from every link: only the notes whose links could resolve differently (a note of the name they end in came, went or moved, or the note that holds them did) are resolved again; the rest of the lists are carried over. That, and a fast path in `PathKey.normalize` for plain ASCII (also used by the scan), is what took the patch from 35 ms to 3.
2. *One record per operation* (`NoteOperations`, `WorkspaceStore+NoteOperations.swift`): a second operation on a note that has one is refused with a notice, the file work of operations is done in the order they were asked for, a scan that lands while one is on the way is not shown (the workspace is scanned once when they are done, to confirm), and a folder is not moved meanwhile. Pins and folds follow in the same step as the index (`WorkspaceStore.show(patched:settings:)`).
3. *Stable editor identity*: `NoteEditor.noteID` is mutable, and `beginMove`/`finishMove` retarget the same editor. While the file moves `NoteFileSession` holds: edits stay in the buffer, and are saved at the new place once it is there (and, for a note that is closed meanwhile, as `leftEdits`). Views are keyed by the editor, not the id, so a rename keeps text, caret, scroll and undo. Windows follow in the same way.
4. *Rename, move, trash, create* are as step 4 and 5 describe. A refused operation is put back (same editor, same name, the note in the list) and said, for all four, and scenarios make the disk refuse each (a read-only folder). Trash selects the neighbouring note; the note's edits are saved before it goes, so Put Back brings them.
5. Written in Core where it could be shared (`NoteListing.neighbour`, `WorkspaceOperations.renamedID/movedID/availableNoteID/create(noteWithID:)`, the session hold), so the iPhone can use it in Phase 3 / 5.

**The scenarios.** The four Mac checks that were OPEN (C2 twice, C6, C7) are checks, and pass; new ones cover a refused rename, trash and new note, and three operations asked for in a row. `-devWindows` and `-devSequences` pass; `-devPhoneOps` is as it was (C3 stays OPEN: it is the iPhone's, for Phase 3). 686 tests pass.

**Two things found.** `-devWindows` moved a folder into one that did not exist (refused, and so the scenario failed before this phase too); it now makes the folder. `-devWorkflow`'s heading-link check fails (the caret lands at 9, after the `## `, not at 6) on the code before this phase as well; not changed here.

**Left for later.** The iPhone still scans before and after. A folder operation asked for while a note's file work is on its way is refused without a word (the work takes tens of milliseconds); Phase 2 makes folder operations optimistic too, and should queue them instead.

### Phase 2 — Stop scanning after your own writes (M)

Applies rule 2.

1. **Patch after save.** The editor's save result (modified date, size, hash) updates that one record, along with its tags, links and text, without a scan. The file watcher ignores events for files the app wrote moments ago.
2. **Path-scoped watching.** The file watcher passes changed paths; a changed file is re-read alone. A full scan is kept for launch, returning to the foreground, and directory-level events.
3. **Decouple the scan from the settings read** (R3): apply settings when they arrive, never wait for them to show a scan.
4. **Make the snapshot incremental** (R13), or write it only on a quiet timer, so autosave does not rewrite the whole file.

*Done when:* typing in a note for a minute causes no full scans (the signposts show it), and a file changed by another device appears within the same second as before.

#### Phase 2: done (2026-12-21)

**The numbers.** `-devChanges` (a 240-note workspace, through the real store and editor): typing in a note for 5.6 seconds, and the 2.5 seconds after, started **0** scans of the workspace; with every watcher report meaning a scan, as before, it started **2** (one every four seconds or so, as the watcher batches saves; a minute of typing is about fifteen scans of a workspace that took 300 to 400 ms each to read at 2,000 notes). A note changed, made or removed by another device shows within the watcher's one second as before, and so does a pin made on the phone, with no scan.

**What was built.**

1. *The watcher says what changed* (`WorkspaceChanges`, Core; both watchers use it): the notes whose own files changed, the settings file, or "scan". One tested policy: a `.md` file is read alone, `.noahos/state.json` is the settings, and a folder, an attachment, an iCloud stub, an event the system dropped, or more than 20 notes at once is a scan. It is also where the "full scan for launch and directory-level events" of the plan is decided.
2. *A note is read alone* (`WorkspaceIndexer.readNote`, sharing the scan's reading of a file through `FileFacts`, and `WorkspaceIndex.replacing`/`reconciling`): the file is stat-ed first and read only if it differs from what the index holds, and the result is patched in with the Phase 1 patches (so a note made or removed elsewhere is `adding`/`removing`, no scan). Tested against a scan of the same workspace, for a note changed, made, removed and held in iCloud.
3. *Patch after save*: a save calls the same reading at once (`NoteFileSession.didSave`), so the lists have what was written before the watcher's report of it, and that report finds nothing new (same size, same date) and shows nothing. There is one path, not a second one for saves.
4. *Settings are decoupled* (R3): a scan no longer waits for the settings read. `refreshSettings()` reads them on its own and takes them up when they arrive (the same checks as before for what is changed here and not yet written), and is asked for by a scan, by the settings file's own change, and when the app comes to the front.
5. *The snapshot is written on a quiet timer* (`SnapshotKeeper`, R13): five seconds after the index last changed, or at once on leaving the app; not at all if it is what was written or shown from the snapshot.

**The scenario.** `-devChanges` passes, and fails (three checks) with the old behaviour put back. The earlier scenarios, the windows scenario and the phone scenario pass; 702 tests.

**Left for later.** The iPhone still scans for every note change (it only ignores a settings-only report); Phase 5 gives it the same reading. File presentation (the phone's watcher) says the folder itself changed along with the file, so on the phone every report is a scan until it is looked at with a device; FSEvents (the Mac) does not.

### Phase 3 — Fast open and fast switching (M)

1. **Launch off the main thread (R4).** The Mac shows the cached settings and snapshot first (as the iPhone already does) and adopts `state.json` asynchronously, with the existing `stateVersion` guard. Move the daily template read, `fileExists`, and the iPhone snapshot load off the main thread (R11).
2. **Open a note from the index (R5).** Seed the editor from `index.texts` and verify against the file in the background (the scan already holds the hash). Switching notes becomes immediate; a changed file still merges safely through the existing `NoteFileSession` rules.
3. **One batch for a selection change (R6):** a single `go(to:)` that updates the folder, expansion, list and last place once, with the last-place write debounced.
4. **Cheap hash (R12).**

*Done when:* the Mac window is usable before `state.json` is read; a note shows its text on the first frame on a workspace the app has already scanned.

#### Phase 3: done (2026-12-21)

**The numbers** (`-devBench`, 2,000 notes, optimised build, the note's text counted as shown when the text view holds it). Switching note: **54 ms before, 38 ms now** until the text view shows the note; the editor itself has the text **1 ms** after the selection (it was 48 to 61 ms until the read finished and it was told), and the main thread is not stalled in either (the rest of the 38 ms is SwiftUI making the view over the next frames). New note, rename, trash and move are as in Phase 1 (10 to 14 ms). The Mac's window no longer waits for `state.json`: it shows the copy of the settings the last scan kept at once and the file is read behind it; on this workspace the read is too quick to see (opening with a snapshot returns in 8 to 28 ms), on an iCloud workspace it is the seconds the plan counted.

**What was built.**

1. *The settings load behind the window* (R4, `WorkspaceStore.loadState`): the Mac shows `WorkspaceSnapshot.loadSettings` (kept by `SnapshotKeeper` with the notes, on the same quiet timer) and reads `state.json` in the background. Nothing is written until it has been read; a change made before then (`updateState` keeps it) is made again over what the file holds, and saved with it; a file that is read and has no such change is not written back; one that cannot be read is not replaced, as before. A workspace opened again meanwhile ignores a late read of the first.
2. *A note opens from the index* (R5, `NoteFileSession.load(seededWith:)`): `makeEditor` gives the editor the text the lists hold, so it is `.ready` with text in the same turn as the selection. The file is read behind it, and the result is the existing rules: the same bytes change nothing (and the view is not told to show the text again, so the caret and undo are not touched), a file that is not what was shown replaces it when nothing was typed, and is merged by the usual rules when something was. Text that cannot be edited as it is (CR, NUL, not UTF-8) and notes being made are not seeded.
3. *Off the main thread* (R11): the daily note's `fileExists` and its template read (`DailyNote.template`), and the iPhone's snapshot load (the first scan follows it, so it still starts from the snapshot and reads only what changed).
4. *One batch for a selection change* (R6): the sidebar's expansion and the list are one refresh, not two; the last place is written a second after the person stops (and at once on leaving the app, the workspace, or reopening it, only if one is pending).
5. *Cheap hash* (R12): `DiskState` builds its hex from the digest's bytes with a lookup, not `String(format:)` per byte.

**The scenario.** `-devLaunch` (240 notes) checks the settings shown first and replaced by the file, a pin made before it arrives made again over it and saved, nothing written back when there was none, a note shown with its text at once with the read changing nothing, and a note whose file is newer than the lists showing the old text and then the new; it fails (two checks) with seeding turned off. `-devBench` now waits for the text view, since "ready" is immediate. The other scenarios pass (`-devWorkflow`'s heading-link check is still the one that failed before this phase); 709 tests.

**Left for later.** The iPhone opens a note by reading it (Phase 5 gives it the same seeding, with the shared state writer). The first frame of the text view is still SwiftUI's: making it faster is a question for the list and view work in Phase 4.

### Phase 4 — Lists that scale (M)

Applies rule 5.

1. **A small `ListInputs` key** (index generation, pins, the sort for the place, planner and inbox settings, selection). `refreshList()` runs only when it changes (R7), and the grouping and sorting run off the main thread with a generation token so a stale result is dropped.
2. **Fix `DateBuckets`** to compute the boundaries once per refresh and walk the sorted list with a cursor (R8); precompute a collation key per note for title sort.
3. **Cache `folderTree`, `childFolders`, the planner rows, `noteCount`, `goalsContent`, `feedTopics`, `timelineSource`** by their inputs (R10), on both apps. The iPhone's `FolderNotes` stops grouping inside `body`.
4. **Split observation (R9).** Separate observable pieces for the notes, the folder and tag structure, and settings; do not assign `index` or `state` when nothing changed; give rows a value model (title, date, thumbnail path computed once in the scan) so one changed note redraws one row.

*Done when:* on the benchmark workspace a folder switch and a sort change are under one frame budget of main-thread work, and a scan that changes one note redraws one row.

#### Phase 4: done (2026-12-21)

**The numbers** (`-devBench`, 2,000 notes, optimised build, medians of the main-thread work of each action, which is what the benchmark can see; a first, cold run of an action is a few milliseconds slower).

| Action | Before | After |
|---|---|---|
| Switch to a list of every note | 12 ms | 3 ms |
| Change the sort, by title | 24 ms | 9 ms |
| Change the sort, by date | 11 ms | 9 ms |
| Open or close a folder in the sidebar (the list does not change) | 14 ms | 2 ms |
| Pin a note | 13 ms | 10 ms |
| Switch folder (120 notes) | 3 ms | 2 to 3 ms |

Every one is under a frame. In a real window (`-devChanges`), **one note changed by another device draws 2 of the 22 rows of its list again** (12 with the rows as they were), and a scan that finds nothing new draws none.

**What was built.**

1. *A list is made from its inputs* (R7, `NoteListing.Inputs`, `NoteListCache`; Core, both apps): the place, its notes without the planner's rows, the sort, which notes are pinned and the day are everything a list is made of, and the list is made from nothing else, so a setting that is not among them cannot be forgotten. A list is made again only when they differ from the ones it was last made from, and set only if it came out different, so a folder opened in the sidebar, a heading folded or a Granola setting no longer sorts the workspace. The iPhone's screens ask the cache on each draw and no longer group inside `body` (R10); it keeps one list for each place shown.
2. *Cheaper sorting* (R8): `DateBuckets` works the day boundaries out once for a list and finds a note's month from the one the last note was in, not from the calendar each time (tested against the old per-note rule across daylight-saving changes in four time zones; it also names months in the calendar it was given, which the old one ignored). A title sort ranks the titles once in natural order (`TitleOrder`, the same system comparison) and keeps the ranks while the titles are the same, so a pin, a note saved or a sort run the other way compares numbers. Pins are looked up once per note, not twice.
3. *Rows are values* (R9, `NoteRowModel`, both apps): a row is given the title, date, folder, thumbnail and type scale it shows (and on the phone whether it is pinned), reads nothing from the store, and is drawn again only when those change.

**The scenarios.** `-devChanges` checks that a folder opened in the sidebar makes no list, that a pin does, that a scan of an unchanged workspace makes none and draws no row, and that one changed note draws one or two rows; it fails (twice) with a row that reads the store. `-devBench` has the new list actions. 717 tests; the other scenarios pass.

**Measured and not done.**

- *Caching `folderTree`, `childFolders`, the planner rows, `goalsContent`, `feedTopics`, `timelineSource` and `noteCount`* (R10): all seven together cost under 1 ms on the benchmark workspace (twenty folders), so a cache would add a way to be stale for nothing.
- *Making the lists off the main thread with a generation token:* with the work above a list of 2,000 notes is a few milliseconds, under a frame; and a list that arrives later would make every flow that reads `noteGroups` straight after a change (trash selecting the next note, a new note being selected) wait for it, which is what Phase 1 took out.
- *Splitting `index` and `state` into separate observable objects* (rest of R9): rows no longer read them, which is what made one change redraw every row; the screens that remain read them whole, and splitting them is a change to every view for a saving that is not measured. The iPhone no longer sets `state` when a scan or a write finds it unchanged.

**Left for later.** The first draw of a note's text view after a selection is still SwiftUI's (about 38 ms in the benchmark with no main-thread stall); a list of more than a few thousand notes would want the grouping off the main thread, and the plan to do it is above.

### Phase 5 — The iPhone catches up (M)

1. **Pin, sort and fold are optimistic** (change the model, write in the background), as the Mac and the existing `toggleProgressSection` already do.
2. **One serial state writer for both apps** (I4, C3). The iPhone uses the Mac's `WorkspaceStateWriter` and `stateVersion` guard, so writes cannot reorder and a scan cannot overwrite a newer pin.
3. **iPhone delete, rename, move and folder operations** use the Phase 1 core, so they are instant too. Folder move and rename get the same pending-state treatment on the iPhone that the Mac has.

*Done when:* the iPhone matches the Mac's timings in the benchmark, and the C1 to C3 scenarios pass on the iPhone.

#### Phase 5: done (2026-12-21)

**The numbers** (`-devPhoneOps`, 2,000 notes, a Debug build in the simulator, so they compare the phone with itself and not with the Mac's optimised figures: the time from the action until the screen shows its result).

| Action | Before | After |
|---|---|---|
| Rename a note | 504 ms | 38 ms |
| Move a note | 426 ms | 19 ms |
| Make a new note | 210 ms | 30 ms |
| Delete a note | a scan (the simulator has no Trash, so it could not be timed) | 10 ms |
| Pin a note | 40 ms | 0.6 ms |
| Sort a folder | 13 ms | 1.4 ms |
| Rename a folder | 918 ms | 0.1 ms |

What is left in the 10 to 40 ms of a note operation is the main thread patching the index (`WorkspaceIndex.moving`, `removing`, `adding`), as on the Mac; the file work and the scan that confirms it follow behind.

**What was built.**

1. *One keeper of the settings for both apps* (I4, C3, `WorkspaceSettings`, Core): what is shown, the file it is kept in, and the serial writer (`WorkspaceStateWriter`) with its version guard, which was inline in `WorkspaceStore`. A change is shown at once and written behind it, on top of what another device wrote meanwhile; the file is read behind the copy the last scan kept and never written until it has been; a change made while it is read is made again over it; a file that cannot be read is never replaced (the phone also never moves an invalid one aside: `setsAsideUnreadable`). The phone's pins, sorts, folds and Progress sections are optimistic, a scan no longer reads the settings itself or overwrites a newer pin, and what another device wrote is taken up when the watcher reports it, a scan runs and the app comes forward.
2. *The operations ledger and the folder-move state are Core's too* (`NoteOperations`, `PendingFolderMove`, `WorkspaceState.orderedFolders`): which notes have file work on the way, the order it is done in, who waits for it, and how the folder tree is shown while a folder moves.
3. *The phone's note operations are the Mac's* (R1, C1, C2, C6, `PhoneWorkspace+NoteOperations`): new note, rename, move and delete patch the index, the selections, the pins and folds, and show the result in the same turn; the file work follows in the background with the edits typed meanwhile kept (`NoteFileSession.hold`), and a refusal puts back what was shown and says why. The reader screen is the same screen through a rename or a move, with its text, caret and undo (`OpenReaders`; `NoteEditorScreen` gives its reader an identity that is not the note's id). Scans are held while any of it is on the way (`reloadsWhenSettled`), and `refreshIndex` waits for the scan that has the change (`NoteOperations.untilScanned`, shared with the Mac). A folder rename or move shows at once through `pendingFolderMove`, and what the settings hold for the folder follows it in the same step as the scan that shows it. A note opens from what the index holds of its text (the Phase 3 seeding). The phone keeps its snapshot with the Mac's `SnapshotKeeper` (written once things have been still, and when the app leaves the front), and what an operation finds when it comes back from the disk is shown only if the workspace it was for is still the one open (`NoteOperations.epoch`), on both apps: a workspace switched in the middle of an operation no longer gets the old one's rollback, or a folder move run against it.

**The scenarios.** `-devPhoneOps` has the C1, C2 and C3 checks as checks (C3 no longer an `OPEN`), that each operation shows its result before any file has moved, that a scan asked for meanwhile does not undo it, that a refused delete is put back with a notice, and the timings above. `-devEdit` checks that a note renamed while it is open stays in the same text view, and that text typed before and during the rename is saved in the note where it has gone. `WorkspaceSettingsTests`, `NoteOperationsTests` and `PendingFolderMoveTests` are the Core's own checks (736 tests). The Mac's scenarios pass as before.

**Left for later.** The phone still scans for every change to a note (it has no reading of single notes: its watcher reports the folder along with the file); `reloadsWhenSettled`, `reloadIfSettled`, `canChange`, `show(patched:settings:)`, the operations' show-then-queue-then-roll-back shape and the way a store wires `WorkspaceSettings` are still written in both stores, for Phase 6's `WorkspaceCore`; I1, I2, I3 and I7 are still to settle there.

### Phase 6 — One core, two shells (L). Can run alongside 1 to 5

Do this as the code for each earlier phase is written, not afterwards, or it is written twice. In order of value:

1. **`WorkspaceCore`** (D1, D2, D8, D9, D12): operations, `perform`, `relocate`, scan and refresh, conflict flags, search, notices, `isPinned` and `togglePin`, `feedTopics` and `goalsContent`, open and follow-link. `WorkspaceStore` and `PhoneWorkspace` shrink to their shells. Settle I1, I4 and I7 here.
2. **A shared text-view coordinator core** (D3) holding the styler, pending-edit tracking, the version counters, edit observation, the paragraph and fragment delegates, the load sequence and the width and restyle handling. The platform coordinators keep only caret, keyboard and gesture code.
3. **A shared table-cell core** (D4): navigation, mutation and the undo-registration step in Shared; the two views keep only their text view and geometry. Rename one of the two `TableCellEditing` classes.
4. **Small shared helpers (D5 to D7, D10, D11, D13):** `NoteMenuItems` moves to Shared and the Mac uses it; `SidebarItem.title`, `.symbol`; `WorkspaceState.sidebarSections`; `FolderPath.title(of:)` and a `NotePath` for the `.md` rules, and every hand-rolled path call moves onto them; one date helper; an `offMain {}` and a `Debouncer`.

*Done when:* the duplication table in 3.3 is empty except D14, and a change to rename or open behaviour is made in one place.

**Phase 6 is done.**

1. *`WorkspaceCore`* (`NoahOS/Shared/WorkspaceCore.swift`, `WorkspaceCore+Operations.swift`, `WorkspaceCore+NoteOperations.swift`): the base class of `WorkspaceStore` and `PhoneWorkspace` (an `@Observable` subclass keeps its tracking). It has the index and how it is kept (the scan, `reconcile` for a note read alone, the watcher, the conflict flags), the settings wiring (`WorkspaceSettings`), the lists and the search, opening a workspace (the bookmark, the security scope, the resets), `perform`, `Outcome`, `relocate` and every operation on a note or folder (`newNote`, `rename`, `moveNote`, `trash`, `newFolder`, `renameFolder`, `moveFolder`, `trashFolder`, `cleanUpFormatting`), `isPinned`, `togglePin`, `feedTopics`, `goalsContent` and `follow`. A shell says only what is its own through a few methods: `showScanned`, `scanShown`, `open(noteID:)`, `openSessions`, `saveOpenNotes`, `openNotesMoved`, `openNotesLeft`, `noteWasMade`, `relocateOpenNotes`, `linkTargetMissing`. I1 is settled: a refused operation is an `errorMessage` on both apps. I7 is settled: `trash` and `trashFolder` (`trashVerb` says "deleted" on the phone). `WorkspaceStore+NoteOperations.swift`, `WorkspaceStore+Changes.swift` and `PhoneWorkspace+NoteOperations.swift` are gone; the phone now reads a single note's change as the Mac does (`reconcile`) where its watcher says so, and says that a link names more than one note.
2. *The text-view coordinators* share `StyledTextCoordinator` (Shared): the styler, pending edits, the version counters, edit observation, the paragraph and fragment delegates, the load sequence, width and restyle handling and folds. The caret, keys and gestures stay in each platform's coordinator.
3. *The table cells* share `TableCellSession` (Core, with tests): open and close with the undo step, writing into the note, the one-step table change and the tab walk. The phone's class is `PhoneTableCellEditing`.
4. *The helpers:* `NoteMenuItems` is Shared and the Mac's note menu uses it; `SidebarItem.title` and `.symbol` (and `sortKey` is `folderPath`); `WorkspaceState.sidebarSections`; `NotePath` (the `.md` rules: `isNote`, `id(folder:title:)`, `withoutSuffix`, `title(of:)`) with the hand-rolled path calls moved onto it and `FolderPath`; the day key is `CalendarDay.key` and `CalendarDay(key:)`; `offMain {}` and `Debouncer` (Core/Concurrency.swift) replace the detached tasks and the hand-rolled debounces.

**Changes of behaviour, on purpose.** The Mac scans at `.utility` for what the watcher reports (as the phone does; a scan the person asks for is still at once). The Mac's note menu is the phone's: Move, Clean Up Formatting, then the properties item. A refused operation is an alert (`errorMessage`) on the phone too. Names in the earlier phases' text above (`rescan`, `startReindex`, `WorkspaceStore+NoteOperations.swift`, `PhoneWorkspace+NoteOperations.swift`) are as they were then.

**Left for later.** `OpenReaders.saveAll` and the Mac's `saveOpenNotes` are two small loops; the Mac keeps `TableCellEditing`'s one-line forwarders to its `TableCellSession`, to leave the coordinator's surface as it was; `-devSidebar`'s click checks need the app to receive synthesized clicks, which they did not on the machine this was run on (the last commit fails the same 12 checks), so they were run before the text-view and table work was merged, where all 30 passed.

### Phase 7 — Prune and settle (S)

- Decide the migrations in 3.5 and I2, I3, I5; delete what is done.
- Move the iPhone's debug launch code into a debug file (I6).
- README: replace the sections these phases make stale; keep the architecture notes honest.
- Final pass of the review you ask for at each commit, then record the benchmark numbers against Phase 0.

#### Phase 7: done (2026-12-21)

**Decided.** I2: the sidebar's expansion stays per device on the iPhone (the Mac's is in `state.json`; the field's comment now says so). I3: the iPhone keeps opening on the Planner. I5: the Mac's note rows say "Dec 21, 2026" and the iPhone's add the time, on purpose; the properties box and the Mac's rows share one style (`Date.FormatStyle.noteDay`), and Timeline's longer headings are its own. The three migrations are deleted: the old read-only bookmark key and its "choose the folder once more" message (`WorkspaceStore.restore`), the move of a Scratchpad out of the planner folder (`Scratchpad.inPlanner`, `NoteRenamer.moveToTop`, `WorkspaceOperations.moveNoteToTop`, their test and scenario step), and the sentence about a legacy `folder` key (the decoder never read it).

**Pruned.** The rest of 3.5 was done in Phase 0 and since. `-devBench` now flushes the snapshot after each open: the figure for "with a snapshot" had been measuring a workspace with none, because opening a workspace again drops the write that waits for the snapshot's quiet timer (the same on the build before Phase 6). **I6:** the iPhone's launch flags (`-devWorkspace`, `-devFolder`, `-devNote`, `-devInboxNote`, `-devSearch`, `-devRenameFolder`, `-devMoveNote`, `-devMoveFolder`, `-devShowSearch`, `-devTab`) are in `NoahOSiOS/DebugLaunch.swift` and `PhoneTabs`, compiled out of Release; `PhoneWorkspace` has no debug code. Reading the value after a `-dev…` flag was written six ways; it is `LaunchArguments.value(after:)` (Shared, Debug only) in all of them. The README's layout, Scratchpad and move paragraphs say what is true now.

**The numbers, against Phase 0.** `-devBench`, 2,000 notes in 20 folders, Debug build with `-O`, the same workspace, two runs.

| What the person waits for | Phase 0 | Now |
|---|---|---|
| Open the workspace cold: the call returns, the notes are shown | 3 ms, 337 to 348 ms | 2 to 3 ms, 313 to 343 ms |
| Open with a snapshot: the notes are shown (the scan finishes) | 18 to 27 ms (294 to 311 ms) | 21 to 24 ms (288 to 290 ms) |
| Switch folder | 4 ms (worst 5) | 1 to 2 ms (worst 3) |
| Switch note, until its text is shown | 33 to 49 ms (worst 111 to 121) | 39 ms (worst 143 to 188; the editor has the text 1 ms after the selection, the rest is SwiftUI) |
| New note, until it is open | 154 to 170 ms | 10 to 12 ms |
| Rename, until it shows | about 300 to 345 ms (350 to 395 with the note switch) | 12 to 14 ms |
| Trash, until it has left the list | about 150 to 180 ms (202 to 230) | 12 ms |
| Move, until the index has it there | about 410 to 480 ms (461 to 533) | 10 to 11 ms |
| Change a sort, pin or unpin, open a folder in the sidebar | not measured | 7 ms, 7 ms, 2 ms |
| Longest main-thread stall of any action | 13 to 48 ms | 0 ms (20 ms, the first draw of a note's text) |

Every action that touches a file is now under a frame on the benchmark workspace. A real workspace in iCloud Drive is slower to scan and to write, but the actions no longer wait for either.

**Checks.** 763 unit tests (seven runs in a row), Mac and simulator builds, `-devDailies`, `-devPhoneOps` and `-devEdit`. Seven `NoteFileSessionTests` failed on some runs ("The file couldn't be opened") on the last commit as well: the tests read the version the session offers right after the note is shown, and the offer is made a moment later, off the main thread, so under load they raced it. They now wait for the offer (`otherVersion(of:)`); no product code changed.

---

## 6. Order, risk and what to decide

**Order.** Phase 0 first, then 1, 2 and 3 (they are what you will feel), with Phase 6 folded into each as it goes; then 4, 5, 7. Phases 1 and 2 are the riskiest, because they change when the index is trusted. The index-patching tests (patched equals scanned) and the scenarios from Phase 0 are the guard, and each step can be committed on its own.

**Main risks.**

- *An optimistic patch that disagrees with the disk:* mitigated by always reconciling with a scan afterwards (rule 2 only skips the scan on the critical path) and by the patched-equals-scanned tests.
- *iCloud:* a file can be a placeholder, a move can be slow, and another device can change a note mid-operation. The pending record, rollback with a notice, and the existing conflict-safe write paths cover this; the device checklist in `docs/device-checklist.md` should gain these cases.
- *Observation changes (Phase 4)* can cause missed updates; each piece gets a scenario that checks the view changes when its data does.

**Decisions I needed from you** (answered in Phase 7: per device, Planner on launch, both date formats kept, migrations deleted):

1. Should the sidebar expansion be synced through `state.json` on the iPhone as on the Mac, or stay per device (I2)?
2. Should the iPhone remember the last place on launch (I3)? It opens on the Planner by design today.
3. Should a note row show the same date format on both apps (I5)?
4. Can the legacy migrations in 3.5 go?

**What I would not change.** The Core and Shared split, the file-safety layer, the thumbnail pipeline, the conflict check, the live-preview styler and its model, and the test style. The problems are in how the two apps drive them, not in them.
