# NoahOS

A personal, native macOS notes app over a plain folder of Markdown files. The files are the source of truth; the app never needs a server or a proprietary format. Design rule: standard system components only (Liquid Glass comes from the OS, nothing custom unless no system component can do the job).

## Layout

- `NoahOS/` — the app target (folder reference: new files are picked up automatically).
  - `Core/` — Foundation-only logic: vault index, tag and embed parsing, Markdown block scanner, note decoding, safe saving (`NoteWriter`), text edits and formatting (`TextEdits`), wiki links and resolution (`WikiLinks`), the live-preview model (`LivePreview`: line kinds, inline elements, caret rules), search (`Search`), list grouping (`NoteListing`), app-owned vault state (`VaultState`), file operations (`VaultOperations`) and link-safe rename (`NoteRenamer`), FSEvents watcher. Nothing here touches the UI.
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

`-devWorkflow` (with `-devVault`, no note needed) runs the Phase 3 scenario against a disposable copy of a vault: search, pins, per-folder sort, new note and folder, rename with link rewriting and pin migration, link following, trash, the daily note and a damaged state file. `-devPreview` (with `-devVault` and `-devNote` on a disposable vault holding a note with every construct) drives the live-preview editor in the real text view: which markers show, that hidden markers take no room, that the text is never touched, typing triggers, Tab, Backspace, checkbox clicks and cost on a 300 K-character note. `-devMarkers` (with `-devVault` and `-devNote` on a disposable note holding the lines `- [ ] `, `- [ ] x`, `- ` and `- x`) checks that a bullet or checkbox sits at the same height with nothing after its marker as with text. `-devReminders` shows the Tasks view on in-memory reminders (never anyone's real ones), and `-devTasks` (no vault needed) runs the Tasks model through syncing, the move of late reminders to today, completing, renaming, moving, deleting, adding, a refused change, a change made elsewhere and the three states of access. `-devSidebar` (with `-devVault` on a fresh vault holding `Projects/Alpha/a.md`, `Projects/Beta/b.md`, `Areas/c.md`, `Archive/d.md` and `Resources/e.md`) checks the sidebar's outline view: rows select, the list takes drags, a saved folder order changes what is shown, and moving a folder into another (drives `moveFolder`, since a scenario cannot drag). All the scenarios need the app activated, so launch with `open -n --stderr <log> -a NoahOS.app --args …` and read the log.

## Editing safety

- The text buffer is the source of truth; styling is attributes only, so nothing is rewritten that the user did not type.
- A save never replaces a file whose contents changed since it was read (compared by SHA-256, not modification time). On a conflict the user chooses; edits are never dropped, and on quit or note switch they are saved as `Name (my edits).md` instead.
- Writes are coordinated, staged and read back before `replaceItemAt`, which keeps permissions and extended attributes.
- Notes that are not clean UTF-8, or contain CR or NUL, open read-only.

## Everyday workflow (Phase 3)

- **Search** (the magnifier in the sidebar or ⌥⌘F, which open a panel over the window; Return opens the highlighted result, ↑ ↓ move, Esc closes): every word must match the title or text; case and accents are ignored. Texts are folded once when indexed, so a query is a byte search in memory.
- **Links**: `[[Note]]`, `[[Folder/Note#Heading|Alias]]` and `![[attachment]]` resolve by path, path ending or name, with or without `.md`. Click a link or press ⌘↩ with the caret in it. A link to a missing note offers to create it.
- **App state** lives in `<vault>/.noahos/state.json`: pins, sort order per folder, the order folders were dragged into in the sidebar and the daily note settings (folder with `{yyyy}`, template). A file that is not valid JSON is set aside as `state.unreadable-<time>.json`; one that cannot be read is left alone and not used that session.
- **New note / folder** (⌘N, ⇧⌘N), **daily note** (⌘D), **pin** (⇧⌘P), **rename** (⌥⌘R) and **Move to Trash**. Nothing is ever overwritten. Rename moves the file and then rewrites only the target part of each `[[link]]` that pointed at it (hash-checked saves; a note that changed meanwhile is skipped and reported), and moves the pin.

Known gaps: folders cannot be renamed (they can be moved, see below); `[text](Note.md)` links are not followed or rewritten; empty folders are not shown; renaming the open note reopens it, losing caret position and undo history; links in notes that are still iCloud placeholders are not seen until they download.

## Live preview (Phase 3.5)

One editing mode, like Obsidian's Live Preview: there is no source, code or reading view. The text view's string is always the exact Markdown; what shows is attributes on it.

- `Core/LivePreview.swift` reads the text into line kinds (heading, quote, bullet, ordered, task, rule, code block, frontmatter) and inline elements (bold, italic, strike, highlight, code, wiki and Markdown links) as ranges. It never edits.
- `LivePreviewStyler` turns that into attributes. Markdown markers always get a zero-size font and a clear color: formatting is only ever shown styled, never as Markdown, wherever the caret is. The one exception is a link's address, which shows while the caret is in the link because it can only be edited as text. The caret never rests inside a hidden marker (arrow keys step over it), and Backspace/Delete next to one removes what you see: Backspace at the start of a heading, quote, list item or rule takes the style off, and next to a styled span it deletes the span's character, not half a marker. Bold, italic, strike and code come off a span from the Format menu with the caret anywhere in it. Only changed lines, plus lines with a link the caret entered or left, are styled again on each keystroke.
- `PreviewFragment` (a TextKit 2 layout fragment) draws what attributes cannot: bullets, checkboxes, quote bars, rules and code backgrounds. Clicking a checkbox toggles the task.
- Tab and Shift-Tab indent list items; Return continues lists and quotes.
- Typing `## `, `- `, `1. `, `- [ ] `, `> `, `---`, a fence, or `**x**` formats as soon as it is typed, because the source itself is what is parsed. The toolbar's Format menu and the Format menu in the menu bar (one definition, `FormatMenu`) apply the same formatting to the selection or the line and show what the caret is in.
- Copy gives Markdown. Undo and redo are handled through the text storage, because AppKit does not announce them to the text view's delegate.

Known gaps: embedded images are not drawn inline (`![[…]]` shows as source); there is no backlinks or attachments view (the index still computes backlinks); frontmatter shows as dimmed monospaced text, not a Properties block; tables, callouts, Mermaid and inline HTML show as source; VoiceOver reads the hidden marker characters; a tab inside a list item's text (not its indentation) collapses; `[text](Note.md)` links are followed but not rewritten when a note is renamed; emphasis is recognised within one line.

### Code blocks

A closed fenced block with code in it shows as a rounded box with no backticks: its two fence lines stay in the text but are
laid out as the box's top and bottom padding (the caret never rests on them, and Backspace and forward Delete never join a
line to them). A block with no code yet, or one that never closes, shows its fences as written. Typing the opening fence
and pressing Return closes the block and puts the caret inside. Return is an ordinary newline everywhere else in a block (code
has blank lines), so the way out is the arrow keys: Down from the last line (or Right at its end) makes a new line
below the block and goes there, or goes to the empty line that is already there. Backspace at the start of the block's first line turns it back into text.

