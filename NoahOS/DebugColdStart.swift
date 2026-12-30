#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devLaunch` (with `-devWorkspace` on a folder that is empty or not there: `BenchWorkspace` makes 240 notes in it) checks what
    /// `AUDIT-PLAN.md` Phase 3 says: a workspace opens showing the settings the last scan kept, and the settings file is read behind them (a change
    /// made before it is read is made again over it, and nothing is written over what it holds); and a note that is in the lists shows its text
    /// on the first frame, with the file read behind it.
    func runLaunchScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(60, { index.notes.count >= 200 && !isIndexing }) else { s.check("the workspace was read", false); s.finish() }
            let ids = index.notes.map(\.id).sorted()
            guard ids.count >= 6 else { s.check("the workspace has notes", false); s.finish() }
            let (cached, inFile, madeMeanwhile) = (ids[0], ids[1], ids[2])
            func file(_ id: String) -> URL { root.appendingPathComponent(id) }

            // the settings: the cache first, the file behind it
            var shown = WorkspaceState(); shown.pins = [cached]
            WorkspaceSnapshot.saveSettings(shown, for: root)
            WorkspaceSnapshot.flush()
            _ = try? WorkspaceStateFile.update(in: root) { $0.pins = [inFile] }
            open(root, remembering: true)
            s.check("a workspace opens with the settings the last scan kept, before the file is read", settings.isLoading && isPinned(cached) && !isPinned(inFile))
            togglePin(madeMeanwhile)
            s.check("a pin made before the file is read shows", isPinned(madeMeanwhile))
            s.check("…then the file's settings replace the copy", await s.wait(10) { !settings.isLoading && isPinned(inFile) && !isPinned(cached) })
            s.check("…and the pin made meanwhile is made again over them", isPinned(madeMeanwhile))
            s.check("…and saved with them", await s.wait(10) { (try? WorkspaceStateFile.load(from: root))?.state.pins.sorted() == [inFile, madeMeanwhile].sorted() })

            // with no change meanwhile nothing is written back
            let written = (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(".noahos/state.json").path)[.modificationDate]) as? Date
            open(root, remembering: true)
            s.check("…a reopened workspace is shown the copy", settings.isLoading)
            _ = await s.wait(10) { !settings.isLoading }
            try? await Task.sleep(for: .seconds(1.5))
            let after = (try? FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(".noahos/state.json").path)[.modificationDate]) as? Date
            s.check("what was read is not written back", written == after)

            // a note in the lists is shown with its text on the first frame
            guard await s.wait(30, { !isIndexing }) else { s.check("the workspace was scanned again", false); s.finish() }
            let (a, b) = (ids[3], ids[4])
            noteSelection = a
            if let editor, editor.noteID == a {
                s.check("a note in the lists shows its text at once", editor.status == .ready && editor.text == index.texts[a] && editor.loadCount == 1)
                try? await Task.sleep(for: .milliseconds(400))
                s.check("…and the file read behind it changes nothing", editor.loadCount == 1 && editor.status == .ready && !editor.changedOnDisk)
            } else { s.check("the note opened", false) }

            // …and when the file is not what the lists have, the text it has replaces it
            try? Data("Written elsewhere, not yet seen by the lists.\n".utf8).write(to: file(b))
            noteSelection = b
            if let editor, editor.noteID == b {
                s.check("a note that changed on disk first shows what the lists have", editor.text == index.texts[b] && editor.text != "Written elsewhere, not yet seen by the lists.\n")
            } else { s.check("the changed note opened", false) }
            s.check("…then what the file has", await s.wait(10) { editor?.noteID == b && editor?.text == "Written elsewhere, not yet seen by the lists.\n" })
            s.finish()
        }
    }
}
#endif
