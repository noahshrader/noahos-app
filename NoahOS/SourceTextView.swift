import SwiftUI
import AppKit

/// Read-only display of a note's Markdown *source*. The text is shown exactly as stored; styling is attributes only.
/// Fonts and colors are system text styles and semantic colors. TextKit 2 (never touch `.layoutManager`: it downgrades to TextKit 1).
struct SourceTextView: NSViewRepresentable {
    let text: String
    let identity: String   // note id; scroll position resets when it changes

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 20, height: 16)
        tv.isAutomaticLinkDetectionEnabled = false
        tv.setAccessibilityLabel("Note text")
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.lastText != text || context.coordinator.lastIdentity != identity else { return }
        let tv = scroll.documentView as! NSTextView
        tv.string = text
        if let storage = tv.textStorage { SourceStyle.apply(to: storage) }
        if context.coordinator.lastIdentity != identity { tv.scrollToBeginningOfDocument(nil) }
        context.coordinator.lastText = text
        context.coordinator.lastIdentity = identity
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var lastText = ""; var lastIdentity = "" }
}

enum SourceStyle {
    private static let wikilink = try! NSRegularExpression(pattern: #"!?\[\[[^\]\n]+\]\]"#)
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
        each(wikilink) { storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: $0.range) }
        each(task) { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: $0.range) }
        storage.endEditing()
    }
}