### Note title

The title is the note's first line, kept apart from the text and behaving as a line of it. Click anywhere along it to rename the
note (its file); leaving the field renames it (links in other notes follow, as with any rename), and an invalid name is reported
as any rename's is. Return makes a new line at the top of the text (below its properties, if it has any) and goes onto it; Down,
and Right at the end, go to the start of the text; Escape puts the old name back. From the text, Up, Left and Backspace at the
very start go back to the end of the title (Backspace first removes an empty first line). `TitleField` is an AppKit text field
so that these keys are the field's own commands.

### Folding headings

A heading with something under it shows a chevron in the left margin (always when folded, on hover otherwise); clicking it
hides the heading's section, which runs to the next heading of the same or a higher level. Folding is attributes only
(the hidden lines get a 0.01pt font and line height), so the file is never touched. Folds are saved per note in
`.noahos/state.json` (`folds`: note path to heading keys, each `level|text|nth-with-that-text`), so they survive a restart
and travel with the vault to other devices. Arrow keys skip folded lines; any caret that ends up in one (typing, search, a
jump to a heading) unfolds it. State is read when the vault opens: a fold made on another device shows after the vault is
reopened, not live.

## Sidebar and note list

The window (`AppShell`) is the sidebar sitting directly on the window's own surface and, against it, one rounded panel (`NotePanel`) holding the note list and the open note, divided by a single line; the list's width can be dragged, and so can the sidebar's (by the panel's leading edge, which carries a hairline round both corners and down the side; both widths are remembered). The surface runs on behind the panel's rounded corners, so the sidebar and the margin around the panel are one surface with no line between them. This replaces `NavigationSplitView`, whose divider and glass sidebar could not be made to do that. The inspector (backlinks and attachments) was removed. The sidebar is shown and hidden from the button in the window's top left or View > Hide Sidebar (⌃⌘S); with the sidebar hidden the list's header moves over (both sidebars slide in and out in 0.2s, `WindowLayout.animation`), to sit right of that button; every header icon shows a rounded container while it is pressed (`HeaderIconButtonStyle`); that button and the list's header (`ListHeader`: the open folder as a menu with New Note, New Folder and Sort By) are drawn in the window's top strip. The window has no toolbar (`.hiddenTitleBar`): a toolbar's view takes every click in its strip, so controls drawn there never got one (`-devHitTest` prints which view a click at points of the strip would reach), and it draws a band over any scroll view reaching up under it. The strip's height is ours (`WindowLayout.topStripHeight`), as are the traffic lights' places (`TrafficLights`, put back after each layout). The right column's header is `DetailToolbar`: a row of formatting controls (`FormatBar`: the Format menu's actions, lit while the caret is in what they stand for), in line with the note's text, and, in the panel's top right corner, the right sidebar's button. The right sidebar (`RightSidebarView`, which holds the Tasks view, below) is a third column of the note panel, after a divider that resizes it; it is shown and hidden from that button or View > Show Right Sidebar (⌥⌘0), and its width and whether it is shown are remembered (`WindowLayout`). With it shown, the formatting bar keeps to the note's column and the button sits in the sidebar's own header (`RightSidebarHeader`: "Tasks" and a sync button). Search is `SearchOverlay`, fed by `VaultStore.searchResults`, so searching never changes the list behind it. The note list runs up under the top strip (its first note starts below it) and what scrolls up fades into the panel through a gradient over it. The open note does the same. One blur under that gradient, across both columns, grows from nothing at the strip's bottom edge to its full radius at the top (`TopStripBlur`): a backdrop layer with a variable blur, live in the window server, as the system's own bars do it. Those two classes are private and looked up by name; without them there is only the gradient. Section titles ("Today", "Previous 7 Days") are small translucent bubbles that stay at the top while their section scrolls; AppKit draws a banner and a hard-edged scroll effect behind a pinned title, which leave a line, and there is no public setting to remove them, so `PinnedTitleChrome` hides those private views by name (if macOS renames them the line returns and nothing else changes). `Surface` holds the two colours and `WindowLayout` the remembered layout settings.

