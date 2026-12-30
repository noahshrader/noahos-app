#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devSidebar` (with `-devWorkspace` on a fresh disposable workspace holding `Projects/Alpha/a.md`,
    /// `Projects/Beta/b.md`, `Areas/c.md`, `Archive/d.md` and `Resources/e.md`) checks the sidebar's folder tree in the real outline view: that rows select, that the list
    /// takes drags, that a saved order changes what is shown, that a folder is moved by a drop, and that a folder is renamed in place: a click selects at once, a double click opens the name, Return keeps what is typed (the folder is renamed on disk) and Escape leaves it.
    func runSidebarScenario() {
        Task { @MainActor in
            let s = Scenario()
            let check = s.check
            _ = await s.wait(15) { !index.folders.isEmpty }
            try? await Task.sleep(for: .milliseconds(500))
            check("a workspace just opened shows its first folder with that folder's first note open", sidebarSelection == .folder("Archive") && noteSelection == "Archive/d.md")
            // the window has an outline view per list (the pinned folders, the folders, the note list): the folders' is the leftmost with the most rows
            guard let outline = NSApp.windows.compactMap({ $0.contentView }).flatMap(Self.outlineViews(in:))
                .min(by: { ($0.convert($0.bounds, to: nil).minX, -$0.numberOfRows) < ($1.convert($1.bounds, to: nil).minX, -$1.numberOfRows) }) else {
                check("found the sidebar's outline view", false); s.finish()
            }
            /// What each selectable row selects, top to bottom. (SwiftUI draws the row text itself, so rows are identified by what
            /// clicking them does.)
            @MainActor func rows() async -> [(row: Int, item: String)] {
                var result: [(Int, String)] = []
                for row in 0..<outline.numberOfRows {
                    outline.deselectAll(nil)
                    sidebarSelection = nil
                    try? await Task.sleep(for: .milliseconds(20))
                    outline.selectRowIndexes([row], byExtendingSelection: false)
                    try? await Task.sleep(for: .milliseconds(40))
                    switch sidebarSelection {
                    case .allNotes?: result.append((row, "All Notes"))
                    case .folder(let path)?: result.append((row, path))
                    default: break
                    }
                }
                return result
            }
            check("the sidebar accepts drags", !outline.registeredDraggedTypes.isEmpty)
            let natural = await rows()
            check("clicking a folder selects it, in natural order", natural.map(\.item) == ["Archive", "Areas", "Projects", "Resources"])

            // a folder opens on the first note of its list; one with no notes of its own opens on none
            var opened: [String: String] = [:]
            for (row, item) in natural {
                outline.selectRowIndexes([row], byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(60))
                opened[item] = noteSelection ?? "none"
            }
            check("clicking a folder selects its first note", opened == ["Archive": "Archive/d.md", "Areas": "Areas/c.md", "Projects": "none", "Resources": "Resources/e.md"])
            noteSelection = nil   // the checks below start with no note open, as they did

            if let projects = natural.first(where: { $0.item == "Projects" }) { outline.expandItem(outline.item(atRow: projects.row)) }
            try? await Task.sleep(for: .milliseconds(300))
            let expanded = await rows().map(\.item)
            check("a folder with subfolders expands, and its subfolders select", expanded == ["Archive", "Areas", "Projects", "Projects/Alpha", "Projects/Beta", "Resources"])

            moveFolders(in: "", names: ["Archive", "Areas", "Projects", "Resources"], from: IndexSet(integer: 3), to: 0)
            moveFolders(in: "Projects", names: ["Alpha", "Beta"], from: IndexSet(integer: 1), to: 0)
            try? await Task.sleep(for: .milliseconds(500))
            let reordered = await rows().map(\.item)
            check("a saved order changes the order shown", reordered == ["Resources", "Archive", "Areas", "Projects", "Projects/Beta", "Projects/Alpha"])
            sortFolders(in: "Projects", names: ["Beta", "Alpha"], ascending: true)
            try? await Task.sleep(for: .milliseconds(500))
            check("a folder's subfolders are sorted A to Z", await rows().map(\.item) == ["Resources", "Archive", "Areas", "Projects", "Projects/Alpha", "Projects/Beta"])
            sortFolders(in: "Projects", names: ["Alpha", "Beta"], ascending: false)
            try? await Task.sleep(for: .milliseconds(500))
            check("and Z to A", await rows().map(\.item) == reordered)
            settings.flush()
            check("and is kept in the workspace's state", state.folderOrder[""] == ["Resources", "Archive", "Areas", "Projects"]
                  && FileManager.default.fileExists(atPath: WorkspaceStateFile.url(in: workspaceURL!).path))

            // a folder dragged into another folder: the drop calls `moveFolder`, which is what this drives (a scenario cannot drag)
            @MainActor func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: workspaceURL!.appendingPathComponent(path).path) }
            if let archive = await rows().first(where: { $0.item == "Archive" }) { outline.selectRowIndexes([archive.row], byExtendingSelection: false) }   // clicked, as a person does
            try? await Task.sleep(for: .milliseconds(100))
            moveFolder("Archive", into: "Areas")
            _ = await s.wait(10) { exists("Areas/Archive/d.md") && index.folders.contains { $0.name == "Areas" && $0.children?.contains { $0.name == "Archive" } == true } }
            try? await Task.sleep(for: .milliseconds(300))
            check("a folder moved into another is moved on disk, with its notes", exists("Areas/Archive/d.md") && !exists("Archive") && exists("Areas/c.md"))
            check("the sidebar follows it: the selected folder is still selected", sidebarSelection == .folder("Areas/Archive"))
            moveFolder("Projects/Alpha", into: "", placement: (names: ["Areas", "Projects", "Resources"], index: 0))
            _ = await s.wait(10) { exists("Alpha/a.md") }
            try? await Task.sleep(for: .milliseconds(300))
            check("a folder dragged out to the top level lands where it was dropped", exists("Alpha/a.md") && !exists("Projects/Alpha") && state.folderOrder[""] == ["Alpha", "Areas", "Projects", "Resources"])
            check("and the tree shows it first", folderTree.map(\.name).prefix(2) == ["Alpha", "Areas"])
            let taken = moveFolder("Projects", into: "Projects/Beta")
            try? await Task.sleep(for: .milliseconds(500))
            check("a folder is never moved into itself: it is refused and nothing moves", !taken && pendingFolderMove == nil && exists("Projects/Beta/b.md") && !exists("Projects/Beta/Projects"))

            // dropped just under a folder that shows nothing below it, which AppKit offers as its first child (see `SidebarDropGuard`)
            @MainActor func row(_ path: String) async -> Int { await rows().first { $0.item == path }?.row ?? -1 }
            let resources = await row("Resources"), alpha = await row("Alpha")
            let beside = await outline.simulateDrop(row: resources, onto: alpha, childIndex: 0)
            _ = await s.wait(3) { folderTree.map(\.name) == ["Alpha", "Resources", "Areas", "Projects"] }
            check("a drop just under a folder with none inside puts it below that folder", beside && folderTree.map(\.name) == ["Alpha", "Resources", "Areas", "Projects"])
            try? await Task.sleep(for: .milliseconds(500))   // the rows settle into the new order
            outline.collapseItem(outline.item(atRow: await row("Areas")))
            try? await Task.sleep(for: .milliseconds(500))
            let from = await row("Alpha"), under = await row("Areas")
            let below = await outline.simulateDrop(row: from, onto: under, childIndex: 0)
            _ = await s.wait(3) { folderTree.map(\.name) == ["Resources", "Areas", "Alpha", "Projects"] }
            check("and so does one just under a closed folder", below && folderTree.map(\.name) == ["Resources", "Areas", "Alpha", "Projects"])
            try? await Task.sleep(for: .milliseconds(500))
            let moved = await outline.simulateDrop(row: await row("Alpha"), onto: await row("Resources"), childIndex: NSOutlineViewDropOnItemIndex)
            check("a drop on a folder still moves it inside", await s.wait(10) { exists("Resources/Alpha/a.md") } && moved)

            // renaming: a double click on a folder's row opens its name for editing; Return keeps what is typed, and the folder is renamed on disk
            guard let window = outline.window else { check("the sidebar is in a window", false); s.finish() }
            @MainActor func click(_ count: Int, atRow row: Int) {
                let rect = outline.convert(outline.rect(ofRow: row), to: nil)
                let point = NSPoint(x: rect.minX + 90, y: rect.midY)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
            }
            @MainActor func press(_ key: String, code: UInt16) {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
                }
            }
            let areas = await row("Areas")
            let resourcesRow = await row("Resources")
            let clickedAt = Date()
            click(1, atRow: resourcesRow)
            let selected = await s.wait(3) { sidebarSelection == .folder("Resources") }
            let delay = Date().timeIntervalSince(clickedAt)
            check("a click selects a folder at once, not after waiting to see whether a second follows (\(Int(delay * 1000)) ms)", selected && delay < 0.25)
            click(1, atRow: areas); try? await Task.sleep(for: .milliseconds(300))
            check("a single click selects the folder and does not rename it", sidebarSelection == .folder("Areas") && renamingFolder == nil)
            click(1, atRow: areas); click(2, atRow: areas)
            try? await Task.sleep(for: .milliseconds(300))
            check("a double click begins renaming it", await s.wait(3) { renamingFolder == "Areas" })
            check("with the name in a field that has the keyboard", await s.wait(3) { (window.firstResponder as? NSTextView)?.string == "Areas" })
            if let field = window.firstResponder as? NSTextView { field.selectAll(nil); field.insertText("Zone", replacementRange: field.selectedRange()) }      // typed
            let placeBefore = folderTree.firstIndex { $0.id == "Areas" }
            let returnedAt = Date()
            press("\r", code: 36)
            let shownAtOnce = await s.wait(1) { folderTree.firstIndex { $0.name == "Zone" } == placeBefore }
            let shownAfter = Date().timeIntervalSince(returnedAt)
            check("the new name shows at once, in the folder's place, still selected (\(Int(shownAfter * 1000)) ms)",
                  shownAtOnce && shownAfter < 0.1 && [.folder("Areas"), .folder("Zone")].contains(sidebarSelection) && renamingFolder == nil)      // on a workspace this small the disk may be done already
            check("Return renames it on disk and the field closes", await s.wait(10) { exists("Zone/c.md") } && !exists("Areas") && renamingFolder == nil)
            check("and the sidebar follows it, in the same place, still selected", await s.wait(5) { pendingFolderMove == nil }
                  && folderTree.firstIndex { $0.id == "Zone" } == placeBefore && !folderTree.map(\.name).contains("Areas") && sidebarSelection == .folder("Zone"))
            beginRenameFolder("Zone")
            _ = await s.wait(3) { (window.firstResponder as? NSTextView)?.string == "Zone" }      // the field has the keyboard, which is where Escape goes
            press("\u{1B}", code: 53)
            check("Escape leaves the name as it was", await s.wait(3) { renamingFolder == nil } && exists("Zone/c.md"))

            // a note moved to another folder: the list stays where it is, and the note, which has left it, is closed
            choose(.folder("Resources")); open(noteID: "Resources/e.md")
            _ = await s.wait(5) { noteSelection == "Resources/e.md" }
            moveNote("Resources/e.md", into: "Zone")
            check("a note moved into a folder is moved on disk", await s.wait(10) { exists("Zone/e.md") } && !exists("Resources/e.md"))
            check("the list stays on its folder and the note that left it is closed", await s.wait(5) { noteSelection == nil } && sidebarSelection == .folder("Resources"))

            // a folder deleted goes with what is in it, and what the settings held for it; the sidebar and the note that were in it leave it
            updateState { $0.pins.append("Zone/c.md") }
            choose(.folder("Zone")); open(noteID: "Zone/c.md")
            _ = await s.wait(5) { noteSelection == "Zone/c.md" }
            trashFolder("Zone")
            let goneFromDisk = await s.wait(10) { !exists("Zone") }
            let goneFromTree = await s.wait(5) { !folderTree.map(\.id).contains("Zone") }
            check("a deleted folder is gone from the disk and from the sidebar", goneFromDisk && goneFromTree)
            check("and the settings that named its notes are gone", await s.wait(5) { !state.pins.contains("Zone/c.md") })
            check("the sidebar and the note have left it", await s.wait(5) { sidebarSelection != .folder("Zone") && !(noteSelection ?? "").hasPrefix("Zone/") })
            s.finish()
        }
    }

    /// `-devMoveTiming <folder> <into>` (with `-devWorkspace` on a disposable copy of a real workspace): how long a move takes from the
    /// drop to the end, and the longest the main thread was unresponsive meanwhile.
    func runMoveTimingScenario() {
        Task { @MainActor in
            let s = Scenario()
            let args = CommandLine.arguments
            guard let at = args.firstIndex(of: "-devMoveTiming"), at + 2 < args.count else { s.finish() }
            let folder = args[at + 1], parent = args[at + 2] == "-" ? "" : args[at + 2]
            _ = await s.wait(60) { !index.folders.isEmpty && !isIndexing }
            var worstGap = 0.0, running = true
            let watchdog = Task { @MainActor in
                var last = Date()
                while running { try? await Task.sleep(for: .milliseconds(5)); worstGap = max(worstGap, Date().timeIntervalSince(last) - 0.005); last = Date() }
            }
            let start = Date()
            moveFolder(folder, into: parent)
            let shownAt = Date().timeIntervalSince(start)
            _ = await s.wait(120) { pendingFolderMove == nil }
            let total = Date().timeIntervalSince(start)
            running = false; watchdog.cancel()
            check(s, "moved \(folder) into \(parent.isEmpty ? "top" : parent) with \(index.notes.count) notes: tree updated in \(Int(shownAt * 1000)) ms, done in \(Int(total * 1000)) ms, longest main-thread stall \(Int(worstGap * 1000)) ms", true)
            s.finish()
        }
    }

    private func check(_ s: Scenario, _ name: String, _ ok: Bool) { s.check(name, ok) }

    static func outlineViews(in view: NSView) -> [NSOutlineView] {
        (view as? NSOutlineView).map { [$0] } ?? view.subviews.flatMap(outlineViews(in:))
    }

    /// The note list's outline view: the rightmost of the windows' outline views (the sidebar's is left of it).
    static func noteListOutline() -> NSOutlineView? {
        NSApp.windows.compactMap { $0.contentView }.flatMap(outlineViews(in:)).max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }
}
#endif
