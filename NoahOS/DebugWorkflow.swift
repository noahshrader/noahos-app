#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devWorkflow` (with `-devWorkspace` on a disposable copy) drives search, pins, sort, new notes,
    /// rename with link updates, link following, trash and the daily note through the real store, inside the sandbox.
    func runWorkflowScenario() {
        Task { @MainActor in
            let s = Scenario()
            let check = s.check, wait = s.wait
            guard let root = workspaceURL, await wait(20, { index.notes.count > 2000 }) else { check("workspace indexed", false); s.finish() }
            let fm = FileManager.default
            func file(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
            func exists(_ path: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(path).path) }
            func make(_ path: String, _ text: String) {
                let url = root.appendingPathComponent(path)
                try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: url)
            }

            // search
            let listBefore = noteCount
            searchText = "design"
            check("search finds notes", await wait(5) { isSearching && searchResults.count > 100 })
            check("searching leaves the list behind the overlay alone", noteCount == listBefore)
            check("title matches come first", searchResults.first?.title.lowercased().contains("design") == true)
            searchText = "tensions"          // a word that is in note bodies, not titles
            check("body matches carry a snippet", await wait(5) { !snippets.isEmpty } && snippets.values.contains { $0.lowercased().contains("tensions") })
            searchText = "zzzz-not-in-any-note"
            check("no match shows nothing", await wait(5) { searchResults.isEmpty })
            searchText = ""
            check("clearing search clears the results and leaves the list", await wait(5) { !isSearching && searchResults.isEmpty && noteCount == listBefore })

            // pins and per-folder sort, saved beside the notes
            let pinned = "Meetings/Brit - Noah - impact analysis review.md"
            sidebarSelection = .folder("Meetings")
            togglePin(pinned)
            check("a pin is listed first", await wait(5) { noteGroups.first?.title == "Pinned" && noteGroups.first?.notes.map(\.id) == [pinned] })
            check("everything else is under a Notes section after it", noteGroups.map(\.title) == ["Pinned", "Notes"])
            settings.flush()
            check("the pin is saved in the workspace", file(".noahos/state.json")?.contains(pinned) == true)
            sort = .title
            sidebarSelection = .folder("Projects")
            check("another folder keeps its own sort", sort == .modified)
            sidebarSelection = .folder("Meetings")
            settings.flush()
            check("a folder remembers its sort", sort == .title && (try? WorkspaceStateFile.load(from: root))?.state.sort(forFolder: "Meetings") == .title)
            togglePin(pinned)
            check("unpinning removes the section", await wait(5) { noteGroups.first?.title != "Pinned" })
            sort = .modified

            // new note
            sidebarSelection = .folder("Meetings")
            newNote()
            check("new note is created in the open folder", await wait(10) { noteSelection == "Meetings/Untitled.md" && editor?.status == .ready } && exists("Meetings/Untitled.md"))
            editor?.textView?.insertText("x", replacementRange: NSRange(location: 0, length: 0))      // one with nothing in it is thrown away when left (`-devBlankNote`)
            newNote()
            check("a second one never overwrites", await wait(10) { noteSelection == "Meetings/Untitled 2.md" } && exists("Meetings/Untitled.md"))

            // rename keeps links working and pins following
            make("WF/Target.md", "self [[Target]]\n## H\n")
            make("WF/Linker.md", "see [[Target]] and [[Target#H|x]] and `[[Target]]`\n")
            await refreshIndex()
            check("backlinks are found", index.backlinks["WF/Target.md"] == ["WF/Linker.md"])
            togglePin("WF/Target.md")
            open(noteID: "WF/Target.md")
            check("the note opens", await wait(10) { editor?.noteID == "WF/Target.md" && editor?.status == .ready })
            beginRename("WF/Target.md")
            check("rename asks for a name", prompt == .rename(id: "WF/Target.md") && promptText == "Target")
            promptText = "Renamed"
            if let p = prompt { submit(p) }
            check("the file is renamed", await wait(10) { exists("WF/Renamed.md") && !exists("WF/Target.md") })
            check("links in other notes follow", await wait(10) { file("WF/Linker.md") == "see [[Renamed]] and [[Renamed#H|x]] and `[[Target]]`\n" })
            check("its own links follow", file("WF/Renamed.md") == "self [[Renamed]]\n## H\n")
            check("the pin follows the note", await wait(10) { state.pins.contains("WF/Renamed.md") && !state.pins.contains("WF/Target.md") })
            check("the open note follows", await wait(10) { noteSelection == "WF/Renamed.md" })
            beginRename("WF/Renamed.md"); promptText = "a/b"
            if let p = prompt { submit(p) }
            check("a bad name is refused with a reason", await wait(5) { errorMessage?.contains("can’t contain") == true } && exists("WF/Renamed.md"))
            errorMessage = nil

            // following links
            followLink(target: "Renamed", heading: nil, fromFolder: "WF")
            check("a link opens its note", await wait(10) { noteSelection == "WF/Renamed.md" })
            // links in the text are real system links
            open(noteID: "WF/Linker.md")
            let shown = await wait(10) { editor?.noteID == "WF/Linker.md" && editor?.textView?.string.hasPrefix("see [[Renamed]]") == true }
            if shown, let tv = editor?.textView, let storage = tv.textStorage {
                let text = tv.string as NSString
                let at = text.range(of: "[[Renamed]]").location + 2, inCode = text.range(of: "`[[Target]]`").location + 1
                let url = storage.attribute(.link, at: at, effectiveRange: nil) as? URL
                check("a wiki link carries a link attribute", url.flatMap(WikiLinkURL.parse)?.target == "Renamed")
                check("a link inside code is plain text", storage.attribute(.link, at: inCode, effectiveRange: nil) == nil)
                if let url { _ = tv.delegate?.textView?(tv, clickedOnLink: url, at: at) }
                check("clicking the link opens the note", await wait(10) { noteSelection == "WF/Renamed.md" })
                open(noteID: "WF/Linker.md")
                _ = await wait(10) { editor?.noteID == "WF/Linker.md" && editor?.textView?.string.hasPrefix("see [[Renamed]]") == true }
                editor?.textView?.setSelectedRange(NSRange(location: at + 2, length: 0))
                editor?.followLinkAtCaret()
                check("Open Link works from the caret", await wait(10) { noteSelection == "WF/Renamed.md" })
            } else { check("the linking note is shown", false) }

            make("WF/Headed.md", "intro\n## Plan\nbody\n")
            await refreshIndex()
            followLink(target: "Headed", heading: "Plan", fromFolder: "WF")
            check("a heading link scrolls to the heading", await wait(10) { editor?.noteID == "WF/Headed.md" && editor?.textView?.selectedRange().location == 6 })
            followLink(target: "Brand New", heading: nil, fromFolder: "WF")
            check("a missing link offers to create the note", prompt == .createLinked(name: "Brand New", folder: "WF"))
            if let p = prompt { submit(p) }
            check("…and creates it", await wait(10) { noteSelection == "WF/Brand New.md" && exists("WF/Brand New.md") })

            // trash
            togglePin("WF/Brand New.md")
            trash("WF/Brand New.md")
            check("trash removes the note and its pin, and moves on to another note", await wait(10) { !exists("WF/Brand New.md") && !state.pins.contains("WF/Brand New.md") && noteSelection != "WF/Brand New.md" })

            // daily note
            updateState { $0.dailyNote = DailyNoteSettings(template: "Resources/Templates/Day Template.md"); $0.goals.plannerFolder = "Daily Test" }
            let daily = state.dailyNotePath()
            openDailyNote()
            check("the daily note is made from the template", await wait(10) { noteSelection == daily } && file(daily) == file("Resources/Templates/Day Template.md"))
            openDailyNote()
            try? await Task.sleep(for: .milliseconds(500))
            let dailyFiles = ((try? fm.contentsOfDirectory(atPath: (root.appendingPathComponent(daily)).deletingLastPathComponent().path)) ?? []).count
            check("asking again opens it instead of making another", dailyFiles == 1 && noteSelection == daily)

            // a damaged settings file is set aside, not silently overwritten
            make(".noahos/state.json", "{ not json")
            open(root)
            check("a damaged state file is reported and kept", await wait(10) { notice?.contains("could not be read") == true } && ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(".noahos").path)) ?? []).contains { $0.hasPrefix("state.unreadable") })

            s.finish()
        }
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devSharedState` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md` and `Notes/B.md`) checks that the
    /// settings another device wrote to `.noahos/state.json` (a pin made on the phone) are taken up, that a change here and one there made
    /// at the same time both stay, and that the app's own unwritten changes and a file it cannot read are never replaced by them.
    func runSharedStateScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(20, { index.notes.count == 2 }) else { s.check("workspace indexed", false); s.finish() }
            let onDisk = { WorkspaceStateFile.onDisk(in: root) }

            try? WorkspaceStateFile.update(in: root) { $0.togglePin("Notes/A.md") }                         // the phone pins a note
            reload()
            s.check("a pin written by another device is shown", await s.wait(10) { state.pins == ["Notes/A.md"] })
            settings.flush()
            s.check("…and is not written back as a change of the app's own", onDisk()?.pins == ["Notes/A.md"])

            updateState { $0.togglePin("Notes/B.md") }                                                   // a change here, not yet in the file
            reload()
            await refreshIndex()
            s.check("a change not yet written is not replaced by the older file", state.pins == ["Notes/A.md", "Notes/B.md"])
            settings.flush()
            s.check("…and is written", await s.wait(10) { onDisk()?.pins == ["Notes/A.md", "Notes/B.md"] })

            try? WorkspaceStateFile.update(in: root) { $0.togglePin("Notes/A.md") }                         // the phone unpins the first
            reload()
            s.check("a pin taken away by another device goes", await s.wait(10) { state.pins == ["Notes/B.md"] })

            updateState { $0.togglePin("Notes/A.md") }                                                   // a change here …
            try? WorkspaceStateFile.update(in: root) { $0.setSort(.title, forFolder: "Notes") }              // … and the phone's, whichever is written first
            settings.flush()
            s.check("a change here and another device's are both in the file", await s.wait(10) {
                onDisk().map { $0.pins == ["Notes/B.md", "Notes/A.md"] && $0.sort(forFolder: "Notes") == .title } == true })
            reload()
            s.check("…and both are shown", await s.wait(10) { state.pins == ["Notes/B.md", "Notes/A.md"] && state.sort(forFolder: "Notes") == .title })
            updateState { $0.togglePin("Notes/A.md") }
            settings.flush()

            try? Data("{ not json".utf8).write(to: WorkspaceStateFile.url(in: root))
            reload()
            await refreshIndex()
            s.check("a file that cannot be read is not used, and is left as it is", state.pins == ["Notes/B.md"]
                    && (try? Data(contentsOf: WorkspaceStateFile.url(in: root))) == Data("{ not json".utf8))
            s.finish()
        }
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devRemember` (with `-devWorkspace` on a disposable workspace holding `Notes/A.md`, `Notes/B.md` and `Other/C.md`) checks
    /// that a workspace opens where it was left (the folder, and the note open in it), that it shows what it had when it was last scanned
    /// before it is scanned again, and that a place that is gone falls back to the first folder.
    func runRememberScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard let root = workspaceURL, await s.wait(20, { index.notes.count == 3 }) else { s.check("workspace indexed", false); s.finish() }
            let scanned = index
            WorkspaceSnapshot.save(scanned, for: root)
            WorkspaceSnapshot.flush()

            saveLastPlace()                                  // what the last step left to be kept is kept before this place is
            LastPlace(sidebar: .folder("Other"), note: "Other/C.md").save(for: root)
            open(root)
            // the snapshot is read off the main actor, and shown as soon as it is; it has no texts, which the scan that follows has
            s.check("a workspace shows what it had when it was last scanned, before it is scanned again", await s.waitClosely(5) { index.notes.count == 3 } && index.texts.isEmpty && isIndexing)
            s.check("…and is where it was left, with the note open", sidebarSelection == .folder("Other") && noteSelection == "Other/C.md")
            s.check("…and stays there when the scan comes", await s.wait(10) { !isIndexing } && sidebarSelection == .folder("Other") && noteSelection == "Other/C.md")

            noteSelection = "Other/C.md"
            sidebarSelection = .folder("Notes")
            noteSelection = "Notes/B.md"
            open(root)
            _ = await s.wait(5) { index.notes.count == 3 }
            s.check("where the person went since is where it opens", sidebarSelection == .folder("Notes") && noteSelection == "Notes/B.md")

            saveLastPlace()                                  // what the last step left to be kept is kept before this place is
            LastPlace(sidebar: .folder("Gone"), note: "Gone/X.md").save(for: root)
            open(root)
            s.check("a folder that is gone falls back to the first folder and its first note", await s.wait(10) { !isIndexing }
                    && sidebarSelection == .folder(firstFolderItem.map { if case .folder(let p) = $0 { p } else { "" } } ?? "") && noteSelection != nil && noteSelection != "Gone/X.md")

            saveLastPlace()                                  // what the last step left to be kept is kept before this place is
            LastPlace(sidebar: .folder("Other"), note: "Other/Missing.md").save(for: root)
            open(root)
            s.check("a note that is gone is replaced by the folder's first", await s.wait(10) { !isIndexing } && sidebarSelection == .folder("Other") && noteSelection == "Other/C.md")
            s.finish()
        }
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devFolds` (with `-devWorkspace` and `-devNote Notes/H.md` on a disposable workspace whose `Notes/H.md` is `## One`, two
    /// lines of text, a blank line, `## Two` and two more lines) checks that a chevron's click folds a heading and saves it with the
    /// workspace's settings, that a second click opens it, that a caret left in what is folded goes to the end of its heading, and that a
    /// caret that arrives in what is folded opens it.
    func runFoldScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false }),
                  let editor, let tv = editor.textView as? EditorNSTextView, let note = noteSelection else { s.check("editor became ready", false); s.finish() }
            let key = "2|One|0", text = tv.string as NSString
            let inFold = text.range(of: "line a").location, headingEnd = NSMaxRange(text.range(of: "## One"))

            tv.onToggleFold?(key)
            s.check("a click on the chevron folds the heading", editor.folds == [key])
            s.check("…and the workspace's settings have it", state.foldedHeadings(in: note) == [key])
            tv.onToggleFold?(key)
            s.check("a second click opens it", editor.folds.isEmpty && state.foldedHeadings(in: note).isEmpty)

            tv.setSelectedRange(NSRange(location: inFold, length: 0))
            tv.onToggleFold?(key)
            s.check("a caret left in what is folded goes to the end of its heading", tv.selectedRange() == NSRange(location: headingEnd, length: 0))

            tv.setSelectedRange(NSRange(location: inFold, length: 0))
            s.check("a caret that arrives in what is folded opens it", await s.wait(3) { editor.folds.isEmpty } && state.foldedHeadings(in: note).isEmpty)
            s.finish()
        }
    }
}
#endif
