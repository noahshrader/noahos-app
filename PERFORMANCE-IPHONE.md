# iPhone performance and heat audit

Date: 2026-12-30. Scope: the iPhone app (`NoahOSiOS` and the code it shares in `NoahOS/Shared` and `NoahOS/Core`), looking for anything that keeps the CPU, GPU or radio busy while you work in a note or use the app, which is what warms a phone.

**How this was done.** A read of the code: every timer, observer, polling loop, watcher and display link; the note-editing path; scans and the cloud copy; and the Noah Shrader theme's drawing. Nothing was measured on a device, and a simulator cannot show heat or GPU load. Findings are ranked by how likely they are to matter, and each says whether it is a fact from the code or a guess that Phase 0 must confirm.

## Verdict

The app is already in good shape where heat usually comes from. There is no polling loop, no always-running timer, and no work while the app is idle in the background. The two earlier audits (`AUDIT-PLAN.md`, `AUDIT-2.md`) fixed the main costs of typing, scanning and launch, with numbers: a key press in a 200 KB note is under one frame on the phone, scans reuse unchanged notes, and a foreground return no longer scans.

What is left is smaller, and most of it is new since those audits:

1. **The Noah Shrader theme's paper is the biggest unmeasured cost.** It is GPU work, drawn on every screen, and it was added after the audits.
2. **The cloud copy does work for every note on each run**, which keeps the radio on more than it needs to. Only if the cloud copy is turned on.
3. **A few small, bounded things** worth tidying.

Nothing found should be called a bug. These are the places to measure first.

## What is already fine (do not redo)

- Typing: the parse is incremental (`LivePreviewIncremental`), about 10 ms a key at 200 KB (`AUDIT-2.md`, Phase F).
- Autosave is debounced at 1.5 s; the snapshot of the index is written after 5 s of quiet, at utility priority; cloud copy waits 5 s after the last change.
- Scans reuse unchanged notes, run at `.utility` when the system asked for them, and are skipped on a short return to the app.
- Reminders refresh is debounced (250 ms) and only observes while allowed.
- The only repeating things: the greeting's `TimelineView(.everyMinute)` (negligible), and a display link in `ShownTabToTop` that lives at most 1.5 s after a tap on the shown tab.
- Link icons are fetched two at a time, cached on disk. Pictures are decoded at thumbnail size (`PictureDecoder`).

## Findings

### F1. The paper is drawn with blends on every screen (GPU; likely the largest cost; unmeasured)

Noah Shrader theme, light appearance only.

