#if DEBUG
import UIKit

/// Debug builds only. `-devNavigation` (with `-devVault` on a folder that is empty or not there: `TypingBench` makes the notes in it) probes two things `AUDIT-2.md` is not sure of, in the
/// simulator, by doing what the person does to the app (a note chosen, the back button, another tab and back) and printing what is on the screen after each as `NAV` lines to stderr:
/// N1 to N3, whether a note shows when it is chosen after one has been left, when it is the one just left, and when the tab is shown again; and C1, whether what is typed in a note
/// that has been left by another tab and come back to is saved. It prints what it sees and does not judge it.
enum NavigationScenario {
    @MainActor static func run(vault: PhoneVault, navigation: PhoneNavigation) async {
        let s = Scenario()
        guard await s.wait(60, { vault.index.notesByID[TypingBench.id(5)] != nil && !vault.isIndexing }) else { s.check("the notes were read", false); s.finish() }
        func say(_ line: String) { FileHandle.standardError.write(Data("NAV \(line)\n".utf8)) }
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
        say("N0 a note chosen from the list shows: \(await shows(5))")
        await back()
        say("after Back, the note is gone from the screen: \(editor(5) == nil); noteSelection still set: \(vault.noteSelection != nil)")
        vault.noteSelection = TypingBench.id(50)
        say("N2 another note chosen after Back shows: \(await shows(50))")
        await back()
        vault.noteSelection = TypingBench.id(50)
        say("N1 the note just left, chosen again, shows: \(await shows(50))")
        navigation.place = .tasks
        await pause()
        navigation.place = .notes
        say("N3 returning to the tab after Back brings the old note back uninvited: \(await shows(50, within: 2))")

        // C1: type, leave by another tab, return, type, and see what reached the file
        await back()
        vault.noteSelection = nil
        await pause()
        vault.noteSelection = TypingBench.id(5)
        guard await shows(5), let first = editor(5) else { say("C1 the note did not open"); s.finish() }
        let root = vault.vaultURL!, file = root.appendingPathComponent(TypingBench.id(5))
        func disk() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        func type(_ text: String, in tv: NoteUITextView) {
            tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
            if tv.delegate?.textView?(tv, shouldChangeTextIn: tv.selectedRange, replacementText: text) ?? true { tv.insertText(text) }
        }
        type(" typed-before ", in: first)
        say("C1 typing before leaving is saved: \(await s.wait(8) { disk().contains("typed-before") })")
        navigation.place = .tasks
        await pause(2)
        navigation.place = .notes
        await pause(2)
        guard let again = editor(5) else { say("C1 the note is not on the screen after the tab is back"); s.finish() }
        say("C1 the same text view after the tab is back: \(again === first); sessions open: \(vault.readers.all.count); editable: \(again.isEditable)")
        type(" typed-after ", in: again)
        say("C1 typing after the tab is back is saved: \(await s.wait(8) { disk().contains("typed-after") })")
        s.finish()
    }
}
#endif
