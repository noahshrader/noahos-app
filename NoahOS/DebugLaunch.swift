#if DEBUG
import AppKit

extension NSWindow {
    /// Debug builds only. The window's picture, as `<name>.png` in the app's `tmp` folder (inside its container, which is where a sandboxed app can write).
    func writeDebugPicture(named name: String) {
        guard let view = contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")) }
    }
}

extension WorkspaceStore {
    /// Debug builds only. `-devWorkspace <path>` opens a folder without the picker (for UI checks and screenshots);
    /// `-devNote <relative path>` also selects a note, `-devSearch <text>` searches. Compiled out of Release builds.
    func openDebugLaunchWorkspace() -> Bool {
        let args = CommandLine.arguments
        guard let path = LaunchArguments.value(after: "-devWorkspace") else { return false }
        BenchWorkspace.generateIfRequested(at: URL(fileURLWithPath: path))
        open(URL(fileURLWithPath: path), remembering: false)
        noteSelection = LaunchArguments.value(after: "-devNote")
        if let folder = LaunchArguments.value(after: "-devFolder") {      // clicked in the sidebar once the workspace has been read
            Task {
                try? await Task.sleep(for: .seconds(3))
                choose(.folder(folder))
                if args.contains("-devHome") { showHome() }      // Home, in the place of the list and the note
                if args.contains("-devFeedPage") { showFeed() }      // the Feed, in the same place
            }
        }
        if let query = LaunchArguments.value(after: "-devSearch") { searchText = query; presentSearch() }
        if let points = LaunchArguments.value(after: "-devScroll").flatMap(Double.init) { scrollDebugScrollViews(by: points) }
        if let raw = LaunchArguments.value(after: "-devThemeSwitch"), let theme = Theme(rawValue: raw) {      // the theme changed while the window is up, as Settings changes it
            Task { try? await Task.sleep(for: .seconds(Double(LaunchArguments.value(after: "-devThemeSwitchAfter") ?? "") ?? 5)); updateState { $0.theme = theme } }
        }
        if let name = LaunchArguments.value(after: "-devSnapshot") { writeDebugSnapshot(named: name, after: Double(LaunchArguments.value(after: "-devSnapshotAfter") ?? "") ?? 8) }
        return true
    }

