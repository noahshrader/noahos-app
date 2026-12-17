import AppKit

/// Phase 0 spike styler, superseded by `SourceStyle` in the NoahOS app, which also keeps frontmatter and code fences
/// out of heading/link styling. Kept only so the Phase 0 round-trip experiments stay reproducible.
/// Styles Markdown *source* purely with attributes. It must never touch the characters.
public enum SourceStyler {
    static let wikilink = try! NSRegularExpression(pattern: #"!?\[\[[^\]\n]+\]\]"#)
    static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})[ \t]+.*$"#, options: .anchorsMatchLines)
    static let task = try! NSRegularExpression(pattern: #"^[ \t]*[-*+] \[[ xX]\]"#, options: .anchorsMatchLines)

    public static func apply(to storage: NSTextStorage) {
        let ns = storage.string as NSString
        let full = NSRange(location: 0, length: ns.length)
        storage.beginEditing()
        storage.setAttributes([.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.labelColor], range: full)
        // frontmatter: only when the file starts with "---\n"
        if ns.hasPrefix("---\n") || ns.hasPrefix("---\r\n") {
            let close = ns.range(of: "\n---", options: [], range: NSRange(location: 3, length: ns.length - 3))
            if close.location != NSNotFound {
                storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                       .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)],
                                      range: NSRange(location: 0, length: close.location + close.length))
            }
        }
        heading.enumerateMatches(in: storage.string, range: full) { m, _, _ in
            guard let m else { return }
            let level = m.range(at: 1).length
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 18 + CGFloat(max(0, 7 - level)) * 2, weight: .bold), range: m.range)
        }
        wikilink.enumerateMatches(in: storage.string, range: full) { m, _, _ in
            if let m { storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: m.range) }
        }
        task.enumerateMatches(in: storage.string, range: full) { m, _, _ in
            if let m { storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: m.range) }
        }
        storage.endEditing()
    }
}
