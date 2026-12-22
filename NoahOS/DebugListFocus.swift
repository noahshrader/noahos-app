#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devListFocus` (with `-devVault` on a disposable vault, inside the app's container, holding `Notes/A.md`, `Notes/B.md`, `Notes/C.md` and `Other/D.md`) clicks
    /// notes in the list and a folder in the sidebar, from the note's text, and checks that the keyboard leaves the text: a note chosen is only selected, with no caret. It writes the
    /// window's picture for each state (the list's selection, the Progress row's too, is the accent while the text has no keyboard, gray once it has) to the container's `tmp`: the pictures are
    /// looked at, not checked. The vault also holds `Planner/2026 Development Plan.md`, for the Progress picture.
    func runListFocusScenario() {
        Task { @MainActor in
            let s = Scenario()
            let ids = ["Notes/A.md", "Notes/B.md", "Notes/C.md"]
            guard await s.wait(15, { ids.allSatisfy { index.notesByID[$0] != nil } && index.notesByID["Other/D.md"] != nil }) else { s.check("the vault was read", false); s.finish() }
            sidebarSelection = .folder("Notes")
            _ = await s.wait(5) { noteGroups.flatMap(\.notes).count == 3 }
            try? await Task.sleep(for: .seconds(1))
            let outlines = NSApp.windows.compactMap { $0.contentView }.flatMap(Self.outlineViews(in:))
            guard let list = outlines.max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }), let window = list.window else {
                s.check("found the note list's outline view", false); s.finish()
            }
            var rowOf: [String: Int] = [:]
            for row in 0..<list.numberOfRows {
                list.selectRowIndexes([row], byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(60))
                if let id = noteSelection, ids.contains(id), rowOf[id] == nil { rowOf[id] = row }
            }
            guard ids.allSatisfy({ rowOf[$0] != nil }) else { s.check("found each note's row", false); s.finish() }
            @MainActor func click(_ id: String) {
                let rect = list.convert(list.rect(ofRow: rowOf[id]!), to: nil)
                let point = NSPoint(x: rect.minX + 60, y: rect.midY)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
            }
            /// Writes the window's picture to the app's tmp folder, as `name`.png, for looking at the highlight in each state.
            @MainActor func snap(_ name: String) {
                guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")) }
            }
            @MainActor func where_() -> String { window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil" }
            @MainActor func inText() -> Bool { editor?.textView != nil && window.firstResponder === editor?.textView }
            NSApp.activate(); window.makeKeyAndOrderFront(nil)
            _ = await s.wait(3) { NSApp.isActive && window.isKeyWindow }

            noteSelection = "Notes/A.md"
            _ = await s.wait(5) { editorShows("Notes/A.md") }
            try? await Task.sleep(for: .milliseconds(500))
            click("Notes/B.md")
            if !(await s.wait(2) { noteSelection == "Notes/B.md" }) { click("Notes/B.md") }      // a first click may only bring the app to the front
            _ = await s.wait(3) { noteSelection == "Notes/B.md" }
            _ = await s.wait(5) { editorShows("Notes/B.md") }
            try? await Task.sleep(for: .milliseconds(500))
            snap("1-list-has-keyboard")
            s.check("a click on a note in the list selects it and the keyboard is not in its text (\(where_()), selected \(noteSelection ?? "none"))", noteSelection == "Notes/B.md" && !inText())

            window.makeFirstResponder(editor?.textView); try? await Task.sleep(for: .milliseconds(300)); snap("2-text-has-keyboard")
            // the person clicks into the note: the keyboard is in its text; then a note in the list is clicked
            window.makeFirstResponder(editor?.textView)
            s.check("clicking into the text puts the keyboard there (\(where_()), selected \(noteSelection ?? "none"))", inText())
            click("Notes/C.md")
            _ = await s.wait(3) { noteSelection == "Notes/C.md" }
            _ = await s.wait(5) { editorShows("Notes/C.md") }
            try? await Task.sleep(for: .milliseconds(500))
            s.check("a click on another note in the list, from the text, leaves the text without the keyboard (\(where_()), selected \(noteSelection ?? "none"))", noteSelection == "Notes/C.md" && !inText())

            // the same from the text, but a folder is clicked in the sidebar (its rows are found by what selecting them selects)
            guard let sidebar = outlines.min(by: { ($0.convert($0.bounds, to: nil).minX, -$0.numberOfRows) < ($1.convert($1.bounds, to: nil).minX, -$1.numberOfRows) }) else {
                s.check("found the sidebar's outline view", false); s.finish()
            }
            var folderRow: Int?
            for row in 0..<sidebar.numberOfRows {
                sidebar.selectRowIndexes([row], byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(60))
                if sidebarSelection == .folder("Other") { folderRow = row; break }
            }
            guard let folderRow else { s.check("found the Other folder's row", false); s.finish() }
            sidebarSelection = .folder("Notes"); noteSelection = "Notes/C.md"
            _ = await s.wait(5) { editorShows("Notes/C.md") }
            try? await Task.sleep(for: .milliseconds(500))
            window.makeFirstResponder(editor?.textView)
            s.check("the keyboard is in the text again (\(where_()))", inText())
            let rect = sidebar.convert(sidebar.rect(ofRow: folderRow), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.minX + 60, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(event, atStart: false) }
            }
            _ = await s.wait(3) { noteSelection == "Other/D.md" }
            _ = await s.wait(5) { editorShows("Other/D.md") }
            try? await Task.sleep(for: .milliseconds(500))
            snap("3-sidebar-has-keyboard")
            s.check("a click on a folder in the sidebar opens its first note without the keyboard in its text (\(where_()), selected \(noteSelection ?? "none"))", noteSelection == "Other/D.md" && !inText())
            // Progress, a page and not a note, is selected in the same accent (the vault has a `Planner` folder; the picture is what is checked)
            updateState { $0.dailyNote.enabled = true }
            if state.isPlanner(.folder("Planner")) {
                sidebarSelection = .folder("Planner"); showProgress()
                try? await Task.sleep(for: .seconds(1))
                snap("4-progress")
            }
            s.finish()
        }
    }
}
#endif
