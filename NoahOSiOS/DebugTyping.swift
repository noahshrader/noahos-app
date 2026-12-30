#if DEBUG
import UIKit

/// Debug builds only. `-devTyping` (with `-devWorkspace` on a folder that is empty or not there: `TypingBench` makes three notes in it) is the Mac's scenario on the phone's text view
/// (`NoahOS/DebugTyping.swift`): a key is what the keyboard does (the delegate, then the text). It prints `TYPING` lines to stderr. Build with `SWIFT_OPTIMIZATION_LEVEL=-O`: the
/// simulator runs on the Mac's processor, so a phone is slower.
enum TypingScenario {
    @MainActor static func run(workspace: PhoneWorkspace) async {
        let s = Scenario()
        guard await s.wait(60, { workspace.index.notesByID[TypingBench.id(5)] != nil && !workspace.isIndexing }) else { s.check("the typing notes were read", false); s.finish() }
        for kb in TypingBench.kilobytes {
            let start = ContinuousClock.now
            workspace.open(noteID: TypingBench.id(kb))
            guard let tv = await EditScenario.find(s, where: { $0.contains(TypingBench.marker(kb)) }), let layout = tv.textLayoutManager else { s.check("\(kb) KB note opened", false); continue }
            _ = tv.becomeFirstResponder()
            await TypingBench.measure(kb: kb, opened: start, layout: layout, text: { tv.text }, caret: { tv.selectedRange = NSRange(location: $0, length: 0) }) { tv.typeAsKeyboard($0) }
            _ = tv.resignFirstResponder()
        }
        s.finish()
    }
}
#endif
