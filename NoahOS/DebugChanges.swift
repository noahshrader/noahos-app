#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devChanges` (with `-devWorkspace` on a folder that is empty or not there: `BenchWorkspace` makes 240 notes in it) checks what
    /// `AUDIT-PLAN.md` Phase 2 says: typing in a note, and another device changing, making or removing notes, or changing the settings, reach the
    /// lists without a scan of the workspace, and a change that only a scan can account for (a file that is not a note) still scans.
    func runChangesScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(60, { index.notes.count >= 200 && !isIndexing }) else { s.check("the workspace was read", false); s.finish() }
            let fm = FileManager.default
            func file(_ id: String) -> URL { root.appendingPathComponent(id) }
            func text(_ id: String) -> String? { try? String(contentsOf: file(id), encoding: .utf8) }
            let folder = "Areas/Health"
            sidebarSelection = .folder(folder)
            let notes = noteGroups.flatMap(\.notes).map(\.id).filter { !isPinned($0) }
            guard notes.count >= 4 else { s.check("the folder has notes to work on", false); s.finish() }
            let (typed, other, gone) = (notes[0], notes[1], notes[2])

            noteSelection = typed
            s.check("the note opened", await s.wait(10) { editorShows(typed) })
            _ = await s.wait(10) { !isIndexing }
            try? await Task.sleep(for: .seconds(2))              // the scans the watcher asked for while the workspace was made have settled
            let scans = scansStarted

            // typing: the autosave writes the note every second or so, and the lists show it, with no scan
            let before = index.notesByID[typed]
            for i in 0..<14 {
                guard let editor, editor.textView != nil else { break }
                editor.apply(TextEdit(range: NSRange(location: 0, length: 0), replacement: "typed\(i) ", selection: NSRange(location: 0, length: 0)))
                try? await Task.sleep(for: .milliseconds(400))
            }
            s.check("what is typed reaches the file", await s.wait(10) { text(typed)?.contains("typed13 ") == true })
            s.check("…and the lists, from the save and not from a scan", await s.wait(5) { index.texts[typed]?.contains("typed13 ") == true && index.notesByID[typed] != before })
            try? await Task.sleep(for: .seconds(2.5))             // and what the watcher says of those saves
            FileHandle.standardError.write(Data("CHANGES scans of the workspace started while typing for 5.6 s and the 2.5 s after: \(scansStarted - scans)\n".utf8))
            s.check("typing for several seconds caused no scan of the workspace", scansStarted == scans)

            // another device: a note changed, one made, one removed
            try? Data("Changed elsewhere. See [[\(NotePath.title(of: typed))]] #elsewhere\n".utf8).write(to: file(other))
            try? Data("Made elsewhere. #elsewhere\n".utf8).write(to: file("\(folder)/Made elsewhere.md"))
            try? fm.removeItem(at: file(gone))
            s.check("a note changed elsewhere shows as changed", await s.wait(5) { index.texts[other]?.contains("Changed elsewhere") == true })
            s.check("…with its tags and links", index.tags.contains { $0.name == "elsewhere" && $0.count == 2 } && index.backlinks[typed]?.contains(other) == true)
            s.check("a note made elsewhere is listed", await s.wait(5) { index.notesByID["\(folder)/Made elsewhere.md"] != nil })
            s.check("a note removed elsewhere is gone", await s.wait(5) { index.notesByID[gone] == nil })
            s.check("…with none of that needing a scan", scansStarted == scans)
            s.check("…and the lists agree with the disk", await s.wait(5) {
                Set(index.notes.map(\.id)).isSuperset(of: ["\(folder)/Made elsewhere.md"]) && !index.notes.map(\.id).contains(gone)
            })

            // the settings: a pin made on the phone
            let pin = notes[3]
            _ = try? WorkspaceStateFile.update(in: root) { $0.pins.append(pin) }
            s.check("a pin made elsewhere is taken up", await s.wait(5) { isPinned(pin) })
            s.check("…without a scan", scansStarted == scans)

            // the lists are made again only when what they are made of has changed, and a row is drawn again only when what it shows has
            _ = await s.wait(5) { !isIndexing }
            try? await Task.sleep(for: .seconds(1))
            var made = lists.madeCount
            setFolderExpanded("Projects", !isFolderExpanded("Projects")); setFolderExpanded("Projects", !isFolderExpanded("Projects"))
            s.check("a folder opened or closed in the sidebar does not make the list again", lists.madeCount == made)
            togglePin(other); togglePin(other)
            s.check("a pin does", lists.madeCount == made + 2)
            made = lists.madeCount
            let (started, drawnBeforeScans) = (scansStarted, DebugRows.drawn)
            reload()
            s.check("a scan of a workspace that has not changed is shown", await s.wait(10) { scansStarted > started && !isIndexing })
            made = lists.madeCount      // a note made elsewhere was put last by the patch and is where the scan finds it: that list comes out the same, once
            reload()
            s.check("…a second one makes no list again", await s.wait(10) { scansStarted > started + 1 && !isIndexing } && lists.madeCount == made)
            try? await Task.sleep(for: .seconds(0.5))
            s.check("…and neither draws a row again", DebugRows.drawn == drawnBeforeScans)
            let drawn = DebugRows.drawn
            try? Data("Changed once more. #elsewhere\n".utf8).write(to: file(other))
            s.check("a note changed again shows as changed", await s.wait(5) { index.texts[other]?.contains("once more") == true })
            try? await Task.sleep(for: .seconds(1))
            FileHandle.standardError.write(Data("CHANGES rows drawn again for one note changed in a list of \(noteGroups.flatMap(\.notes).count): \(DebugRows.drawn - drawn)\n".utf8))
            s.check("one note changed draws its row again and the others not", (1...2).contains(DebugRows.drawn - drawn))

            // what only a scan can account for
            try? fm.createDirectory(at: file("_attachments"), withIntermediateDirectories: true)
            try? Data("x".utf8).write(to: file("_attachments/new.png"))
            s.check("a file that is not a note is scanned for", await s.wait(5) { index.attachmentPaths.values.contains("_attachments/new.png") && scansStarted > scans })
            s.finish()
        }
    }
}

/// Debug builds: how many times the body of a note's row has been evaluated (the scenarios ask how many rows a change draws again).
@MainActor enum DebugRows { static var drawn = 0 }
#endif
