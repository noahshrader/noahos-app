#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devCodeCopy` (with `-devVault` on a disposable vault holding `Notes/E.md` with a code block in it, and `-devFolder Notes -devNote Notes/E.md`)
/// checks a code block's copy button: shown only while the caret is in the block, and a tap on it copies the code, between the fences, and moves no caret.
enum CodeCopyScenario {
    @MainActor static func run() async {
        let s = Scenario()
        guard let tv = await EditScenario.find(s, where: { $0.contains("let x") }), s.checkNow("the note opened as editable text", tv.isEditable) else { s.finish() }
        let code = "let x = 1\nprint(x)"
        func tick() async { try? await Task.sleep(for: .milliseconds(300)) }
        /// The button, in the text view's coordinates, if a line shows one.
        func button() -> CGRect? {
            var found: CGRect?
            tv.textLayoutManager?.enumerateTextLayoutFragments(from: tv.textLayoutManager?.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let fragment = fragment as? PreviewFragment, let box = fragment.copyRect {
                    found = box.offsetBy(dx: fragment.layoutFragmentFrame.minX + tv.textContainerInset.left, dy: fragment.layoutFragmentFrame.minY + tv.textContainerInset.top)
                }
                return found == nil
            }
            return found
        }
        let inCode = (tv.text as NSString).range(of: "print").location
        s.check("a block's copy button is not shown while the caret is out of it", button() == nil)
        _ = tv.becomeFirstResponder()
        tv.selectedRange = NSRange(location: inCode, length: 0)
        await tick()
        guard let box = button() else { s.check("…and is, with the caret in the block", false); s.finish() }
        s.check("…and is, with the caret in the block", true)
        if let target = tv.targetAt?(CGPoint(x: box.midX, y: box.midY)), case .copyCode = target {
            tv.onTap?(target)
            await tick()
            s.check("a tap on it copies the code between the fences, and moves no caret", UIPasteboard.general.string == code && tv.selectedRange == NSRange(location: inCode, length: 0))
        } else { s.check("a tap on the button is for it", false) }
        if ProcessInfo.processInfo.arguments.contains("-devHold") { try? await Task.sleep(for: .seconds(12)) }      // to look at the button
        tv.selectedRange = NSRange(location: 0, length: 0)
        await tick()
        s.check("…and it goes with the caret out of the block", button() == nil)
        s.finish()
    }
}
#endif
