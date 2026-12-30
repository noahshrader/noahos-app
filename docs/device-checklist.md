# Two-device check (Phase 5.4.8)

What cannot be tried without a real iPhone, a Mac and iCloud, and what each step should do. Everything else in Phase 5 is covered by
tests and the debug scenarios (`swift test`, `-devScenario`, `-devSharedState`, `-devEdit`), including merging a change made to other lines of
a note being edited, and the comparison sheet when both changed the same lines: those need the other device's change to arrive in the
second or two before an edit is saved, which cannot be done by hand.

**Use a test folder, not the real workspace.** In iCloud Drive make a folder `NoahOS-Test` with three notes in it (`One.md`, `Two.md`,
`Three.md`, a few lines each, with a few `- [ ]` tasks and a heading in `Two.md`). On the Mac: File > Open Workspace Folder > `NoahOS-Test`. On
the phone: the folder picker, the same folder. Go back to the real workspace when done (Mac: File > Open Workspace Folder; phone: the menu on the
folders screen).

For each step write down what you saw. A step passes if it does what is written; anything else (or a note's name you did not make, such
as `Two 2.md`) is worth telling me exactly as it appeared.

## 1. The basics, online
1. Phone: open `One`, type a line, leave the note. Mac: `One` shows the line within a minute (iCloud decides how fast; the Mac's note was not being edited).
2. Mac: type in `Two`. Phone: the list shows it; opening `Two` shows the text.
3. Phone: pin `Three` (swipe from the left edge). Mac: `Three` is in Pinned.
4. Mac: sort the folder by Title. Phone: the same sort, within a minute.

## 2. iCloud downloads and offline
1. Files app on the phone: `NoahOS-Test` > long-press `Three.md` > Remove Download. In NoahOS the note has the cloud mark. Opening it
   downloads it first (a spinner, then the text).
2. Remove the download again, turn on airplane mode, open `Three`. It shows its spinner and, after up to two minutes, says it could not
   be downloaded; going back at any time is fine. It must never show an empty note, and nothing must be written. Turn airplane mode off
   and open it again: it opens.
3. Airplane mode on, open `One` (downloaded), type a line, leave the note, turn airplane mode off. The line reaches the Mac.

## 3. Both offline (iCloud's own conflict: the part I could not produce)
1. Phone in airplane mode, Mac with Wi-Fi off (or both with iCloud Drive paused). Edit the same line of `Two` on both, differently.
   Edit different lines of `One` on both.
2. Turn both back on and wait for iCloud to finish (a minute or two; the phone's Files app shows the sync).
3. Expected, on both devices: a warning mark beside `Two` (and perhaps `One`) in the list; opening it shows "Two Versions of This
   Note" with where the versions differ and where (which device) and when the other was saved. Choose Keep Both on one and Use Other
   Version on another; try Decide Later once (the mark stays and the sheet comes back next time the note is opened).
4. After choosing on one device, the mark goes from the other within a few minutes. `Two (conflicted copy).md` exists after Keep Both.
5. **Tell me whether iCloud made files like `Two 2.md` instead of, or as well as, the warning mark.** The app deliberately does not treat
   a note by its name (a workspace is full of "… 2.md" notes); if that is what iCloud does here, it needs another way to be told.

## 4. The settings file (`.noahos/state.json`)
1. Pin `Two` on the phone and, as close in time as you can, change the sort or open a folder on the Mac. Expected: both are kept, on both
   devices.
2. Mac: fold a heading in `Two` (the phone cannot fold) and pin it. Phone: rename `Two`. Expected: it stays pinned, with the heading still
   folded when it is opened on the Mac, and links to it in other notes follow.
3. Mac: rename a pinned note. Same on the phone.

## 5. Afterwards
Look in `NoahOS-Test/.noahos` (Finder: show hidden files, Cmd-Shift-.): there must be `state.json` and no `state.unreadable-*.json`.
Report anything that looked slow, flickered, or lost a keystroke.
