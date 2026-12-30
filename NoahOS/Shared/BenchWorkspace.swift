#if DEBUG
import Foundation

/// Debug builds only: a workspace made up for measuring and for scenarios, the same every time (no random numbers but its own): folders in the
/// places a real workspace has them, notes of a few hundred to a few thousand characters that link to each other by title and by path, carry tags,
/// pictures, tasks and tables, some pinned, and a folder of attachments. The scenario flags make one at the `-devWorkspace` path when there is
/// nothing there yet (`generateIfRequested`).
nonisolated enum BenchWorkspace {
    static let folders = [
        "Areas/Health", "Areas/Work", "Areas/Home", "Areas/Money", "Projects/Alpha", "Projects/Beta", "Projects/Gamma", "Projects/Delta",
        "Resources/Reading", "Resources/Recipes", "Resources/Travel", "Resources/Tools", "Archives/2023", "Archives/2024", "Meetings", "Inbox",
    ]
    static let attachmentCount = 40

    /// For a launch with `-devWorkspace <path>`: the workspace the scenario flag asks for (`-devBench` 2,000 notes, `-devPhoneOps` 2,000, `-devSequences`
    /// 240), made at the path if there is nothing there. Any other launch is left alone.
    static func generateIfRequested(at root: URL, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let sizes = ["-devBench": 2000, "-devPhoneOps": 2000, "-devSequences": 240, "-devChanges": 240, "-devLaunch": 240, "-devTrafficLights": 240]
        if let count = sizes.first(where: { arguments.contains($0.key) })?.value { generateIfEmpty(at: root, notes: count) }
        if arguments.contains("-devTyping") || arguments.contains("-devNavigation") { TypingBench.makeNotes(at: root) }
    }

    /// Makes the workspace at `root`, which is created, unless it already holds notes. Returns the ids of the notes it made (empty if it was there).
    @discardableResult
    static func generateIfEmpty(at root: URL, notes count: Int) -> [String] {
        let fm = FileManager.default
        if let found = fm.enumerator(at: root, includingPropertiesForKeys: nil), found.contains(where: { ($0 as? URL)?.pathExtension == "md" }) { return [] }
        return generate(at: root, notes: count)
    }

    @discardableResult
    static func generate(at root: URL, notes count: Int) -> [String] {
        var random = Generator(seed: 0x9E3779B97F4A7C15)
        let fm = FileManager.default
        try? fm.createDirectory(at: root.appendingPathComponent("_attachments"), withIntermediateDirectories: true)
        for n in 0..<attachmentCount { try? picture.write(to: root.appendingPathComponent("_attachments/bench-\(n).png")) }

        let words = ["harbour", "ledger", "garden", "signal", "window", "river", "engine", "summit", "orchard", "lantern", "quarry", "meadow", "compass", "anchor",
                     "thread", "marble", "ember", "falcon", "cobalt", "saffron", "tundra", "willow", "granite", "prism", "voyage", "kettle", "mosaic", "nectar"]
        let kinds = ["Plan", "Notes", "Review", "Ideas", "Log", "Draft", "Summary", "Checklist"]
        // every title is different, so that a link names one note
        var ids: [String] = [], titles: [String] = []
        for n in 0..<count {
            let folder = folders[random.next(folders.count)]
            let title = "\(kinds[random.next(kinds.count)]) \(words[random.next(words.count)]) \(words[random.next(words.count)]) \(n)"
            ids.append("\(folder)/\(title).md")
            titles.append(title)
        }
        for (n, id) in ids.enumerated() {
            var text = "# \(titles[n])\n\n"
            for paragraph in 0..<(4 + random.next(10)) {
                text += (0..<(18 + random.next(50))).map { _ in words[random.next(words.count)] }.joined(separator: " ").capitalizedFirst + ".\n\n"
                if paragraph == 1 { text += "## " + words[random.next(words.count)].capitalizedFirst + "\n\n" }
            }
            text += "Related: " + (0..<(2 + random.next(3))).map { _ in
                let other = random.next(count)
                return random.next(4) == 0 ? "[[\(NotePath.withoutSuffix(ids[other]))]]" : "[[\(titles[other])]]"
            }.joined(separator: ", ") + "\n\n"
            text += (0..<(1 + random.next(3))).map { _ in "#\(words[random.next(words.count)])" }.joined(separator: " ") + "\n"
            if n % 10 == 0 { text += "\n![[bench-\(random.next(attachmentCount)).png]]\n" }
            if n % 7 == 0 { text += "\n- [ ] \(words[random.next(words.count)]) the \(words[random.next(words.count)])\n- [x] \(words[random.next(words.count)])\n" }
            if n % 25 == 0 { text += "\n| Item | Count |\n| --- | --- |\n| \(words[random.next(words.count)]) | \(random.next(100)) |\n| \(words[random.next(words.count)]) | \(random.next(100)) |\n" }
            let url = root.appendingPathComponent(id)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: url)
        }
        let pinned = (0..<min(20, count)).map { _ in ids[random.next(count)] }
        _ = try? WorkspaceStateFile.update(in: root) { $0.pins = Array(Set(pinned)).sorted() }
        return ids
    }

    /// A one-pixel PNG.
    private static let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

    /// A small deterministic generator (SplitMix64), so that the workspace is the same on every run.
    private struct Generator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ bound: Int) -> Int {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
#endif