    /// Debug builds only. `-devThemeSwitch <theme>` (`standard`, `noahshrader`) sets the workspace's theme after `-devThemeSwitchAfter` seconds (5), to see a window change theme.
    /// `-devSnapshot <name>` writes the biggest window's picture to the app's `tmp` folder as `<name>.png` once the window is up (`-devSnapshotAfter <seconds>`,
    /// 8 by default) and quits: the picture is the app's own, so nothing else on the screen is in it, and it needs no permission.
    private func writeDebugSnapshot(named name: String, after seconds: Double) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            for _ in 0..<60 {   // a window that is not up yet is waited for
                let windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
                if let biggest = windows.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                    NSApp.activate(ignoringOtherApps: true)      // a window that is not in front is drawn dimmed
                    biggest.makeKeyAndOrderFront(nil)
                    try? await Task.sleep(for: .seconds(1))
                    biggest.writeDebugPicture(named: name)
                    break
                }
                try? await Task.sleep(for: .seconds(1))
            }
            NSApp.terminate(nil)
        }
    }

    /// Debug builds only. `-devScroll <points>` scrolls the open note and the note list down by that much once the window is
    /// up, since a screenshot cannot scroll them.
    private func scrollDebugScrollViews(by points: Double) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            func visit(_ view: NSView) {
                if let scroll = view as? NSScrollView, scroll.documentView != nil, scroll.frame.width > 250 {
                    let top = -scroll.contentInsets.top
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: top + points))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                view.subviews.forEach(visit)
            }
            NSApp.windows.compactMap(\.contentView).forEach(visit)
        }
    }

    /// Debug builds: the note `id` (the open one when nil) is open, and its text view, in a window, shows its text: what a person could type into.
    func editorShows(_ id: String? = nil) -> Bool {
        guard let editor, id == nil || editor.noteID == id else { return false }
        return editor.status == .ready && editor.textView?.string.isEmpty == false && editor.textView?.window != nil
    }

    /// Debug builds only. `-devScenario` drives the real editor (and its real NSTextView) through edit, format, save, autosave,
    /// undo, conflict, external-change and deletion cases inside the sandbox, prints PASS/FAIL lines to stderr, and exits.
    /// Run it with `-devWorkspace` and `-devNote` pointing at a disposable copy: it overwrites that note.
    func runDebugScenarioIfRequested() {
        if CommandLine.arguments.contains("-devWorkflow") { runWorkflowScenario(); return }
        if CommandLine.arguments.contains("-devBlankNote") { runBlankNoteScenario(); return }
        if CommandLine.arguments.contains("-devNewFolder") { runNewFolderScenario(); return }
        if CommandLine.arguments.contains("-devScrollPerf") { runScrollPerfScenario(); return }
        if CommandLine.arguments.contains("-devBench") { runBenchScenario(); return }
        if CommandLine.arguments.contains("-devTyping") { runTypingScenario(); return }
        if CommandLine.arguments.contains("-devSequences") { runSequenceScenario(); return }
        if CommandLine.arguments.contains("-devChanges") { runChangesScenario(); return }
        if CommandLine.arguments.contains("-devLaunch") { runLaunchScenario(); return }
        if CommandLine.arguments.contains("-devTrafficLights") { runTrafficLightScenario(); return }
        if CommandLine.arguments.contains("-devSharedState") { runSharedStateScenario(); return }
        if CommandLine.arguments.contains("-devRemember") { runRememberScenario(); return }
        if CommandLine.arguments.contains("-devFolds") { runFoldScenario(); return }
        if CommandLine.arguments.contains("-devPreview") { runPreviewScenario(); return }
        if CommandLine.arguments.contains("-devSidebar") { runSidebarScenario(); return }
        if CommandLine.arguments.contains("-devMarkers") { runMarkerScenario(); return }
        if CommandLine.arguments.contains("-devEmbeds") { runEmbedScenario(); return }
        if CommandLine.arguments.contains("-devClicks") { runClickScenario(); return }
        if CommandLine.arguments.contains("-devCodeBlocks") { runCodeBlockScenario(); return }
        if CommandLine.arguments.contains("-devFolderTrail") { runFolderTrailScenario(); return }
        if CommandLine.arguments.contains("-devCloud") { runCloudScenario(); return }
        if CommandLine.arguments.contains("-devCareer") { runCareerScenario(); return }
        if CommandLine.arguments.contains("-devCareerCards") { CareerModel.renderCards(); return }
        if CommandLine.arguments.contains("-devCareerRoles") { CareerModel.runRolesScenario(store: self); return }
        if CommandLine.arguments.contains("-devTags") { runTagScenario(); return }
        if CommandLine.arguments.contains("-devWindows") { runWindowScenario(); return }
        if CommandLine.arguments.contains("-devMenus") { runMenuScenario(); return }
        if CommandLine.arguments.contains("-devTopStrip") { runTopStripScenario(); return }
        if CommandLine.arguments.contains("-devNoteDoubleClick") { runNoteDoubleClickScenario(); return }
        if CommandLine.arguments.contains("-devListFocus") { runListFocusScenario(); return }
        if CommandLine.arguments.contains("-devFolderRowClick") { runFolderRowClickScenario(); return }
        if CommandLine.arguments.contains("-devProperties") { runPropertiesScenario(); return }
        if CommandLine.arguments.contains("-devGoals") { runGoalsScenario(); return }
        if CommandLine.arguments.contains("-devFeed") { runFeedScenario(); return }
        if CommandLine.arguments.contains("-devDailies") { runDailiesScenario(); return }
        if CommandLine.arguments.contains("-devLinks") { runLinkScenario(); return }
        if CommandLine.arguments.contains("-devInline") { runInlineScenario(); return }
        if CommandLine.arguments.contains("-devCleanup") { runCleanupScenario(); return }
        if CommandLine.arguments.contains("-devBottom") { runBottomScenario(); return }
        if CommandLine.arguments.contains("-devTables") { runTablesScenario(); return }
        if CommandLine.arguments.contains("-devMermaid") { runMermaidScenario(); return }
        if CommandLine.arguments.contains("-devExportPDF") { runExportPDFScenario(); return }
        if CommandLine.arguments.contains("-devHitTest") { runHitTestScenario(); return }
        if CommandLine.arguments.contains("-devMoveTiming") { runMoveTimingScenario(); return }
        guard CommandLine.arguments.contains("-devScenario") else { return }
        Task { @MainActor in
            let scenario = Scenario()
            let check = scenario.check, wait = scenario.wait
            guard await wait(15, { editor?.status == .ready && editor?.textView?.string.isEmpty == false && editor?.textView?.string == editor?.text }), let editor, let tv = editor.textView else {
                check("editor became ready", false); exit(1)
            }
            let url = editor.url, fm = FileManager.default
            func disk() -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "<unreadable>" }
            @MainActor func insert(_ s: String, at loc: Int) { tv.undoManager?.beginUndoGrouping(); defer { tv.undoManager?.endUndoGrouping() }; editor.apply(TextEdit(range: NSRange(location: loc, length: 0), replacement: s, selection: NSRange(location: loc + s.utf16.count, length: 0))) }

            tv.undoManager?.groupsByEvent = false     // groups are closed explicitly: this scenario has no real key events
            let original = tv.string, ns = original as NSString
            check("opened text equals the file", original == disk())
            let mid = ns.range(of: "\n", range: NSRange(location: ns.length / 2, length: ns.length - ns.length / 2)).location

            // edit and save
            insert("EDIT", at: mid)
            check("edit marks the note dirty", editor.isDirty)
            await editor.save()
            check("save clears dirty", !editor.isDirty)
            check("disk equals the original with only the edit spliced in", disk() == ns.replacingCharacters(in: NSRange(location: mid, length: 0), with: "EDIT"))
            check("no temp files left in the folder", ((try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []).allSatisfy { !$0.contains("Being Saved") })

            // format through the real text view
            let before = disk()
            tv.setSelectedRange(NSRange(location: 0, length: min(4, (before as NSString).length)))
            tv.undoManager?.beginUndoGrouping(); editor.formatting.toggle(.bold); tv.undoManager?.endUndoGrouping()
            await editor.save()
            check("bold adds exactly four bytes", disk().utf8.count == before.utf8.count + 4)

            // saving an unchanged buffer must not touch the file
            insert("ZZ", at: 0)      // each edit is its own undo group, as separate keystrokes would be
            tv.undoManager?.undo()
            check("undo restores the exact text", tv.string == disk())
            let m1 = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            await editor.save()
            let m2 = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
            check("saving an unchanged buffer writes nothing", m1 == m2 && !editor.isDirty)

            // autosave
            insert("AUTO", at: 0)
            check("autosave writes without a manual save", await wait(5) { !editor.isDirty } && disk().hasPrefix("AUTO"))

            // another writer changes the file while we have unsaved edits
            try? Data("external\n".utf8).write(to: url)
            insert("X", at: 0)
            await editor.save()
            check("conflict is detected, not overwritten", editor.conflict == .changedOnDisk(Data("external\n".utf8)) && disk() == "external\n")
            await editor.keepMine(overwriting: Data("external\n".utf8))
            check("keep mine replaces it after the user chooses", editor.conflict == nil && disk() == tv.string && !editor.isDirty)

            // external change while the buffer is clean: pick it up
            let loads = editor.loadCount
            try? Data("changed elsewhere\n".utf8).write(to: url)
            await editor.diskMayHaveChanged()
            check("clean buffer reloads external change", editor.loadCount == loads + 1 && editor.text == "changed elsewhere\n")
            try? await Task.sleep(for: .milliseconds(300))
            check("text view shows the reloaded text", tv.string == "changed elsewhere\n")

            // external change while dirty: keep the user's text, flag it
            insert("mine ", at: 0)
            try? Data("changed again\n".utf8).write(to: url)
            await editor.diskMayHaveChanged()
            check("dirty buffer is kept and flagged", editor.changedOnDisk && tv.string.hasPrefix("mine "))
            await editor.useDiskVersion()
            check("use disk version discards edits", tv.string == "changed again\n" || editor.text == "changed again\n")

            // external change to other lines while dirty: merged, saved, and shown, with the caret kept on its line
            try? await Task.sleep(for: .milliseconds(300))
            try? Data("alpha\nbeta\ngamma\n".utf8).write(to: url)
            await editor.diskMayHaveChanged()
            _ = await wait(5) { tv.string == "alpha\nbeta\ngamma\n" }
            insert("mine ", at: 0)
            tv.setSelectedRange(NSRange(location: 16, length: 0))      // the start of "gamma"
            try? Data("zero\nalpha\nbeta\ngamma\n".utf8).write(to: url)
            await editor.diskMayHaveChanged()
            check("a change to other lines is merged and saved", !editor.changedOnDisk && editor.conflict == nil && !editor.isDirty && disk() == "zero\nmine alpha\nbeta\ngamma\n")
            check("…and shown, with the caret still at the start of \"gamma\"", await wait(5) { tv.string == disk() } && tv.selectedRange() == NSRange(location: 21, length: 0))
            insert("more ", at: (tv.string as NSString).length)
            check("…and the note goes on from there", await wait(5) { !editor.isDirty && disk().hasSuffix("gamma\nmore ") })

            // the note is deleted while edited: edits become a copy, nothing is recreated in place
            try? await Task.sleep(for: .milliseconds(300))
            insert("rescued ", at: 0)
            try? fm.removeItem(at: url)
            await editor.save()
            check("deleted note reports a conflict", editor.conflict == .deletedOnDisk && !fm.fileExists(atPath: url.path))
            await editor.saveMineAsCopy()
            let copy = url.deletingPathExtension().appendingPathExtension("md").deletingLastPathComponent()
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent + " (my edits).md")
            check("edits were saved as a new copy", (try? String(contentsOf: copy, encoding: .utf8))?.hasPrefix("rescued ") == true)

            // restyling the whole note on every keystroke must stay cheap for a very large note
            let big = NSTextStorage(string: String(repeating: original, count: max(1, 300_000 / max(original.utf8.count, 1))))
            let t0 = Date()
            LivePreviewStyler().restyleAll(big, selection: NSRange(location: 0, length: 0))
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            check("styling \(big.length / 1000) K characters takes under a second (\(ms) ms, unoptimised build)", ms < 1000)

            scenario.finish()
        }
    }
}
#endif
