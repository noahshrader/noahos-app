#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. `-devTaskTitle` (with `-devReminders` and `-devTab tasks`) writes in reminders' titles as a person does: a tap opens one and no row changes height or
/// place, a tap on another moves the writing there (the first keeps what was typed, and the keyboard and the writing stay), and a word is selected with its menu up (what a
/// double tap does), cleared and written again. Fails if the main thread stops for five seconds (a double tap on a title once stopped the app).
enum TaskTitleScenario {
    /// Set by the Tasks list when it is on screen: starts writing the title of the reminder with that name, as a tap on its row does.
    @MainActor static var beginEditing: ((String) -> Bool)?

    @MainActor static func run(tasks: TasksModel) async {
        let s = Scenario()
        watchForStall()
        _ = await s.wait(15) { beginEditing != nil }
        await settle(800)

        // writing a title (of one line, and of several) moves no row
        let idle = rows()
        let long = "Draft the long-form proposal for the design systems working group and circulate it before the offsite"
        s.check("the long title opens", beginEditing?(long) == true); await settle(800)
        let shifted = shifts(idle, rows())
        s.check("writing a title of several lines changes no row's height or place (\(shifted))", shifted.isEmpty)
        s.check("a tap on a title opens it", beginEditing?("Call Mom") == true); await settle(1200)
        guard let first = writingField() else { s.check("the title is being written", false); s.finish() }
        s.check("the title is being written", first.text == "Call Mom")
        let shiftedAgain = shifts(idle, rows())
        s.check("writing a title of one line changes no row's height or place (\(shiftedAgain))", shiftedAgain.isEmpty)
        var baseline: CGFloat = -1
        first.textLayoutManager?.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { f in baseline = f.layoutFragmentFrame.minY + (f.textLineFragments.first?.glyphOrigin.y ?? -1); return false }
        let ascender = Typography.phone().reminderTitleFont.ascender
        s.check("the title's first line sits on the baseline the row aligns it by (\(baseline) for \(ascender))", abs(baseline - ascender) < 0.5)
        first.selectedRange = NSRange(location: first.text.count, length: 0)
        first.insertText("!"); await settle(100)

        // a tap on another title: the writing is there, with the keyboard, and the first title is kept as it was typed
        KeyboardHolder.hold()
        s.check("the holder takes the keyboard from the title that has it", KeyboardHolder.isHolding && first.window != nil && !first.isFirstResponder)
        s.check("a tap on another title opens it", beginEditing?("Dentist") == true)
        _ = await s.wait(5) { writingField()?.text == "Dentist" }
        await settle(1500)      // and it stays: the one that lost the keyboard does not end the writing it has gone to
        let second = writingField()
        s.check("the holder lets go once the title has the keyboard", !KeyboardHolder.isHolding)
        s.check("nothing is over the keyboard", first.inputAccessoryView == nil && second?.inputAccessoryView == nil)
        s.check("the writing moved to the other title, and stays (\(second?.text ?? "no field"))", second?.text == "Dentist" && second?.isFirstResponder == true)
        let titles = tasks.sections.flatMap(\.reminders).map(\.title)
        s.check("the first title keeps what was typed (\(titles.filter { $0.hasPrefix("Call") }))", titles.contains("Call Mom!"))

        // and back, and a word selected with its menu up, cleared and written again
        s.check("a tap on the first again opens it", beginEditing?("Call Mom!") == true)
        _ = await s.wait(5) { writingField()?.text == "Call Mom!" }
        guard let tv = writingField() else { s.check("the title is being written", false); s.finish() }
        tv.selectedRange = NSRange(location: 2, length: 0); await settle()
        tv.select(nil); await settle(800)
        s.check("the word is selected, and the app answers (\((tv.text as NSString).substring(with: tv.selectedRange)))", tv.selectedRange.length > 0)
        tv.selectAll(nil); await settle()
        tv.deleteBackward(); await settle()
        s.check("it is cleared", tv.text.isEmpty)
        for c in "abc" { tv.insertText(String(c)); await settle(50) }
        s.check("letters go in (\(tv.text ?? ""))", tv.text == "abc")
        s.finish()
    }

    private static func settle(_ ms: Int = 400) async { try? await Task.sleep(for: .milliseconds(ms)) }

    @MainActor private static var windows: [UIWindow] { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 } }

    /// The title's text view that has the keyboard. A loop: a lazy `compactMap(...).first` asks each subview twice, doubling the work at each level of the views.
    @MainActor private static func writingField() -> UITextView? {
        func search(_ view: UIView) -> UITextView? {
            if let text = view as? UITextView, !(view is NoteUITextView), view.isFirstResponder { return text }
            for subview in view.subviews { if let found = search(subview) { return found } }
            return nil
        }
        for window in windows { if let found = search(window) { return found } }
        return nil
    }

    /// The list's rows, from the top of the screen down.
    @MainActor private static func rows() -> [(y: CGFloat, h: CGFloat)] {
        var found: [(y: CGFloat, h: CGFloat)] = []
        func walk(_ view: UIView) {
            if view is UICollectionViewCell || view is UITableViewCell { found.append((view.convert(view.bounds, to: nil).minY, view.bounds.height)) }
            view.subviews.forEach(walk)
        }
        windows.forEach(walk)
        return found.sorted { $0.y < $1.y }
    }

    /// How two runs of rows differ. The list scrolls to bring a title into view, which moves the rows all alike and puts other rows on screen (a list makes its cells as
    /// they come in), so they are matched by their place in the run, at the offset that makes the most of them alike, and each pair's height and its distance from the first
    /// pair are compared.
    private static func shifts(_ a: [(y: CGFloat, h: CGFloat)], _ b: [(y: CGFloat, h: CGFloat)]) -> [String] {
        var best: [String]?
        for offset in -6...6 {
            let pairs = a.indices.compactMap { i in b.indices.contains(i + offset) ? (a: a[i], b: b[i + offset]) : nil }
            guard pairs.count >= 6, let first = pairs.first else { continue }
            let differences = pairs.compactMap { pair -> String? in
                let place = (pair.b.y - first.b.y) - (pair.a.y - first.a.y), height = pair.b.h - pair.a.h
                return abs(place) > 0.2 || abs(height) > 0.2 ? String(format: "%+.1f/%+.1f", place, height) : nil
            }
            if best == nil || differences.count < best!.count { best = differences }
        }
        return best ?? ["too few rows in common"]
    }

    /// Fails and ends the run if the main thread is not answering for five seconds.
    private static func watchForStall() {
        let lock = NSLock()
        nonisolated(unsafe) var last = Date()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in lock.lock(); last = Date(); lock.unlock() }
        withExtendedLifetime(timer) {}
        Task.detached {
            while true {
                try? await Task.sleep(for: .seconds(1))
                lock.lock(); let age = Date().timeIntervalSince(last); lock.unlock()
                if age > 5 { FileHandle.standardError.write(Data("SCENARIO FAIL the app stopped answering\n".utf8)); exit(2) }
            }
        }
    }
}
#endif
