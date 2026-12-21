#if DEBUG
import AppKit

extension VaultStore {
    /// Debug builds only. `-devChanges` (with `-devVault` on a folder that is empty or not there: `BenchVault` makes 240 notes in it) checks what
    /// `AUDIT-PLAN.md` Phase 2 says: typing in a note, and another device changing, making or removing notes, or changing the settings, reach the
    /// lists without a scan of the vault, and a change that only a scan can account for (a file that is not a note) still scans.
    func runChangesScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = vaultURL, await s.wait(60, { index.notes.count >= 200 && !isIndexing }) else { s.check("the vault was read", false); s.finish() }
            let fm = FileManager.default
            func file(_ id: String) -> URL { root.appendingPathComponent(id) }
            func text(_ id: String) -> String? { try? String(contentsOf: file(id), encoding: .utf8) }
            let folder = "Areas/Health"
            sidebarSelection = .folder(folder)
            let notes = noteGroups.flatMap(\.notes).map(\.id).filter { !isPinned($0) }
            guard notes.count >= 4 else { s.check("the folder has notes to work on", false); s.finish() }
            let (typed, other, gone) = (notes[0], notes[1], notes[2])

            noteSelection = typed
            s.check("the note opened", await s.wait(10) { editor?.noteID == typed && editor?.status == .ready && editor?.textView?.string.isEmpty == false })
            _ = await s.wait(10) { !isIndexing }
            try? await Task.sleep(for: .seconds(2))              // the scans the watcher asked for while the vault was made have settled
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
            FileHandle.standardError.write(Data("CHANGES scans of the vault started while typing for 5.6 s and the 2.5 s after: \(scansStarted - scans)\n".utf8))
            s.check("typing for several seconds caused no scan of the vault", scansStarted == scans)

            // another device: a note changed, one made, one removed
            try? Data("Changed elsewhere. See [[\(FolderPath.noteTitle(of: typed))]] #elsewhere\n".utf8).write(to: file(other))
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
            _ = try? VaultStateFile.update(in: root) { $0.pins.append(pin) }
            s.check("a pin made elsewhere is taken up", await s.wait(5) { isPinned(pin) })
            s.check("…without a scan", scansStarted == scans)

            // what only a scan can account for
            try? fm.createDirectory(at: file("_attachments"), withIntermediateDirectories: true)
            try? Data("x".utf8).write(to: file("_attachments/new.png"))
            s.check("a file that is not a note is scanned for", await s.wait(5) { index.attachmentPaths.values.contains("_attachments/new.png") && scansStarted > scans })
            s.finish()
        }
    }
}
#endif
