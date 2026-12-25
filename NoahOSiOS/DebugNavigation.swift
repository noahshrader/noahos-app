#if DEBUG
import UIKit

/// Debug builds only. `-devNavigation` (with `-devVault` on a folder that is empty or not there: `TypingBench` makes the notes in it) does what a person does to the phone's Notes tab, in the
/// simulator (a note chosen, the back button, another tab and back, a note opened from a search or a link while another tab is shown), checks what is on the screen after each, and checks
/// that what is typed in a note after its tab has been left and come back to is saved. It prints PASS/FAIL lines to stderr, and exits (`AUDIT-2.md` N1 to N3, C1).
enum NavigationScenario {
    @MainActor static func run(vault: PhoneVault, navigation: PhoneNavigation) async {
        let s = Scenario()
        guard await s.wait(60, { vault.index.notesByID[TypingBench.id(5)] != nil && !vault.isIndexing }) else { s.check("the notes were read", false); s.finish() }
        /// The note's text view, where the person can see it: in a window, with its text.
        func editor(_ kb: Int? = nil) -> NoteUITextView? {
            func search(_ view: UIView) -> NoteUITextView? { (view as? NoteUITextView) ?? view.subviews.lazy.compactMap(search).first }
            return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 }.lazy.compactMap(search)
                .first { tv in tv.window != nil && (kb.map { tv.text.contains(TypingBench.marker($0)) } ?? true) }
        }
        /// Whether the note's text is on the screen within `seconds`.
        func shows(_ kb: Int, within seconds: Double = 3) async -> Bool { await s.wait(seconds) { editor(kb) != nil } }
        /// The back button: the navigation stack the note is on goes up one screen.
        func back() async {
            var responder: UIResponder? = editor()
            while let current = responder, !(current is UINavigationController) { responder = (current as? UIViewController)?.navigationController ?? current.next }
            (responder as? UINavigationController)?.popViewController(animated: true)
            try? await Task.sleep(for: .seconds(1))
        }
        func pause(_ seconds: Double = 1) async { try? await Task.sleep(for: .seconds(seconds)) }

        navigation.place = .notes
        await pause()
        vault.sidebarSelection = .folder("Typing")
        await pause()
        vault.noteSelection = TypingBench.id(5)
        s.check("a note chosen from the list shows", await shows(5))
        await back()
        s.check("Back takes the note off the screen and closes it", editor(5) == nil && vault.noteSelection == nil)
        vault.noteSelection = TypingBench.id(50)
        s.check("another note chosen after Back shows", await shows(50))
        await back()
        vault.noteSelection = TypingBench.id(50)
        s.check("the note just left, chosen again, shows", await shows(50))
        await back()
        navigation.place = .tasks
        await pause()
        navigation.place = .notes
        s.check("returning to the tab after Back does not bring the note back", !(await shows(50, within: 2)))
        navigation.place = .tasks
        await pause()
        vault.open(noteID: TypingBench.id(5))      // as a search or a link does, with another tab shown
        navigation.show(TypingBench.id(5), in: vault)
        s.check("a note opened from another tab shows, in the Notes tab", await shows(5))

        // C1: type, leave by another tab, return, type, and see what reached the file
        guard let first = editor(5), let root = vault.vaultURL else { s.check("the note is open to type in", false); s.finish() }
        let file = root.appendingPathComponent(TypingBench.id(5))
        func disk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        func type(_ text: String, in tv: NoteUITextView) {
            tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
            if tv.delegate?.textView?(tv, shouldChangeTextIn: tv.selectedRange, replacementText: text) ?? true { tv.insertText(text) }
        }
        type(" typed-before ", in: first)
        s.check("typing before leaving the tab is saved", await s.wait(8) { disk().contains("typed-before") })
        navigation.place = .tasks
        await pause(2)
        navigation.place = .notes
        await pause(2)
        guard let again = editor(5) else { s.check("the note is on the screen after the tab is back", false); s.finish() }
        type(" typed-after ", in: again)
        s.check("typing after the tab is back is saved", await s.wait(8) { disk().contains("typed-after") })
        s.finish()
    }
}
#endif
