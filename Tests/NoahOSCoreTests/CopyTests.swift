import Testing
import Foundation

/// What the apps say is spelled one way: an apostrophe in a message is the curly one, as in a word processor. Read from the source, so that a straight one added later is found.
@Suite struct CopyTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func noMessageHasAStraightApostrophe() throws {
        let literal = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#), straight = try NSRegularExpression(pattern: "[A-Za-z]'[A-Za-z ]")
        var found: [String] = []
        for folder in ["NoahOS", "NoahOSiOS"] {
            let files = try #require(FileManager.default.enumerator(at: Self.root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                // the debug scenarios are not shown to anyone, and the tool descriptions are read by the AI tools, in JSON
                guard !file.lastPathComponent.hasPrefix("Debug"), file.lastPathComponent != "MCPTools.swift" else { continue }
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                for (number, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                    let whole = NSRange(line.startIndex..., in: line)
                    for match in literal.matches(in: line, range: whole) {
                        let text = (line as NSString).substring(with: match.range)
                        if straight.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil, !text.contains("'T'") {
                            found.append("\(file.lastPathComponent):\(number + 1): \(text)")
                        }
                    }
                }
            }
        }
        #expect(found.isEmpty, "use ’ in a message: \(found.joined(separator: "\n"))")
    }
}
