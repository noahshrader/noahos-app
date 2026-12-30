#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devWindows` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md` and `Notes/B.md`) checks the
    /// notes that are open in windows of their own: a note has one window, each is saved with the others, a window follows its note
    /// when it is renamed and when its folder is moved, and closes when its note is trashed.
    func runWindowScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { index.notesByID["Notes/A.md"] != nil && index.notesByID["Notes/B.md"] != nil }) else { s.check("the workspace was read", false); s.finish() }
            guard let a = windowToken(for: "Notes/A.md"), let b = windowToken(for: "Notes/B.md") else { s.check("a window is made for a note", false); s.finish() }
            s.check("a note has one window", windowToken(for: "Notes/A.md") == a && a != b && windowEditors.count == 2)
            s.check("its editor loads the note", await s.wait(5) { windowEditors[a]?.status == .ready })
            s.check("every editor is counted: the two windows' and the main window's, which opened its folder's first note", openEditors.count == 3 && editor != nil)

            rename("Notes/A.md", to: "Renamed")
            s.check("a renamed note's window follows it", await s.wait(5) { windowEditors[a]?.noteID == "Notes/Renamed.md" })
            s.check("…with its editor loaded from the new file", await s.wait(5) { windowEditors[a]?.status == .ready })
            s.check("…and the other window is as it was", windowEditors[b]?.noteID == "Notes/B.md")

            await noteOperations.settled()               // a folder is not moved while a note is
            try? FileManager.default.createDirectory(at: workspaceURL!.appendingPathComponent("Archive"), withIntermediateDirectories: true)     // the folder to move into
            moveFolder("Notes", into: "Archive")
            s.check("a moved folder's notes' windows follow them", await s.wait(5) { windowEditors[a]?.noteID == "Archive/Notes/Renamed.md" && windowEditors[b]?.noteID == "Archive/Notes/B.md" })

            _ = await s.wait(5) { pendingFolderMove == nil }
            trash("Archive/Notes/B.md")
            s.check("a trashed note's window is closed", await s.wait(5) { windowEditors[b] == nil && windowEditors[a] != nil })
            closeWindow(a)
            s.check("a closed window lets go of its editor", windowEditors.isEmpty)

            // a window macOS brings back after a launch has its token, and the notes kept for the tokens (`LastPlace.windows`) say what it showed
            let gone = UUID()
            windowsToRestore = [a: "Archive/Notes/Renamed.md", gone: "Archive/Notes/Missing.md"]
            s.check("a window brought back is given its note again", restoreWindow(a) && windowEditors[a]?.noteID == "Archive/Notes/Renamed.md")
            s.check("…with its editor loaded", await s.wait(5) { windowEditors[a]?.status == .ready })
            s.check("a window whose note is gone, or that was not kept, is not given one", !restoreWindow(gone) && !restoreWindow(UUID()) && windowEditors.count == 1)
            s.check("a token is given its note once", windowsToRestore.isEmpty)

            // two windows for one token (one macOS brought back and one the app opened): the first shows the note, the second is refused, and its closing leaves the first's note open
            let first = UUID(), second = UUID()
            s.check("the first window for a token has it", claimWindow(a, as: first) && claimWindow(a, as: first))
            s.check("a second window for it does not", !claimWindow(a, as: second))
            releaseWindow(a, as: second)
            s.check("…and its closing leaves the note open", windowEditors[a] != nil)
            releaseWindow(a, as: first)
            s.check("the window that has the token lets go of the note when it closes", windowEditors[a] == nil && windowOwners[a] == nil)
            s.finish()
        }
    }

    /// Debug builds only. `-devNoteDoubleClick` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md`, `Notes/B.md`, `Notes/C.md` and `Notes/Sub/D.md`; the app must
    /// receive synthesized clicks, so not with the screen locked) double clicks rows of the real note list, as a person would: a note that is not selected,
    /// the one that is, one after another quickly, and checks that each opens the note in its own window the first time, and that a single click does not.
    func runNoteDoubleClickScenario() {
        Task { @MainActor in
            let s = Scenario()
            let ids = ["Notes/A.md", "Notes/B.md", "Notes/C.md"]
            guard await s.wait(15, { ids.allSatisfy { index.notesByID[$0] != nil } }) else { s.check("the workspace was read", false); s.finish() }
            sidebarSelection = .folder("Notes")
            _ = await s.wait(5) { noteGroups.flatMap(\.notes).count == 3 }
            try? await Task.sleep(for: .seconds(1))
            // the note list is the rightmost outline view
            guard let outline = NSApp.windows.compactMap({ $0.contentView }).flatMap(Self.outlineViews(in:))
                .max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }), let window = outline.window else {
                s.check("found the note list's outline view", false); s.finish()
            }
            /// Each note's row, found by what selecting it selects (SwiftUI draws the rows' text itself).
            var rowOf: [String: Int] = [:]
            for row in 0..<outline.numberOfRows {
                outline.selectRowIndexes([row], byExtendingSelection: false)
                try? await Task.sleep(for: .milliseconds(60))
                if let id = noteSelection, ids.contains(id), rowOf[id] == nil { rowOf[id] = row }
            }
            guard ids.allSatisfy({ rowOf[$0] != nil }) else { s.check("found each note's row", false); s.finish() }
            @MainActor func click(_ count: Int, on id: String) {
                let rect = outline.convert(outline.rect(ofRow: rowOf[id]!), to: nil)
                let point = NSPoint(x: rect.minX + 60, y: rect.midY)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                      context: nil, eventNumber: 0, clickCount: count, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                }
            }
            NSApp.activate()                         // launched from a shell the app is not in front, and a first click would only bring it there
            window.makeKeyAndOrderFront(nil)
            _ = await s.wait(3) { window.isKeyWindow }
            /// A double click as a hand makes one: the second click a little after the first.
            @MainActor func doubleClick(_ id: String) async { click(1, on: id); try? await Task.sleep(for: .milliseconds(120)); click(2, on: id) }
            @MainActor func hasWindow(_ id: String) -> Bool { windowEditors.values.contains { $0.noteID == id } }
            /// Closes the note windows as their close button does.
            @MainActor func closeWindows() async {
                for other in NSApp.windows where other.isVisible && other !== window { other.performClose(nil) }
                _ = await s.wait(3) { windowEditors.isEmpty && window.isKeyWindow }
            }

            noteSelection = "Notes/A.md"
            NSApp.activate(); _ = await s.wait(3) { NSApp.isActive && window.isKeyWindow }
            try? await Task.sleep(for: .milliseconds(500))
            click(1, on: "Notes/B.md")
            let selected = await s.wait(3) { noteSelection == "Notes/B.md" }
            try? await Task.sleep(for: .milliseconds(600))
            s.check("a single click selects a note and opens no window", selected && windowEditors.isEmpty)

            noteSelection = "Notes/A.md"
            try? await Task.sleep(for: .milliseconds(300))
            await doubleClick("Notes/C.md")
            s.check("a double click on a note that is not selected opens it in a window, the first time", await s.wait(2) { hasWindow("Notes/C.md") } && noteSelection == "Notes/C.md")
            s.check("…a window that is shown", await s.wait(2) { NSApp.windows.contains { $0.isVisible && $0 !== window } })
            await closeWindows()

            await doubleClick("Notes/C.md")
            s.check("a double click on the selected note opens it", await s.wait(2) { hasWindow("Notes/C.md") })
            await closeWindows()

            // a row that is not a note (the Folders heading, a folder) is not opened, and does not open the note that was selected
            if let heading = (0..<outline.numberOfRows).first(where: { !rowOf.values.contains($0) }) {
                noteSelection = "Notes/A.md"
                try? await Task.sleep(for: .milliseconds(300))
                let rect = outline.convert(outline.rect(ofRow: heading), to: nil)
                for count in 1...2 {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: rect.minX + 60, y: rect.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) { NSApp.postEvent(event, atStart: false) }
                    }
                    try? await Task.sleep(for: .milliseconds(120))
                }
                try? await Task.sleep(for: .milliseconds(600))
                s.check("a double click on a heading opens no window", windowEditors.isEmpty && noteSelection == "Notes/A.md")
            } else { s.check("the list has a heading row to try", false) }

            var opened = 0
            for round in 0..<6 {
                let id = ids[round % 3]
                NSApp.activate(); _ = await s.wait(2) { NSApp.isActive }
                await doubleClick(id)
                if await s.wait(2, { hasWindow(id) }) { opened += 1 }
                try? await Task.sleep(for: .milliseconds(500))
            }
            s.check("double clicks one after another on different notes each open their note (\(opened) of 6)", opened == 6)
            await closeWindows()

            // with another app in front, the first click of a double click only brings the window forward; the note is still the one opened
            try? await Task.sleep(for: .seconds(1))
            noteSelection = "Notes/A.md"
            NSApp.deactivate(); _ = await s.wait(2) { !NSApp.isActive }
            await doubleClick("Notes/B.md")
            s.check("a double click on a note while the app is not in front opens that note", await s.wait(2) { hasWindow("Notes/B.md") } && noteSelection == "Notes/B.md")
            NSApp.activate()
            await closeWindows()
            s.finish()
        }
    }
}
#endif