- Every screen's page is `PaperBackground` through `paperPage()`: five stacked layers, three of them blend modes (`multiply`, `overlay`), at full screen size. `drawingGroup()` renders it once into an offscreen bitmap, but that happens for each screen on the navigation stack, and `PaperPage` sets it for both `.navigation` and `.navigationSplitView`, so a screen may build two.
- Every row of a card in a list (Home, pinned notes, Tasks' card) is its own `PaperCard` as the row's background: five layers, two with `multiply`, each in its own offscreen group. A scrolling list makes a new one for every row that comes into view.
- The textures are large for what they do: `paper-surface.jpg` is 2000 by 1229 and `vellum@2x.png` is 800 by 800 (2 MB on disk); both are decoded once and cached, but are scaled to cover on each draw.

Why it matters: offscreen passes with blend modes are what a GPU is slowest at, and a scrolling list repeats them. The dark appearance and the default theme do not pay any of it.

### F2. Cloud copy builds and sends a manifest of every note on every run (radio and disk; only with the cloud copy on)

`CloudSyncEngine.sync` goes through every in-scope note on each run: a file-availability check for each (a file-system call), then a manifest of all of them sent to the server, before it learns that nothing changed. Runs start 5 s after the index changes (so about 5 s after you stop typing in a note, and again when the app goes to the background). At 1,500 notes that is 1,500 file checks and a manifest of that many entries each time. The hashes are cached, so it is not reading note files, but the cellular radio waking for a large request after every editing burst is a known source of heat and battery use.

### F3. Whole-document layout when a picture finishes decoding (CPU; bounded)

`NoteTextView.drawPicturesAgain` invalidates the layout of the whole document after each batch of picture decodes (coalesced at 50 ms). A note with many pictures that arrive over a few seconds causes several full relayouts, and the text can jump. This is `AUDIT-2.md` P7, which was reduced but not removed.

### F4. The index keeps the text of every note in memory (memory; thermal only indirectly)

`WorkspaceIndex.texts` and `foldedTexts` hold every note's text, and the search and the goals and feed views read from them. It is quick, but a large workspace on a phone means a large resident set, and under memory pressure iOS kills the app and the scan runs again from the snapshot at launch. Not measured: the real size on your workspace is not known.

### F5. Search runs at `.userInitiated` over all texts (CPU; short bursts)

`NoteSearch.find` is debounced (120 ms) and cancellable, but each run walks every note's text at high priority. While typing a query in a big workspace it is a repeated burst. Low risk, easy to lower.

### F6. Small things

- `ICloudFile.download` polls every 500 ms (up to 120 s) while waiting for a note to download. Bounded, and only while a download is under way.
- The title measure in `layoutSubviews` of the note view runs every scroll frame (`AUDIT-2.md` P16, not done).
- `PhoneChrome.apply` walks every view of every window to restyle bars whenever the type (theme, text size, and now the accent) changes. Rare, so cheap in practice.

## Implementation plan

Each phase can ship alone. Phases 1 to 3 are the ones that change heat; phase 0 decides how far to go.

### Phase 0: Measure on the phone (S)

No code changes to the app besides signposts that already exist (`Signposts`).

- On the iPhone, a Release build, in Instruments: **Energy Log**, **Core Animation** (with "Color Offscreen-Rendered" and "Color Blended Layers" on), **Time Profiler** and **Allocations**.
- Scripts of use, each for two minutes, in the Noah Shrader theme light, then Default theme, then dark: (a) scroll Home and the Tasks tab, (b) scroll a long note list, (c) type in a 50 KB note, (d) push five screens deep and back, (e) leave the cloud copy on and edit a note.
- Record: GPU time per frame while scrolling, offscreen passes, thermal state (`ProcessInfo.thermalState`) at the end, and the memory of a launch on the real workspace.

Done when: F1 and F2 have numbers, and F3 to F5 are confirmed or dropped.

### Phase 1: Make the paper cheap (M, F1)

**Done (2026-12-31), on the phone.** `PaperBackground` and `PaperCard` draw their texture stack through `Baked` (`PaperBackground.swift`): on iOS the same views are rendered once for each size and scale with `ImageRenderer` and kept (`PaperBake`, an `NSCache` limited to 96 MB), and what is on screen is that picture, so a screen's page and a card row cost one image draw, not five layers with blends. All the phone's screens share one page picture for a size. The result was compared with the live drawing on the simulator (Home, Planner, Notes, Tasks): the page differs by at most 1 of 255 in any channel, and the cards show no difference outside the tab bar's own live blur. The Mac still draws the layers (a window of any size, resized, would not gain by it). Not done: the second `containerBackground` (`.navigationSplitView`) is left, since the phone has no split view and SwiftUI does not build the one that is not used; the textures were not downsampled, since they are decoded once and then only the picture is used. Not measured: the saving itself needs Phase 0's Instruments run on the phone.

Same look, no per-frame blending.

1. Render the page once per size and cache it as a single bitmap (`UIGraphicsImageRenderer`, flattened with the blends applied once), and draw that as a plain image in `PaperBackground`. Cards: render the card's texture once per card size class and tile or stretch it, so a row is one image and the tint is a plain colour over it.
2. Make one `PaperPage` background per screen (skip the second `containerBackground` where the navigation container is not a split view).
3. Downsample the textures to the size they are drawn at (the paper image to about the screen's width) and compress `vellum`.
4. Compare against the Phase 0 numbers and against screenshots of today's look; the result should be indistinguishable.

Done when: Core Animation shows no offscreen-rendered layers on the paper screens and scroll GPU time is back to the Default theme's.

### Phase 2: Back off when the phone is warm (S, F1 and general)

- Watch `ProcessInfo.thermalStateDidChange` and Low Power Mode. At `.serious` or in Low Power Mode, draw the paper as the flat page colour (and cards as a flat card colour), and skip the cloud copy until it cools. Return to the full look at `.fair` or below.
- No setting and no change otherwise. The Noah Shrader theme stays the same, only gentler when the phone is hot.

Done when: simulating the thermal states (Xcode's thermal state override) switches the look and back with no flicker.

### Phase 3: Cloud copy sends what changed (M, F2)

**Done (2026-12-30).** The phone lists only the notes whose record or links changed since the cloud last had them, makes no request when nothing changed, and lists every note on its first run after launch and at least hourly. No server change was needed: the phone never acts on the cloud's stale list, and the Mac still sends the full manifest. The Wi-Fi and rate-limit items below were left out: with a run after an edit now one small request, they are not worth the delay they would add. Tests: `CloudSyncEngineTests.thePhoneListsOnlyWhatChangedAndAsksNothingWhenNothingDid`, `aNoteNotTakenIsListedAgainOnThePhone`.

- Keep the last manifest the server accepted, and on each run send only the entries whose note changed since (by modified date and size, as the hash cache already does), with the file-availability check done only for those. A full manifest only at launch, when the settings change, or on a manual sync.
- Wait for Wi-Fi or an idle moment for a long run when on cellular, and cap how often a run may start (for example, not more than once a minute while editing).
- Needs the server to accept a partial manifest (`cloud/` service): confirm first whether it already does.

Done when: after one edit, the run sends one entry and checks one file, and the full manifest is sent only in the cases above.

### Phase 4: Smaller wins (S to M, F3 to F6)

- F3: lay out only from the picture's position down when it decodes (or reserve the picture's height before it loads, so nothing needs to move).
- F5: run the search at `.utility` while typing, and at `.userInitiated` only for the final query.
- F6: use the file-presenter notification instead of polling for a downloading note where it exists; measure the title in `layoutSubviews` only when the width changes.
- F4, only if Phase 0 shows it matters: hold the folded text lazily (derive it when asked and keep a small cache) and drop the texts of notes not opened or searched recently.

Done when: each item has its own before and after number from Phase 0's scripts.

## Order and risk

Phase 0, then 1 and 2 together (same files, the most likely to matter, no change to what is stored), then 3 (needs a server check), then 4 as measured. Phase 1 is the only one that touches how things look, so it needs a side-by-side check against today's screenshots. Nothing here changes how notes are stored or edited.
