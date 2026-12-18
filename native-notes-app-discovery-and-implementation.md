# Native Notes App

**Discovery findings and phased implementation plan**  
**Prepared:** December 16, 2026  
**Status:** Ready for Claude Code handoff; Phase 0 validation required before write-enabled implementation

## Direction update (2026-12-16): vault-agnostic, Obsidian is reference only

The app does **not** run on top of the Obsidian vault. It has its **own vault folder**, synced by iCloud (plain folder in iCloud Drive now; the app's own iCloud container is an optional later step), and no dependency on Obsidian, its configuration, Notebook Navigator, NoahOS or any plugin. Obsidian and its plugins are a reference for behavior and for what existing notes look like, nothing more.

What this changes:
- Everything below about the existing vault (section 2, section 3 patterns) is **reference and test material**: it tells us what real notes contain, and the duplicate vault remains the fixture and import corpus.
- Obsidian Sync, Obsidian's iCloud container, and shared-container access from iOS are **no longer risks**. iOS opens the same iCloud Drive folder through the system folder picker (free account; see Phase 5), with the app's own iCloud container as an optional later move.
- Obsidian, NoahOS and Notebook Navigator are no longer concurrent writers to the live vault. Remaining writers are the app itself on several devices, iCloud, and anything the user points at the new folder (for example Granola, undecided).
- Moving existing notes in is a **separate, explicit, one-time import** from a copy, never a live link. Do not modify or move the Obsidian vault.
- App-owned state (pins, sort, folder order) is the app's own, not Notebook Navigator's format.
- What stays: Markdown files as source of truth, no implicit rewriting, byte-exact round trips, conflict detection, and notes arriving from the import must still survive untouched (frontmatter, wikilinks, odd formatting).
- **Editor direction (added 2026-12-16): one live-preview mode, like Obsidian's Live Preview.** Notes are Markdown files, but the editor shows rendered formatting (headings, bold, lists, checkboxes, links, quotes, code), not raw syntax. There is no source mode, no code view and no separate reading view. Typing Markdown triggers formatting (`## ` becomes a heading 2), and a native toolbar applies the same formatting to a selection or the current line (Apple Notes style). Scheduled as Phase 3.5, after the everyday workflow; Phase 2's styled-source editor is the interim.
- Open decisions: how wikilinks and frontmatter conventions are kept (default: keep reading them, since imported notes use them, without requiring Obsidian semantics); where app-owned metadata lives; whether Granola or other tools keep writing notes.

## 1. Product direction

Build a personal, native notes app for macOS first, with a shared foundation for iPhone and iPad.

- **Apple Notes is the experience reference.** Fast, quiet, approachable native navigation and rich-text editing.
- **Obsidian is a reference only** for data shape and useful behavior. The app owns its own vault; it does not depend on, share files with, or read the configuration of any Obsidian install. Keep plain Markdown so notes stay portable, but do not recreate Obsidian's product or plugin ecosystem.
- **Markdown files are the source of truth**, in the app's own vault folder, synced by iCloud Drive for now, optionally via the app's own iCloud container later. No proprietary note format or required server.
- **Personal workflows take priority.** This is not a commercial app; avoid generalized configurability and speculative features.
- **Design in working software.** Build narrow vertical slices and refine the interface directly in code.
- **Reliability takes precedence over feature breadth.** Develop against a copy of the existing notes; never make unrequested bulk modifications, and never touch the Obsidian vault.

### Guiding implementation rules

1. Keep the architecture small and legible; favor platform frameworks and proven libraries.
2. Build a multiplatform Xcode project from day one, but implement and refine macOS first.
3. **No implicit rewriting:** do not normalize entire notes, reserialize YAML, change line endings, or reformat unaffected content.
4. Do not copy existing plugin architecture merely because it exists. Reimplement only valuable behavior.
5. Separate observed facts below from decisions that still need validation.
6. Phase 0 is time-boxed investigative engineering, not a mandate to build a full editor or sync engine.
7. **Native Liquid Glass, nothing custom.** Build against the newest SDK and use the OS design system exactly as shipped: standard system components, navigation, toolbars, sidebars, controls, materials, typography, symbols, colors and motion, so the app takes on Liquid Glass automatically. Add no custom chrome, backgrounds, colors, fonts, icons, spacing systems or bespoke glass effects. Reach for a custom treatment only when no system component can do the job, and record why in the decision log.
8. **Vault-agnostic.** Do not read, write, watch or depend on the Obsidian vault, its `.obsidian` folder, plugin settings or credentials. Existing notes enter only through an explicit one-time import from a copy.

## 2. Discovery: observed local setup

**Reference material only** (see the direction update): this describes the Obsidian setup the notes come from, to inform fixtures and behavior. The app does not run on this vault.

The findings in this section come from a read-only Claude Code inspection of the local Obsidian installation and vault. They are a *snapshot*, not a guarantee that the configuration will remain unchanged. No vault files were changed during discovery.

### Vault and content

- **Vault path:** `~/Library/Mobile Documents/iCloud~md~obsidian/Documents/NoahOS`
- **Vault registration:** the only vault in `obsidian.json`; a nearly empty `.obsidian` one directory higher is not the active configuration.
- **Content volume:** 2,125 Markdown files (about 13 MB); 2,241 attachments (about 2.1 GB, mostly JPEG); four canvases and one `.base` file.
- **Top-level navigation order and observed note counts:**
  1. `Unsorted` (95): inbox for clippings and summaries.
  2. `2026` (277): daily notes `YYYY-MM-DD.md`, `📌 Notepad.md`, and several ship-emoji notes.
  3. `Planner` (471): goals, rules, retrospectives, yearly folders `2024`, `2025`, `2027`.
  4. `Meetings` (161): flat, populated by Granola sync.
  5. `Projects` (117), `Areas` (133), `Archives` (167): PARA-style organization.
  6. `Resources` (704): roughly 25 topic folders and templates for Day, Book, Invoice.
- **Special paths:** `_attachments` (including `Ink/` and `design-system/`), `.backups`, `.trash`, `.copilot`, and `Areas/NoahOS` (skills, identity, tasks).
- **Filename edge cases:** 90 filenames with special characters, 27 with emoji, one Unicode-decomposed name, roughly eight apparent iCloud conflict copies; 525 attachment names with spaces.
- **Representative structures:** daily notes have `## Habits` with four checkboxes and `## Reflection` with H5 subsections but no YAML; clipped resources usually have YAML plus `## Summary`; meeting notes have `granola_id`, `date`, `#### Details`, `#### Summary`, and a transcript.

### Obsidian setup

- **Links:** wiki links with shortest-path resolution; Obsidian `alwaysUpdateLinks` is enabled.
- **Attachments:** stored in `_attachments`.
- **Editor:** Live Preview, inline title, tab size 4, 18px base type, built-in theme with no custom CSS snippets. The NoahOS plugin supplies styling changes.
- **Enabled core plugins:** quick switcher, graph, canvas, tags, properties, page preview, daily notes, templates, outline, word count, file recovery, bases, Sync.
- **Disabled core plugins:** file explorer, search, backlinks, outgoing links, bookmarks.
- **Community plugins:** `noahos` 2.3.7 and `notebook-navigator` 3.6.2. Legacy `noahos-core` remains listed but is not installed.
- **Layout:** Notebook Navigator on left; NoahOS Tasks, Goals, Feed tabs on right; drawer-based phone experience.
- **Daily note path:** `2026`, using the Day Template. The year path is currently hard-coded in more than one place.

### Notebook Navigator (v3.6.2)

Its settings live in the plugin `data.json`, **not** the note frontmatter.

- Two-pane folder tree + note list; narrow screens collapse to one pane.
- Custom folder order, note counts, Tags section enabled, Properties section disabled; `_attachments` hidden.
- Folder notes, shortcuts, recents and calendar disabled.
- Note list grouped by date, generally sorted by title. Overrides: `2026` title descending; `Unsorted` modified ascending; `Resources/*` modified descending; `Meetings` created descending; `Planner/2024` and `Planner/2025` title descending.
- 64px square feature image and date shown; previews hidden.
- Approximately 19 pinned notes, stored by path within the folder context; examples include today's note, Notepad, project Development notes and Planner rules.
- Manual-sort `sort_index` configured but not used.
- **Compatibility issue:** path-keyed pins and per-folder settings can become stale after moves or renames.

### NoahOS plugin

The local source was sampled, not fully audited. Approximately 70k TypeScript lines in a git project, built on Obsidian API, CodeMirror and React. A Swift EventKit bridge is the native component.

**Implemented, based on source/changelog/settings inspection:**

- Editor enhancements: typography and spacing controls, table of contents, link chips/favicons, title lookup on pasted links, sticky table headers, heading-fold persistence, Tab-indent for paragraphs and mobile tweaks.
- Formatting toolbar (19 items) and slash-command bindings (23).
- Notebook Navigator bridge for today's auto-pin and positioning, pin indicators/icons and optional new-tab behavior (off).
- Tasks backed by **Apple Reminders through EventKit**; these are distinct from Markdown task checkboxes.
- Goals display reading Planner and daily journal and writing `Areas/NoahOS/Tasks/Goals Progress.md`.
- Granola meetings sync every 15 minutes, with `preserveLocalEdits` behavior.
- Image conversion to JPEG on entry and link rewrites.
- Feed and AI summary behavior driven by skill Markdown under `Areas/NoahOS/Skills`.
- BM25 and lexical search, 3D life-in-weeks timeline, weekly zip vault backup, conservative Markdown cleanup.

**Potential writes into Markdown:** pasted link titles, cleanup/normalization, Granola import, goals progress, image-link rewrites and LLM skill operations. Treat them as potential concurrent writers if Obsidian stays open.

**Stale, incomplete or not verified:** Gmail has parsing helpers but the live provider was reportedly removed; seven slash bindings refer to unavailable plugins; some README-listed skills are absent; semantic QMD search is off. Wavepod, Granola internals and the bundled `main.js` were not audited.

**Decision:** Use NoahOS as a behavioral reference, **not** a codebase to port. EventKit integration can be native later. Do not build feed, goals, timeline, AI or sync integrations in the first milestone.

## 3. Markdown fidelity: known requirements

### Content patterns to preserve

- **Frontmatter:** present in 951 notes (about 45%). Keys include `description`, `type`, `created`, `tags`, `source_url`, `granola_id`, `date`, `skill`, `version`, `inputs`, `agent`. Preserve unknown properties and flow lists. Existing quote styles, key ordering, one/two-space list indentation and values must survive unchanged unless explicitly edited.
- **Formatting:** roughly 60,877 hyphen bullets and 635 asterisk bullets; 213 notes with tab indentation; 410 files without a final newline. H5 is unusually common; H1 uncommon because filenames function as titles. Keep escaped punctuation such as `\~`, `\[` and `\]`; preserve nonbreaking and zero-width characters.
- **Links:** 424 wiki links, including path, heading and alias variants, and roughly 2,000 web links. Support Obsidian-style shortest-path resolution and `[[Note#Heading|Alias]]` variants.
- **Embeds:** 1,505, mostly images. Many use bare attachment filenames resolved through `_attachments`; others explicitly prefix `_attachments/`. Some are PDF, MP4, CSV and XLSX. About 75 notes use local `![](path)` images. Handle filenames containing spaces and duplicate suffixes.
- **Checklists:** 1,589 open and 209 completed standard Markdown tasks; no custom checkbox states observed.
- **Other syntax:** tables in 97 notes; 79 Mermaid blocks across a few notes; four callouts; three highlight notes; 19 inline HTML notes. Mermaid can initially display as fenced code rather than rendered diagrams.
- **Not observed:** block refs, block IDs, `%%` comments, footnotes, Dataview syntax. Still avoid corrupting any unknown syntax discovered later.
- **Non-note assets:** leave four canvases, `Tools.base`, `youtube-channel-catalog.json`, dot-directories, `_attachments` content and backup archives untouched by normal note scanning/writing.

### Non-negotiable file safety

- Opening, indexing, viewing and switching notes should **never** write to them.
- Read/write the original text, rather than converting the entire document to a rendered model and regenerating Markdown.
- Any saved edit must preserve unrelated text, YAML and syntax. Where possible, edit only affected source ranges.
- Keep unedited notes byte-identical. A small edit should produce a correspondingly small, understandable diff.
- Detect edits by Obsidian, Granola, iCloud or other tools while the note is open; **never silently overwrite an external change**.
- Use a **duplicate vault** for tests and initial builds; provide backups and rollback for intentionally destructive operations later.
- Never assume attachments can be found by filename without handling ambiguity.
- On rename/move, update Markdown links only when the operation is safe and explicitly requested; preserve pins/metadata consistently. Defer these operations until validated.

## 4. Open questions / risks requiring validation

These are not settled architectural facts. *Revised 2026-12-16:* items 1, 2, 4, 7 and 8 were about sharing the Obsidian vault and are re-scoped as noted.

1. **Sync:** *(re-scoped)* the app uses its own iCloud container only, so Obsidian Sync overlap no longer matters. New question: behavior of iCloud Documents for a folder of about 2,000 Markdown files and 2 GB of attachments (eviction, download, conflicts via `NSFileVersion`), and whether attachments should live in the same synced folder.
2. **iOS/iPadOS vault access:** *(re-scoped)* no longer a picker into Obsidian's container. The app's own ubiquity container is the standard path; verify the capability requirements (paid developer account), that the folder is visible in Files if wanted, and how large-folder enumeration and eviction behave on a device.
3. **Editor:** A truly native, Apple Notes-like rich editor that keeps original Markdown lossless is the principal implementation risk. Library APIs, maintenance and OS support were not yet verified.
4. **External concurrent writers:** *(re-scoped)* other devices through iCloud, the app itself, and any tool the user later points at the folder (Granola undecided). Identify detection/coordination and conflict UX before enabling autosave. Phase 0C results still apply.
5. **Year rollover:** Daily note location and goals journal configuration reference `2026`; new app logic must derive the year from the date rather than hard-code it.
6. **Security:** NoahOS `data.json` reportedly includes plaintext API keys in the iCloud-synced vault. Do not read, log, duplicate into reports or migrate them without explicit approval. The app should not inherit this design.
7. **Metadata:** *(re-scoped)* the app owns its pins, sort and folder order. Decide where they live (in the synced vault folder or app container) and that they survive renames. Notebook Navigator's settings are a design reference only and are not read at runtime.
8. **Conflict-copy notes and dangling slash commands** exist in the old vault; the import must carry notes over as they are, with cleanup only on explicit instruction.
9. **Import:** define the one-time import (copy only, report-only dry run first, preserve names and attachments, no link rewriting unless asked) and how the 2 GB of attachments move.

## 5. Proposed lightweight architecture

This is a starting hypothesis, not a complete specification.

- **UI:** one SwiftUI multiplatform target. macOS first using `NavigationSplitView` and native controls, adopting the newest OS design system (Liquid Glass) through standard components only (see rule 7); selectively bridge to AppKit/UIKit for mature text editing behavior. The editor text view is a system text view with system text styles and colors, not a themed surface.
- **Vault access (`VaultStore`):** takes a folder URL. **For now the vault is a plain folder the user picks** (optionally inside iCloud Drive for Apple's own sync), reached with a security-scoped bookmark; no iCloud capability and no paid developer account needed. Moving to the app's own iCloud ubiquity container is a later, optional storage location (needs the paid Apple Developer Program, about $99 a year) that only changes the folder URL and entitlements. Enumerates Markdown and attachment paths, with safe coordinated reads/writes (which also pull down evicted iCloud files) and FSEvents change detection on macOS. App-owned state (pins, sort, folder order) lives inside the vault folder so it moves with it.
- **Index (`NoteIndex`):** initially an in-memory index of paths, title, dates, tags, frontmatter summary, backlinks and searchable text; rebuildable from vault files. No SQLite/SwiftData until profiling proves a need.
- **Editor:** exact Markdown source retained as the authoritative buffer; rendered/styled editing projected on top of source text. The end state is a single live-preview editor (no source or reading mode, see Phase 3.5): syntax characters are always hidden (a link's address shows while the caret is in the link, since it can only be edited as text), but they always remain in the buffer. Evaluate TextKit 2 and mature existing editors rather than promising a full editor implementation upfront.
- **App preferences:** small, independent settings store for UI choices and app-owned note state. Notebook Navigator configuration is a design reference only; the app neither reads nor writes it.
- **Sync:** no app server or custom synchronization engine; iCloud Documents through the app's own container. iCloud behavior is explored and verified before mobile commitments.

**Potential editor technologies to evaluate:** Apple's `swift-markdown` for parsing, native `NSTextView` / `UITextView` with TextKit 2 or STTextView for editing, contemporary SwiftUI text editing capabilities, and CodeMirror 6 as a fallback. MarkdownUI/Textual may help with **rendering**, not necessarily source-faithful editing. Verify current compatibility, license and maintenance before selection.

## 6. Implementation plan

Each phase should result in working software and a concise record of decisions and test results. Advance only after the acceptance criteria pass. Phases are intentionally outcome-based rather than large task inventories.

### Phase 0 — Technical spikes and risk reduction

**Goal:** Answer the few questions that could force rework or cause data loss, with small throwaway prototypes or tests. No production feature build and no original-vault writes.

**0A. Vault and sync reality check**
- *(Done; now reference only.)* Observed whether Obsidian Sync and iCloud are active for the old vault. No longer decision-relevant.
- Confirm external-writer patterns and the active vault location; prepare a disposable vault copy with representative files and attachments.
- **Exit:** known sync situation, safe test location and a list of concurrent-write scenarios.

**0B. Lossless Markdown/editor spike**
- Review maintained candidate editors/libraries and their supported macOS/iOS versions and licenses.
- Test a minimal native editing view with representative notes: YAML, H5, mixed bullets/tabs, wikilinks, headings, images, tables, long Granola transcripts, escaped syntax and Unicode names.
- Compare original vs saved bytes with no edits; then make targeted edits and review diffs. Confirm selection, undo/redo, IME input and accessibility basics. Do not automatically normalize.
- **Exit:** a recommended editor path, demonstrated round-trip behavior, list of rendering compromises and explicit unresolved issues. If rich editing cannot be proven safe, choose source editing as the interim fallback rather than risking file corruption.

**0C. External-change and safe-write spike**
- Test file coordination and change notification when another process edits a note; verify changes can be recognized while there are unsaved local edits.
- Prototype a safe atomic save against test files, including a conflict path that blocks overwriting newer external content.
- **Exit:** a minimal, validated read/edit/write/conflict strategy.

**0D. iOS access feasibility** *(re-scoped, deferred to Phase 5.1)*
- Original plan was a document-picker into Obsidian's container; that is no longer the design. Not needed before Phase 1 (macOS only). Decided (2026-12-17): the picked plain iCloud Drive folder (the existing prototype) is the access path; the app's own iCloud container (paid account) is an optional later move. The device test (create files, enumerate about 2,000 notes, eviction and download, change observation) runs in Phase 5.1 and conflict behavior across two devices in Phase 5.4.
- **Exit:** confirmed viable access path or a documented alternative; do not require full iOS UI work yet.

**Phase 0 gate:** deliver a short decision note containing editor choice, sync findings, file-safety approach, iOS feasibility, known tradeoffs and go/no-go for write-enabled Phase 2. Do not spend days polishing prototypes that will be discarded.

### Phase 1 — Native macOS shell, read-only vault experience

**Goal:** Browse existing notes in a native-feeling macOS app without changing them.

- Establish a shared multiplatform project and a focused macOS build target, compiled with the latest SDK so system components render with Liquid Glass.
- **Design system rule (applies to everything in this phase):** the shell is 100% the OS design system. Use `NavigationSplitView` with the standard sidebar, content list and detail; system toolbars and toolbar items; standard search field placement; system `List`, `Table`-style rows, selection, context menus, menus and commands; SF Symbols; system fonts and text styles; semantic system colors; system materials and window chrome. Do not recreate Obsidian or Notebook Navigator styling. No custom backgrounds, tinted panels, hand-drawn glass, custom title bars, custom fonts, custom icons or custom animation. Where something seems to need custom drawing, first look for a system component or modifier that does it, and if none exists, leave the feature plain and note it as a gap.
- Open the app's own vault folder, a plain folder chosen by the user (seeded for testing from a copy of the existing notes; the Obsidian vault itself is never opened), persist access appropriately and build the file index.
- Three-column app: folder/tag navigation, note list, note detail. Use Apple Notes as the interaction reference, not a visual copy of Obsidian.
- Preserve the observed top-level order, date grouping, folder sort overrides, note counts and approximate pinned-note behavior. Notebook Navigator's behavior is a design reference for defaults; the app does not read its settings.
- Display titles from filenames, readable note content, and supported embeds; leave unimplemented syntax visible rather than deleting it.
- Light/dark appearance, accent color, Dynamic Type and text size, Reduce Transparency, Increase Contrast and Reduce Motion come from the system for free; do not override them. Add native keyboard navigation and standard menu-bar commands with system shortcuts.

**Acceptance:** the window, sidebar, toolbar and lists are standard system components that show Liquid Glass with no custom chrome (a quick audit lists any custom view, color, font or effect and why it exists); all note files can be listed and opened; no file changes occur; filenames with emoji/Unicode and unusual structures work; attachment views resolve known examples; navigation is responsive on the observed vault size.

### Phase 2 — Safe editing and reliable Markdown saving

**Goal:** Make notes editable with confidence, not merely renderable.

- Integrate the editor approach selected in Phase 0; provide formatting actions for everyday typography, lists and checkboxes.
- Support collapsed/displayed properties without rewriting unedited frontmatter. Keep Markdown syntax and cursor behavior predictable.
- Add autosave only after conflict detection and coordinated safe writes have been demonstrated.
- Support undo/redo, keyboard shortcuts, focus, selection, long notes and accessibility.
- Add test fixtures and automated regressions for round-trip preservation and targeted diffs.

**Acceptance:** unedited files round-trip byte-identically; targeted edits do not rewrite unrelated sections; unknown YAML and wiki links survive; external edits trigger safe reload or a conflict choice instead of silent overwrite. All tests run on the duplicate vault.

### Phase 3 — Everyday macOS workflow

**Goal:** A personally usable replacement for routine note browsing and editing.

- Title and full-text search, tags and fast navigation; start in-memory and measure before adding a database.
- Create a daily note from the existing template using the current year dynamically.
- Pinned notes/favorites and per-folder sorting; store app-owned state simply and predictably.
- Follow internal wiki links (including heading targets/aliases where applicable), show backlinks and open attachments.
- New notes and folders. Add safe rename/move only when link-update and pin-migration behavior are tested.
- Refine layout, interactions and polish against real usage, still within system components. Custom visuals only for a documented gap.

**Acceptance:** the app can support normal daily note-taking and finding notes without returning to Obsidian for core tasks; known links and attachments keep working; file integrity remains covered by regression tests.

### Phase 3.5 — Live-preview editor

**Goal:** Replace the styled-source editor with a single live-preview editor that behaves like Obsidian's Live Preview and looks rendered, not like Markdown. **Status (2026-12-16): built, hand-testing pending; see the decision note for results and what is left.**

**Product rules**
- **One mode only.** No source view, no code view, no reading view, no mode toggle. Everything is edited in place in the rendered view.
- **Render the formatting, not the syntax.** Headings show as headings, bold as bold, bullets and numbered lists as lists, `- [ ]` as a clickable checkbox, `[[Note|Alias]]` as the alias text, `> ` as a quote, inline code and fenced code as monospaced text. Syntax characters (`##`, `**`, backticks) are always hidden, unlike Obsidian, which reveals them under the caret: you create formatting by typing the trigger or using the Format menu and remove it with Backspace at the start of the line or the Format menu. The one exception is a link's address (`[[ ]]`, `](url)`), shown while the caret is in the link.
- **Typing triggers formatting.** `## ` at the start of a line makes a heading 2 (levels 1 to 6), `- `, `* `, `1. `, `- [ ] `, `> `, ` ``` ` and `---` start their blocks, and `**text**`, `*text*`, `` `text` `` and `~~text~~` format as the closing marker is typed. Return continues or ends lists; backspace at the start of a block removes its formatting; undo reverses a trigger in one step.
- **Native formatting toolbar.** A system toolbar control (a `Format` menu or popover in the Apple Notes style, built from standard toolbar items, menus and toggles, no custom controls) applies bold, italic, strikethrough, inline code, link, and block styles (body, H1 to H6, bullet, numbered, checklist, quote, code block). It acts on the selection, or on the whole line or block when nothing is selected, and shows the current state at the caret. The Format menu and its shortcuts from Phase 2 stay and share the same code.
- Frontmatter appears as a collapsed Properties block, not rendered Markdown. Tables, callouts, Mermaid and inline HTML may stay as styled source at first, in line with the Phase 0B list of rendering compromises. Embedded images render inline.

**Safety rules (unchanged from section 3, and they still win over looks)**
- The buffer is always the exact Markdown source. Rendering is display only: attributes, hidden-syntax styling and block layout are projected on top of the text, never written back as a model that is serialized.
- Opening, scrolling, moving the caret and switching notes never change a byte. A toolbar action or typing trigger changes only the characters it adds or removes (for example inserting `## `), producing a small, readable diff. Existing `*` versus `-` bullets, tab indentation and line endings are kept.
- If a construct cannot be displayed safely, show it as source rather than hide it.

**Spike first (time-boxed, before building)**
- Choose the technique for hiding syntax on a TextKit 2 text view without altering the stored text: for example per-paragraph display substitution through `NSTextContentStorageDelegate`, custom `NSTextLayoutFragment`s, or collapsing marker glyphs through attributes. Prove caret movement, selection, copy and paste (copy must yield the Markdown source), find, undo, IME composition and VoiceOver with hidden markers, and measure a 300K-character note.
- **Exit:** a chosen technique with measured results, or a documented reason to fall back (for example keep markers visible but dimmed). Do not start the full build until the spike passes.

**Acceptance:** with no source mode available, everyday writing never requires seeing raw Markdown; unedited notes still round-trip byte-identically (the Phase 2 regression suite plus new cases for each trigger and toolbar action, including no-op selections, nested lists and notes with odd syntax); typing triggers and toolbar actions produce only the expected small diffs; undo, redo, IME, VoiceOver and copy-as-Markdown work; long notes stay responsive; the toolbar uses only system components.

### Phase 4 — Selective NoahOS and Notebook Navigator parity

**Goal:** Add only the specific personal conveniences worth carrying over.

Review actual usage first; candidates include today's auto-pin, heading-fold persistence, useful toolbar/slash actions, link previews, sticky table headers or table of contents. Treat Apple Reminders/EventKit, goals, feed, Granola automation and AI workflows as separate optional additions. No blanket plugin port.

**Acceptance:** each implemented capability solves a real recurring need and does not compromise native behavior or Markdown integrity.

### Phase 5 — iPhone/iPad adaptation and device sync

**Goal:** Extend the established experience across devices without introducing a proprietary data layer. **Status (2026-12-17): planned, split into 5.1 to 5.5 below; nothing built yet.**

**Decisions**
- **Access path: the same plain iCloud Drive folder the Mac app uses, chosen on the phone with the system folder picker** and kept as a security-scoped bookmark. No iCloud entitlement and no paid account needed; the app's own iCloud container stays an optional later move. Free Personal Team builds expire after 7 days (reinstall from Xcode weekly); the $99 developer account removes that and enables TestFlight. Either way the access path is the same.
- **Conflict rule:** when two devices edited the same note, keep both. The other copy is saved beside the original as `Note (conflict).md`; nothing is merged or overwritten silently.
- **Shared state:** `.noahos/state.json` (pins, sorts, folder order, Dailies state) will be written by both devices through iCloud. Settle the merge rule in 5.4 (merge per key, keep device-specific settings out of the file); until then the iPhone treats it as read-only.
- **First iPhone scope:** notes, folders, search, pins, sorting, the live-preview editor. Granola, table editing and multiple windows stay Mac-only for now. (Changed 2026-12-17: Tasks, Goals and Feed come to the phone as tabs beside the notes, see the 5.2 status.)
- **What is shared:** everything in `NoahOS/Core` (parsing, indexing, sorting, safe writes). `VaultWatcher` (FSEvents) is the only Mac-only file in Core. About 6,500 of the roughly 10,600 lines outside Core use AppKit (editor, live-preview styling, tables, property box, sidebars); those get a UIKit counterpart rather than a rewrite of the logic behind them.

Each step ends with something that runs, and each is committed on its own.

#### Phase 5.1 — Core and vault access on iOS
**Status (2026-12-17): built and checked in the simulator; the device test below is still to do.** Done: `NoahOS/Core` builds and its 417 tests pass on macOS and the iOS simulator; `VaultWatcher` is FSEvents on the Mac and file presentation (`FilePresenterWatcher`) on iOS; the index lists `.Name.md.icloud` stubs as notes that are not downloaded; `ICloudFile` (availability, download) and `VaultBookmark` (shared by both apps) are in Core; a separate iOS target `NoahOSiOS` picks the folder, remembers it, lists the notes and opens one (downloading it first). The Mac target is macOS-only now and the iOS deployment target is 27.0, below the phone's OS. Device checklist: install on the phone; pick the vault in iCloud Drive; kill and relaunch (no second prompt); note the scan time and note count for the real vault; evict a few notes on the Mac or phone and confirm they show as not downloaded and open after downloading; edit a note on the Mac with the app open and confirm the list updates; turn on airplane mode and confirm downloaded notes still open. What to look at: whether evicted notes appear as ordinary names or as `.icloud` stubs on iOS, and whether iCloud's changes reach the presenter (otherwise the foreground rescan carries it).
- Add iOS to the Core package and the Xcode project so `NoahOS/Core` builds and its tests run for the iOS simulator as well as macOS.
- Replace `VaultWatcher` on iOS with `NSFilePresenter` plus a rescan whenever the app returns to the foreground; keep FSEvents on macOS behind one `VaultWatcher` interface.
- iOS vault access: folder picker, bookmark saved and re-resolved after relaunch, access scoped to the session, a clear message when the folder is gone.
- Coordinated reads and writes (`NSFileCoordinator`) through the existing safe-write code; evicted iCloud files are downloaded on demand (`startDownloadingUbiquitousItem`) and shown as downloading, not hidden or skipped (Phase 0 prototype skipped `.name.icloud` entries).
- A minimal iOS app target that picks the folder and lists its notes; AppKit-only files are excluded from the iOS target (or fenced with `#if os(macOS)`), with no behavior change on the Mac.
- **Acceptance:** `swift test` and the iOS simulator tests pass; the Mac app is unchanged; the minimal app lists a real vault's notes on the phone, relaunches without asking again, and shows evicted notes as downloading. This is the Phase 0D device test, run for real: create files, enumerate about 2,000 notes, eviction and download, change observation.

#### Phase 5.2 — Read-only iPhone app
**Status (2026-12-17): built and checked in the simulator; not yet run on the phone (see the 5.1 device checklist).** Done: the Mac's live-preview styler, layout fragment and type-scale fonts moved to a shared `NoahOS/Shared` folder both apps compile (platform names and drawing helpers in `PlatformTypes`); the Mac window is pixel-identical before and after and its scenarios give the same results. The iPhone app has a sidebar (folders in the vault's order, tags; no All Notes row, as on the Mac), the note list (pins, the folder's saved sort, date sections), search with snippets, and a read-only reader that follows links to notes. The sidebar item, a place's notes and the search are shared Core code now, used by the Mac store too. Tables and the properties box draw in the reader too (shared `TableLook` and `PropertiesLook`, fitted to the text width). Embedded pictures draw in the reader as on the Mac (shared `EmbedLook`, `EmbedPictures` and Core `PictureDecoder`; a card for a file that is not a picture, is missing, or is still in iCloud; an evicted file is now listed by the index through its iCloud stub); a picture that is not on the device is not downloaded when the note opens. The note list shows each note's first picture as a thumbnail (shared `NoteThumbnail`); the sidebar is UIKit's collapsible list as in Apple Notes (folders and tags, headings that fold, no footer) and a note's title shows above its text as on the Mac. The phone has a tab bar: Notes, then the Mac's right-sidebar views as tabs. Tasks (Apple Reminders through EventKit, the Mac's own `TasksModel`, with complete, edit in a sheet, add and delete), Goals and Feed (read from the vault's notes) now share their model, sections and page views with the Mac in `NoahOS/Shared`; the bar at the bottom is the app's own (icons only, a rounded shape behind the one shown) and is not on a note being read; lists run under it, with a black scrim over the system's blur. The sidebar remembers which folders and headings are open, on the device and per vault (UserDefaults, not `state.json`, until 5.4 settles how the devices share it). Not yet checked on a device: the Reminders permission prompt and a real sync. Known gap: a vault with no folders, once left for its notes, leaves an empty sidebar to come back to. Left for later: heading links and folds, a sort or search-scope choice on the phone (a sort choice would be a write).
- Adaptive navigation: folders to note list to note, with search, pins and the sort menu; the same list and sort logic as the Mac.
- A `UITextView` note view showing the live-preview styling read-only (headings, lists, checkboxes, links, inline and fenced code, quotes, embedded images, a collapsed Properties block), sharing the styling rules with the Mac editor wherever they can be separated from AppKit.
- No writes of any kind from the phone in this step, including `state.json`.
- **Acceptance:** the real vault is browsable and searchable on the phone, offline notes open, evicted notes download when opened, and an edit made on the Mac appears on the phone without relaunching.

#### Phase 5.3 — Editing on iPhone
- A UIKit live-preview editor over the same exact-Markdown buffer: typing triggers, return continuing lists, backspace removing block formatting, tappable checkboxes, links and wikilinks, undo and redo, IME, VoiceOver. Same safety rules as Phase 3.5: opening or scrolling never changes a byte, and an action changes only the characters it adds or removes.
- Formatting bar above the keyboard (bold, italic, strikethrough, code, link, block styles) sharing its actions with the Mac Format menu.
- New notes and folders, rename and move through the existing tested operations, saves through the coordinated safe-write path, with the Phase 2 regression suite run for the new editor's trigger and toolbar cases.
- **Acceptance:** everyday writing on the phone never requires seeing raw Markdown; unedited notes round-trip byte-identically; edits made on the phone are portable and open cleanly on the Mac.

#### Phase 5.4 — Sync behavior: external changes, conflicts, offline, shared state
- Detect a note changing on disk (another device or iCloud) while it is open: update it if there are no local edits, otherwise keep the local edits and offer the other version, never overwrite silently.
- Conflict handling per the rule above: write `Note (conflict).md`, plus resolution of iCloud's own file versions (`NSFileVersion`) when they appear; a visible, dismissible conflict indicator.
- Offline and online transitions stay understandable: per-note downloading, waiting-to-upload and offline states, and a retry that does not lose edits.
- Define the `state.json` merge rule and enable state writes from the phone; device-specific settings move out of the shared file.
- Two-device tests on real devices: simultaneous edits to one note, rename on one device while the other edits, delete versus edit, offline edit then reconnect, Dailies creating the same day's note on both devices.
- **Acceptance:** simultaneous edits never silently destroy content; every conflict is visible and recoverable; offline edits survive reconnecting.

#### Phase 5.5 — iPad layout, performance and install
- iPad layout (sidebar, list and editor columns, keyboard shortcuts for the shared Format actions).
- Performance on devices with long notes (300K characters) and image-heavy notes; thumbnails and embeds load lazily.
- Install and update routine: weekly re-sign with the free team, or move to the paid team and TestFlight if the weekly reinstall is not worth it; decide then whether the app's own iCloud container is wanted.
- **Acceptance:** the same vault is accessible on Mac, iPhone and iPad, edits remain portable, offline/online transitions are understandable, simultaneous edits do not silently destroy content, and long and image-heavy notes stay responsive on devices.

## 7. Explicitly out of scope for the first release

- Windows, Linux, Android, third-party plugin framework or theme marketplace.
- Rebuilding Obsidian graph/canvas/bases UI, community plugins or every NoahOS capability.
- Custom backend or commercial account infrastructure; App Store distribution.
- Semantic AI search, agent integrations, extensive configuration or visual customization before real need emerges.

## 8. How Claude Code should proceed

1. **Start at Phase 0.** First inspect the local repo/project and verify the vault path and safe duplicate. If no project exists, do not create a broad architecture before completing the editor/sync/access investigations.
2. For each spike, state its narrow question, run the smallest useful experiment, record evidence and decide. Research current library maintenance/version details before selecting one.
3. Protect the original vault: **read-only unless the user explicitly authorizes a different operation**. Never write test output or app state inside it. Do not expose plugin credentials.
4. Keep implementation plans concise. Prefer one simple working approach over frameworks, protocols and abstractions created for hypothetical future use.
5. At the end of each phase, summarize what works, what was verified, remaining issues and the immediate next step. Ask for a design review when there is working UI to inspect.
6. Use medium reasoning for routine implementation and high reasoning for architecture, editor semantics, file integrity, sync and hard bugs.
7. Make decisions visible and reversible. Avoid scope growth and large speculative refactors.

### Suggested first Claude Code instruction

> Use this document as the project brief. Begin with **Phase 0 only**. Inspect the local environment and establish a safe duplicate vault. Run the smallest practical investigations to validate editor fidelity, file coordination/conflict handling, sync reality and iOS vault access. Do not change the original vault, install a sprawling stack or start the full application. Return a concise decision record with the recommended editor architecture, evidence, risks and a minimal Phase 1 build plan.

---

**Source:** Local read-only Obsidian discovery report supplied December 16, 2026. The implementation plan and recommendations above are proposed next steps, not findings directly verified by the inspection.
