import AppKit

/// What every title written in place on the Mac is: the note's, a reminder's. An AppKit text view whose one layout is what it is measured by (`fittingHeight`), what it draws and what it is
/// edited in, so a title is always as tall as the lines it is on, and wraps when the text needs a next line and not before. (SwiftUI's vertical `TextField` and an `NSTextField` ask for a height
/// laid out a few points narrower than the text is drawn, which gave a title just short of the column's width a blank line under it; and an `NSTextField` is edited in a field editor that
/// wraps at a width of its own.) It tells when it takes the keyboard and lets it go, and draws a placeholder while it is empty.
final class TitleTextView: NSTextView {
    var focusChanged: (Bool) -> Void = { _ in }
    var placeholder: NSAttributedString? { didSet { if string.isEmpty { needsDisplay = true } } }

    /// Sets the view up as a title: plain text, the text from the view's own edge (as a checkbox's column ends, or the note's text starts) and laid out at the view's width.
    func prepareAsTitle() {
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
    }

    /// The height of the title laid out at `width`: the same container it is drawn in, laid out once. An empty title is one line (the placeholder's).
    func fittingHeight(width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let line = (typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight ?? font?.boundingRectForFont.height ?? 0
        return (string.isEmpty ? line : layout.usedRect(for: container).height).rounded(.up)
    }

    /// Whether the caret is on the title's last line, where Down leaves it.
    var caretIsOnLastLine: Bool {
        guard let layout = layoutManager, layout.numberOfGlyphs > 0 else { return true }
        let glyph = min(layout.glyphIndexForCharacter(at: selectedRange().upperBound), layout.numberOfGlyphs - 1)
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY >= layout.lineFragmentRect(forGlyphAt: layout.numberOfGlyphs - 1, effectiveRange: nil).minY
    }

    /// Shows `text` in `layout` (`Typography.titleAttributes`) and `color`, with `hint` as the placeholder; what is typed next is in the same. A title being edited keeps its text, which is the
    /// person's until the field is left, and takes only a change of type; one that is not is set to `text` (a rename elsewhere), struck through if `struck`.
    func show(_ text: String, hint: String, layout: [NSAttributedString.Key: Any], color: NSColor, struck: Bool = false) {
        let hint = NSAttributedString(string: hint, attributes: layout.merging([.foregroundColor: NSColor.placeholderTextColor]) { $1 })
        if placeholder?.isEqual(to: hint) != true { placeholder = hint }
        var attributes = layout.merging([.foregroundColor: color]) { $1 }
        typingAttributes = attributes
        if window?.firstResponder === self {
            if font != layout[.font] as? NSFont { textStorage?.addAttributes(attributes, range: NSRange(location: 0, length: (string as NSString).length)) }
        } else {
            if struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            let shown = NSAttributedString(string: text, attributes: attributes)
            if !attributedString().isEqual(to: shown) { textStorage?.setAttributedString(shown) }
        }
    }

    /// Replaces the text, in the attributes the title is typed in: setting `string` would leave it in the plain ones.
    func setText(_ text: String) {
        textStorage?.setAttributedString(NSAttributedString(string: text, attributes: typingAttributes))
    }

    /// Joins the line breaks in the text (a pasted one) into spaces, each for one, so the selection stays where it is; whether there were any.
    @discardableResult func joinLines() -> Bool {
        guard string.rangeOfCharacter(from: .newlines) != nil else { return false }
        let joined = String(String.UnicodeScalarView(string.unicodeScalars.map { CharacterSet.newlines.contains($0) ? " " : $0 }))
        let selection = selectedRange()
        setText(joined)
        setSelectedRange(selection)
        return true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focusChanged(true)
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))      // no selection left drawn
        focusChanged(false)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, let placeholder { placeholder.draw(at: textContainerOrigin) }
    }
}

extension Typography {
    /// A title's text in `role` as a `TitleTextView` sets it: each line the role's height, as the editor sets its lines and as the checkbox beside a task title's first is, and the text centred in it.
    func titleAttributes(_ role: Role) -> [NSAttributedString.Key: Any] {
        let font = platformFont(role)
        let lines = NSMutableParagraphStyle()
        lines.minimumLineHeight = fixedLineHeight(role, font: font)
        lines.maximumLineHeight = lines.minimumLineHeight
        return [.font: font, .paragraphStyle: lines, .baselineOffset: lineCentering(role, font: font)]
    }
}
