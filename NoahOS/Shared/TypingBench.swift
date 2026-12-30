#if DEBUG
import Foundation
#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// Debug builds only: what `-devTyping` (Mac and phone) types into and how it reports. Three notes of 5, 50 and 200 KB, made the same every time
/// (`makeNotes`, at the `-devWorkspace` path), each with everything the live preview styles (properties, headings, emphasis, links, lists, tasks, a quote,
/// a code block, a table), so that a keystroke does the work it does in a real note. The platforms' scenarios (`DebugTyping.swift`) open each note and give `measure` the real text view's
/// ways to type, which times what the person waits for. `AUDIT-2.md` records the figures: build with `SWIFT_OPTIMIZATION_LEVEL=-O`.
nonisolated enum TypingBench {
    static let kilobytes = [5, 50, 200]

    static func id(_ kb: Int) -> String { "Typing/Typing \(kb) KB.md" }
    /// A line only that note has, which a scenario waits for to know the note is the one in the text view.
    static func marker(_ kb: Int) -> String { "Typing marker \(kb) KB" }

    static func makeNotes(at root: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("Typing"), withIntermediateDirectories: true)
        for kb in kilobytes where !fm.fileExists(atPath: root.appendingPathComponent(id(kb)).path) {
            try? Data(note(kilobytes: kb).utf8).write(to: root.appendingPathComponent(id(kb)))
        }
    }

    static func note(kilobytes kb: Int) -> String {
        var text = "---\ntags: [bench]\nstatus: draft\ncreated: 2026-12-01\n---\n# Typing \(kb) KB\n\n\(marker(kb))\n\n"
        var section = 1
        while text.utf8.count < kb * 1024 {
            text += """
            ## Section \(section)

            A paragraph with **bold**, *italic*, ~~strike~~, ==highlight==, `code`, a [web link](https://example.com/\(section)) and a [[Linked note \(section)]] in it, and a #tag\(section % 7).
            The second line of the paragraph runs on a little longer so that it wraps on a phone, with more words and more words and more words.

            - First item of \(section)
            - Second item with **bold**
                - A nested item
            1. One
            2. Two

            - [ ] A task to do in \(section)
            - [x] A task that is done

            > A quote, with *emphasis*, that says something worth quoting.

            """
            if section % 4 == 0 { text += "```swift\nlet value\(section) = compute(\(section))\nprint(value\(section))\n```\n\n" }
            if section % 6 == 0 { text += "| Item | Count |\n| --- | --- |\n| apples | \(section) |\n| pears | \(section * 2) |\n\n" }
            section += 1
        }
        return text
    }

    /// Prints the times of one measurement (milliseconds), as the benchmark does: the median, the 95th percentile and the worst.
    static func report(_ name: String, _ times: [Double]) {
        let sorted = times.sorted()
        guard !sorted.isEmpty else { return }
        let median = sorted[sorted.count / 2], p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        FileHandle.standardError.write(Data(String(format: "TYPING %@: median %.1f ms, p95 %.1f ms, worst %.1f ms (%d runs)\n", name, median, p95, sorted.last ?? 0, sorted.count).utf8))
    }

    static func milliseconds(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

    /// Milliseconds the closure takes.
    static func milliseconds(_ body: () -> Void) -> Double {
        let clock = ContinuousClock(), start = clock.now
        body()
        return milliseconds(clock.now - start)
    }

    /// After what was asked of the main queue before it: the restyle a key makes is one of those.
    @MainActor static func queued() async { await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } } }

    /// What a scenario does for each note, in the real text view of its platform, once it is open and shown (`opened`: when the call that opened it was made): times its opening, the
    /// parse of its text, and a character typed at the start, in the middle and at the end of the text and Return in the middle, and prints them. `text` is the text view's text now,
    /// `caret` puts its caret, and `type` does what the keyboard does for one string, which is "\n" for Return.
    @MainActor static func measure(kb: Int, opened: ContinuousClock.Instant, layout: NSTextLayoutManager, text: () -> String, caret: (Int) -> Void, type: (String) -> Void) async {
        let clock = ContinuousClock()
        await queued()
        layout.textViewportLayoutController.layoutViewport()
        FileHandle.standardError.write(Data(String(format: "TYPING %d KB: note open until its text is shown and laid out: %.0f ms (%d characters)\n", kb, milliseconds(clock.now - opened), text().utf16.count).utf8))
        report("\(kb) KB: parse alone", parseTimes(of: text()))
        func keys(_ name: String, at location: (NSString) -> Int, _ string: String, count: Int) async {
            caret(location(text() as NSString))
            await queued()
            var times: [Double] = []
            for _ in 0..<count {
                let begin = clock.now
                type(string)
                await queued()
                layout.textViewportLayoutController.layoutViewport()
                times.append(milliseconds(clock.now - begin))
                try? await Task.sleep(for: .milliseconds(20))
            }
            report("\(kb) KB: \(name)", times)
        }
        /// The first `needle` after the middle of the text.
        func afterMiddle(_ needle: String, _ ns: NSString) -> NSRange { ns.range(of: needle, range: NSRange(location: ns.length / 2, length: ns.length - ns.length / 2)) }
        await keys("a character at the start of the text", at: { $0.range(of: marker(kb)).location }, "a", count: 40)
        await keys("a character in the middle", at: { afterMiddle("## Section", $0).location }, "a", count: 40)
        await keys("a character at the end", at: { $0.length }, "a", count: 40)
        await keys("Return in the middle", at: { afterMiddle("A nested item", $0).upperBound }, "\n", count: 20)
    }

    /// The parse of the text alone (`LivePreviewModel.parse`, which a keystroke does once, and an edit's formatting twice more), five times.
    static func parseTimes(of text: String) -> [Double] {
        (0..<5).map { _ in milliseconds { _ = LivePreviewModel.parse(text) } }
    }
}
#endif
