#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devTapFocus` (with `-devVault` on a disposable vault holding a long `Notes/E.md`, `# Long` then `line 0` to `line 119`, and `-devFolder Notes
/// -devNote Notes/E.md`) does what the first tap into a note that is not being edited does, scrolled far from the caret the note has: the text takes the focus, then
/// the caret is put at the tap. Neither moves the text under the finger (a line styled again is measured again, and TextKit 2 then moves what is shown).
enum TapFocusScenario {
    @MainActor static func run() async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { $0.contains("line 119") }) else { s.check("the note opened", false); s.finish() }
        func wait() async { try? await Task.sleep(for: .milliseconds(700)) }
        await wait()
        tv.setContentOffset(CGPoint(x: 0, y: 1500), animated: false)
        await wait()
        let tap = CGPoint(x: 60, y: tv.contentOffset.y + 300)
        func lineUnderTap() -> CGRect? { tv.textLayoutManager?.textLayoutFragment(for: tv.textContainerPoint(tap))?.layoutFragmentFrame }
        let before = lineUnderTap()
        _ = tv.becomeFirstResponder()
        s.check("taking the focus does not move the text under the finger (\(String(describing: before)) → \(String(describing: lineUnderTap())))", lineUnderTap() == before)
        guard let position = tv.closestPosition(to: tap) else { s.check("there is text under the tap", false); s.finish() }
        tv.selectedTextRange = tv.textRange(from: position, to: position)
        s.check("…and nor does putting the caret there", lineUnderTap() == before)
        s.finish()
    }
}
#endif
