#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devTapFocus` (with `-devWorkspace` on a disposable workspace holding a long `Notes/E.md`, `# Long` then `line 0` to `line 119`, and `-devFolder Notes
/// -devNote Notes/E.md`) does what the first tap into a note that is not being edited does, scrolled far from the caret the note has: the text takes the focus, then
/// the caret is put at the tap. Neither moves the text under the finger (a line styled again is measured again, and TextKit 2 then moves what is shown).
/// With `-devTapCode` the note has a code block in it, after `line 39` (``` `swift`, `let a = 1`, `let b = 2`, `let c = 3`, ```), and the taps are on it, which neither scroll the note nor miss the code: on each of its
/// lines and on the room the box has above and below its code, the caret having been at the start of the note or at its end.
enum TapFocusScenario {
    @MainActor static func run() async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { $0.contains("line 119") || $0.contains("```swift") }) else { s.check("the note opened", false); s.finish() }
        func wait() async { try? await Task.sleep(for: .milliseconds(700)) }
        await wait()
        if ProcessInfo.processInfo.arguments.contains("-devTapCode") { await code(tv, s, wait: wait) } else { await text(tv, s, wait: wait) }
        if ProcessInfo.processInfo.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(12)) }      // to look at the note
        s.finish()
    }

    @MainActor private static func text(_ tv: NoteUITextView, _ s: Scenario, wait: () async -> Void) async {
        tv.setContentOffset(CGPoint(x: 0, y: 1500), animated: false)
        await wait()
        let tap = CGPoint(x: 60, y: tv.contentOffset.y + 300)
        func lineUnderTap() -> CGRect? { tv.textLayoutManager?.textLayoutFragment(for: tv.textContainerPoint(tap))?.layoutFragmentFrame }
        let before = lineUnderTap()
        _ = tv.becomeFirstResponder()
        s.check("taking the focus does not move the text under the finger (\(String(describing: before)) → \(String(describing: lineUnderTap())))", lineUnderTap() == before)
        guard let position = tv.closestPosition(to: tap) else { s.check("there is text under the tap", false); return }
        tv.selectedTextRange = tv.textRange(from: position, to: position)
        s.check("…and nor does putting the caret there", lineUnderTap() == before)
    }

    /// Scrolls as a finger does, a screen at a time, so that the text on the way is laid out and what is estimated of the rest is corrected, until the position is in sight.
    @MainActor private static func scroll(_ tv: NoteUITextView, to position: UITextPosition) async {
        for _ in 0..<400 {
            let target = max(0, tv.caretRect(for: position).midY - 300), here = tv.contentOffset.y
            if abs(target - here) < 40 { break }
            tv.setContentOffset(CGPoint(x: 0, y: here + max(-600, min(600, target - here))), animated: false)
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(700))
    }

    @MainActor private static func code(_ tv: NoteUITextView, _ s: Scenario, wait: () async -> Void) async {
        let text = tv.text as NSString
        func at(_ needle: String) -> Int { text.range(of: needle).location }
        let code = at("let a")...(at("let c") + 9)
        // where the finger lands: the code's lines, and the box's room above and below (the hidden fences' lines)
        let places = [("the first line", at("let a")), ("the middle line", at("let b")), ("the last line", at("let c")),
                      ("the room above", at("```swift")), ("the room below", at("```\n\nline"))]
        for (caretName, caret) in [("start", 0), ("end", text.length)] {
            for (placeName, place) in places {
                _ = tv.resignFirstResponder()
                tv.selectedRange = NSRange(location: caret, length: 0)
                guard let position = tv.position(from: tv.beginningOfDocument, offset: place) else { continue }
                await scroll(tv, to: position)
                let offset = tv.contentOffset
                guard let target = tv.closestPosition(to: CGPoint(x: 60, y: tv.caretRect(for: position).midY)) else { continue }
                _ = tv.becomeFirstResponder()
                tv.selectedTextRange = tv.textRange(from: target, to: target)
                await wait()
                s.check("a tap on the code block's \(placeName), the caret at the note's \(caretName): the note stays (\(Int(offset.y)) → \(Int(tv.contentOffset.y))) and the caret is in the code",
                        abs(tv.contentOffset.y - offset.y) < 1 && code.contains(tv.selectedRange.location))
            }
        }
    }
}
#endif
