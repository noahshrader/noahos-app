#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devBench` (with `-devWorkspace` on a folder that is empty or not there: `BenchWorkspace` makes about 2,000 notes in it, the same
    /// every time) times what the person waits for, from the call to the moment its result is what the screen shows, three times each, and
    /// prints `BENCH` lines (median, worst, and the longest the main thread did not answer meanwhile) to stderr. They are the figures in
    /// `AUDIT-PLAN.md`: build with `SWIFT_OPTIMIZATION_LEVEL=-O` so that they are not those of an unoptimised build.
    func runBenchScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(180, { index.notes.count >= 1500 && !isIndexing }) else { s.check("the benchmark workspace was read", false); s.finish() }
            let clock = ContinuousClock()
            func milliseconds(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
            @MainActor func until(_ done: () -> Bool) async -> Bool { await s.waitClosely(60, done) }
            /// How long the main thread went without answering: a tick every millisecond, and the worst gap between two.
            final class Watchdog { var worst = 0.0; var running = true }
            /// `setup` is what is done before, and not timed (opening the note that is then renamed).
            func measure(_ name: String, runs: Int = 3, setup: ((Int) async -> Void)? = nil, _ action: (Int) async -> Bool) async {
                var times: [Double] = [], stall = 0.0, ok = true
                for run in 0..<runs {
                    await setup?(run)
                    let dog = Watchdog()
                    let watch = Task { @MainActor in
                        var last = clock.now
                        while dog.running { try? await Task.sleep(for: .milliseconds(1)); let now = clock.now; dog.worst = max(dog.worst, milliseconds(now - last) - 1); last = now }
                    }
                    let start = clock.now
                    ok = await action(run) && ok
                    times.append(milliseconds(clock.now - start))
                    dog.running = false; watch.cancel()
                    stall = max(stall, dog.worst)
                    try? await Task.sleep(for: .milliseconds(400))      // let the scans the watcher asks for settle, so one run does not pay for the last
                }
                let sorted = times.sorted()
                FileHandle.standardError.write(Data(String(format: "BENCH %@: median %.0f ms, worst %.0f ms, longest main-thread stall %.0f ms (%d runs%@)\n",
                                                           name, sorted[sorted.count / 2], sorted.last ?? 0, stall, runs, ok ? "" : ", NOT FINISHED").utf8))
            }
            let notes = index.notes.count
            FileHandle.standardError.write(Data("BENCH workspace: \(notes) notes, \(index.folders.paths.count) folders, \(state.pins.count) pins\n".utf8))

            // opening the workspace, from the call: how long the call itself takes (it blocks the main thread), when the notes are shown, and when the scan is done
            @MainActor func opening(_ name: String, remembering: Bool) async {
                let start = clock.now
                open(root, remembering: remembering)
                let blocked = milliseconds(clock.now - start)
                _ = await until { index.notes.count >= 1500 }
                let shown = milliseconds(clock.now - start)
                _ = await until { !isIndexing }
                let scanned = milliseconds(clock.now - start)
                FileHandle.standardError.write(Data(String(format: "BENCH open workspace, %@: call returns after %.0f ms, notes shown after %.0f ms, scan finished after %.0f ms\n", name, blocked, shown, scanned).utf8))
                snapshots.flush()      // the snapshot is written on a quiet timer, and opening the workspace again would drop the write that is waiting
                try? await Task.sleep(for: .seconds(1))
            }
            await opening("cold (no snapshot)", remembering: false)
            await opening("first time with a snapshot (saves it)", remembering: true)
            await opening("with a snapshot", remembering: true)

            // folders and notes
            let folders = ["Areas/Health", "Projects/Alpha", "Meetings", "Resources/Reading", "Archives/2024"]
            await measure("switch folder, until its list shows", runs: folders.count) { i in sidebarSelection = .folder(folders[i]); return !noteGroups.isEmpty }
            // the lists, as the main thread does them: what the person waits on for a place with every note in it, a sort, a pin, a folder opened in the sidebar
            await measure("switch to every note (2,000), until its list shows", runs: 5) { i in
                sidebarSelection = .folder(folders[i]); sidebarSelection = .allNotes; return noteGroups.count > 1
            }
            await measure("change the sort of every note, by title (the way it runs)", runs: 6) { i in updateState { $0.setSort(i.isMultiple(of: 2) ? .title : .titleDescending, for: .allNotes) }; return !noteGroups.isEmpty }
            await measure("change the sort of every note, by date (the way it runs)", runs: 6) { i in updateState { $0.setSort(i.isMultiple(of: 2) ? .modified : .modifiedAscending, for: .allNotes) }; return !noteGroups.isEmpty }
            await measure("open and close a folder in the sidebar (the list does not change)", runs: 6) { i in updateState { $0.setExpanded("Projects", i.isMultiple(of: 2)) }; return true }
            await measure("pin and unpin a note", runs: 6) { i in togglePin(index.notes[40].id); return true }
            sidebarSelection = .folder("Areas/Health")
            let listed = noteGroups.flatMap(\.notes).map(\.id)
            guard listed.count >= 12 else { s.check("the folder has notes to work on", false); s.finish() }
            await measure("switch note, until its text is shown", runs: 5) { i in
                noteSelection = listed[i]
                return await until { editorShows(listed[i]) }
            }

            await measure("new note, until it is open") { i in
                let name = "Bench new \(i)", id = "Areas/Health/\(name).md"
                newNote(title: name)
                return await until { noteSelection == id && noteGroups.contains { $0.notes.contains { $0.id == id } } }
            }
            @MainActor func opening(_ id: String) async { noteSelection = id; _ = await until { editorShows(id) } }
            await measure("rename note, until it shows under its new name", setup: { await opening(listed[5 + $0]) }) { i in
                let id = listed[5 + i], new = "Areas/Health/Bench renamed \(i).md"
                rename(id, to: "Bench renamed \(i)")
                return await until { noteSelection == new && editor?.noteID == new && noteGroups.contains { $0.notes.contains { $0.id == new } } }
            }
            await measure("trash note, until it has left the list", setup: { await opening(listed[8 + $0]) }) { i in
                let id = listed[8 + i]
                trash(id)
                return await until { !noteGroups.contains { $0.notes.contains { $0.id == id } } }
            }
            sidebarSelection = .allNotes
            await measure("move note into another folder, until the index has it there", setup: { await opening(listed[2 + $0]) }) { i in
                let id = listed[2 + i], new = "Archives/2023/" + (id as NSString).lastPathComponent
                moveNote(id, into: "Archives/2023")
                return await until { index.notesByID[new] != nil && index.notesByID[id] == nil && noteSelection == new }
            }
            s.finish()
        }
    }
}
#endif
