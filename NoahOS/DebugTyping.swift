#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devTyping` (with `-devWorkspace` on a folder that is empty or not there: `TypingBench` makes three notes in it) opens a note of 5, 50 and 200 KB in the
    /// real editor and times what the person waits for (`TypingBench.measure`). A key is timed from the call to the end of what it makes the main thread do: the characters in,
    /// the note styled, and the visible lines laid out. It prints `TYPING` lines to stderr (`AUDIT-2.md`); build with `SWIFT_OPTIMIZATION_LEVEL=-O`.
    func runTypingScenario() {
        Task { @MainActor in
            let s = Scenario()
            guard await s.wait(60, { index.notesByID[TypingBench.id(5)] != nil && !isIndexing }) else { s.check("the typing notes were read", false); s.finish() }
            for kb in TypingBench.kilobytes {
                let id = TypingBench.id(kb), start = ContinuousClock.now
                noteSelection = id
                guard await s.waitClosely(30, { editorShows(id) && editor?.textView?.string.contains(TypingBench.marker(kb)) == true }), let tv = editor?.textView, let layout = tv.textLayoutManager else {
                    s.check("\(kb) KB note opened", false); continue
                }
                _ = tv.window?.makeFirstResponder(tv)
                await TypingBench.measure(kb: kb, opened: start, layout: layout, text: { tv.string }, caret: { tv.setSelectedRange(NSRange(location: $0, length: 0)) }) { string in
                    if string == "\n" { _ = tv.doCommand(by: #selector(NSResponder.insertNewline(_:))) } else { tv.insertText(string, replacementRange: tv.selectedRange()) }
                }
                // the window made 40 points wider and narrower again, as fast as it goes (a window being resized): the note's tables, pictures and properties are laid out again for the new width
                if let window = tv.window {
                    let clock = ContinuousClock(), begin = clock.now
                    for i in 0..<20 {
                        var frame = window.frame
                        frame.size.width += i % 2 == 0 ? 40 : -40
                        window.setFrame(frame, display: true)
                        await TypingBench.queued()
                        layout.textViewportLayoutController.layoutViewport()
                    }
                    FileHandle.standardError.write(Data(String(format: "TYPING %d KB: 20 widths in a row: %.0f ms\n", kb, TypingBench.milliseconds(clock.now - begin)).utf8))
                    try? await Task.sleep(for: .milliseconds(300))      // for the last width's objects, which come when the throttle lets them
                }
            }
            s.finish()
        }
    }
}
#endif