The app opens on the first folder of the sidebar (there is no All Notes row; it is only what a vault with no folders shows). Every row of the note list (`NoteRow`) is two lines and as tall as the thumbnail, with or without one, and the thumbnail sits 4pt from the selection's top, bottom and trailing edges, the text about the same from its leading edge (measured on screenshots: the selection is drawn 6.5pt inside the row's own edges, which the insets account for). Each row shows the note's first picture, if it has one, as a square thumbnail at the trailing edge (`EmbedFinder.images` finds the embeds when the vault is indexed, `VaultIndex.thumbnailAttachment` picks the first that exists, `ThumbnailLoader` decodes it small with ImageIO off the main thread and caches it). A picture that is still an iCloud placeholder is never downloaded for this, and SVG and PDF are not thumbnailed.

## Tasks (right sidebar)

The right sidebar shows the person's Apple Reminders laid out by day, through EventKit: the same store as the Reminders app, so a change made here shows there (and on other devices through iCloud) and the other way round. It ports the Obsidian plugin's Tasks view, with this app's own type (`Typography` roles `taskTitle`, `taskDetail`, `taskDate`) and no settings. What the plugin had as settings is fixed: completed reminders are shown, late ones move to today, and new ones go to the system's default list.

- **Layout** (`ReminderSchedule`, Core, tested): Past Due (only when something is late), Today, Tomorrow, the next five days by weekday name, then a section for each of 13 months, empty or not, starting with the rest of this month (or next month, when the week already reaches this month's end). A reminder due past the last month is shown under a final Later section, which the plugin would have left out. Only reminders with a due date are shown.
- **Late reminders** that are open and do not repeat move to today on every sync, keeping their time. A repeating one stays in Past Due, since moving it would shift its occurrences. Completed reminders show from today on; earlier ones are hidden.
- **Order** within a day: open before done, then those with a time by time, then by priority (1 first, none last), then by title.
- **Editing** (`TaskRow`): the checkbox completes; the title is edited in place (Return keeps it and opens a new line under it, Escape reverts); clicking the space under a day starts a new reminder there; a handle at the row's left drags it to another day (a month takes its last day; Past Due and Later take nothing), keeping its time; the gear (hover) or right-click opens details (`TaskDetailsForm`: list, date, time, repeat, notes; nothing is sent until Save, and only what changed); the bin deletes.
- **Syncing** (`TasksModel`): every change shows at once and is then made in the store, and goes back with a message if the store refuses it. The view refreshes on the store's change notification (this app, Reminders, other devices), when the app comes forward, and when the day, the clock or the time zone changes, so the day rolls over by itself. A refresh never lands over a change in flight.
- **Dates** are read and written as calendar components (`CalendarDay`, `TimeOfDay`), never instants, so "due 17 December" stays the 17th wherever the Mac is; a time pinned to another zone shows at what it is here.
- **Access**: the first time the sidebar opens the system asks for Reminders access (`NSRemindersFullAccessUsageDescription`, and `ENABLE_RESOURCE_ACCESS_CALENDARS` for the sandbox). Without it the sidebar says so and links to Privacy settings.
- **Seams**: `ReminderBackend` is the only thing the view's model talks to; `EventKitReminders` is the real one, `FakeReminders` (Debug only) an in-memory one.

## Typography

`Typography` (Core) is the one place sizes come from: a base size (15 pt, kept under `baseFontSize`, 11-24 allowed) and, from it, every size, line height and spacing, by role: body, six heading levels, code, frontmatter, the note list's title and detail line, and the open note's title. Sizes are ratios of the base after Apple's text styles; leading is looser for reading text and tighter as type grows. The checkbox, bullet, list indent and quote bar scale too. The window puts the chosen `Typography` in the SwiftUI environment (`\.typography`); the note list and the note's header read it there, and the editor restyles the note when it changes (`LivePreviewStyler.typography`), so a size control only has to write the base size. The sidebar keeps the system's sizes.

## Moving folders (sidebar)

Folders drag in the sidebar: between folders to reorder them (saved per parent in `.noahos/state.json`), onto a folder to move it inside, or between the folders of another level (the top level included) to move it there. A move is a real move on disk (`VaultOperations.moveFolder`, file-coordinated, refuses to replace anything or to move a folder into itself), then `FolderMover` rewrites the `[[wiki links]]` that name the folder's notes by path, the way a note rename does (`NoteRenamer.rewriteLinks`: hash-checked, only the link target changes, notes that changed meanwhile are reported, never overwritten). Bare-name links and links written with the end of a path still resolve and are left alone. Pins, per-folder sort and order, and the daily note's folder and template follow the move. Not rewritten: `[text](path.md)` links and path-style links to attachments.

The drag itself is SwiftUI's, with one correction (`SidebarDropGuard`). Just under a row, AppKit can offer a drop as that row's first child; for a folder with no subfolders, or a closed one, SwiftUI's list accepts that and then crashes ("index -1 out of bounds"). The guard wraps the list's two drop methods and turns that offer into the place right below the folder, at its own level. `-devSidebar` makes such drops through the list's data source (`simulateDrop`).

Which folders are open in the sidebar is remembered too (`VaultState.expandedFolders` in `.noahos/state.json`, by path), so it comes back as it was and syncs with the vault to other devices; an opened folder follows the folder when it moves.

While a move is made the sidebar already shows the folder in its new place, dimmed with a progress mark (`pendingFolderMove`, `[FolderNode].moving`), and a folder under the pointer is outlined and tinted as the drop target. Settings are saved by `VaultStateWriter`, on a background queue, newest state only, flushed on quit: file coordination can wait on iCloud or Finder, which must not block the main thread. `-devMoveTiming <folder> <into>` (with `-devVault` on a disposable vault) reports how long a move takes and the longest main-thread stall.
