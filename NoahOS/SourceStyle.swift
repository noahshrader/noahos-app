import AppKit

enum SourceStyle {
    private static let heading = try! NSRegularExpression(pattern: #"^(#{1,6})[ \t]+.*$"#, options: .anchorsMatchLines)
    private static let task = try! NSRegularExpression(pattern: #"^[ \t]*[-*+] \[[ xX]\]"#, options: .anchorsMatchLines)
    private static let headingStyles: [NSFont.TextStyle] = [.title1, .title2, .title3, .headline, .headline, .headline]

    /// Attributes only; the characters are never touched. Frontmatter and fenced code are shown monospaced and
    /// are left out of heading, link and task styling.
    static func apply(to storage: NSTextStorage) {
        let text = storage.string
        let full = NSRange(location: 0, length: (text as NSString).length)
        let blocks = MarkdownBlocks.scan(text)
        let body = NSFont.preferredFont(forTextStyle: .body)
        let mono = NSFont.monospacedSystemFont(ofSize: body.pointSize - 1, weight: .regular)

        storage.beginEditing()
        storage.setAttributes([.font: body, .foregroundColor: NSColor.labelColor], range: full)
        if let front = blocks.frontmatter {
            storage.addAttributes([.font: mono, .foregroundColor: NSColor.secondaryLabelColor], range: front)
        }
        for fence in blocks.codeFences { storage.addAttribute(.font, value: mono, range: fence) }

        func each(_ regex: NSRegularExpression, _ apply: (NSTextCheckingResult) -> Void) {
            regex.enumerateMatches(in: text, range: full) { m, _, _ in
                if let m, blocks.isProse(m.range.location) { apply(m) }
            }
        }
        each(heading) { m in
            let style = headingStyles[min(max(m.range(at: 1).length, 1), 6) - 1]
            let font = NSFontManager.shared.convert(NSFont.preferredFont(forTextStyle: style), toHaveTrait: .boldFontMask)
            storage.addAttribute(.font, value: font, range: m.range)
        }
        for link in WikiLinkFinder.find(in: text, blocks: blocks) {
            if link.isEmbed { storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: link.range) }   // shown in the inspector
            else if let url = WikiLinkURL.make(target: link.target, heading: link.heading) { storage.addAttribute(.link, value: url, range: link.range) }
        }
        each(task) { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: $0.range) }
        storage.endEditing()
    }
}
