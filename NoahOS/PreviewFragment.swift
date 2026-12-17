import AppKit

/// What a line needs drawn that text attributes cannot do: the bullet or checkbox that stands in for a hidden list
/// marker, a quote's bar, a rule, a code block's background. Carried as an attribute on the line's text and drawn by
/// `PreviewFragment`.
final class PreviewDecoration: NSObject {
    enum Kind { case bullet, task(checked: Bool), quote(depth: Int), rule, codeBlock }

    static let key = NSAttributedString.Key("noahos.previewDecoration")

    let kind: Kind
    let indent: CGFloat      // for list items: the item's own indentation, before its bullet
    init(_ kind: Kind, indent: CGFloat = 0) { self.kind = kind; self.indent = indent }
}

/// A paragraph's layout fragment, drawing its `PreviewDecoration` around the text TextKit lays out.
final class PreviewFragment: NSTextLayoutFragment {
    var decoration: PreviewDecoration? {
        (textElement as? NSTextParagraph).flatMap { paragraph in
            paragraph.attributedString.length > 0 ? paragraph.attributedString.attribute(PreviewDecoration.key, at: 0, effectiveRange: nil) as? PreviewDecoration : nil
        }
    }

    private var container: (padding: CGFloat, width: CGFloat) {
        let c = textLayoutManager?.textContainer
        return (c?.lineFragmentPadding ?? 5, c?.size.width ?? layoutFragmentFrame.width)
    }

    /// First text line, relative to the fragment.
    private var firstLine: CGRect { textLineFragments.first?.typographicBounds ?? CGRect(x: 0, y: 0, width: 0, height: 20) }

    /// TextKit 2 trims a fragment's frame to its text, so the frame does not start at the container's left edge. This is
    /// how far that edge is to the left of the fragment's own origin.
    private var leftEdge: CGFloat { -layoutFragmentFrame.minX }

    /// The checkbox's hit area, relative to the fragment.
    var checkboxRect: CGRect? {
        guard let d = decoration, case .task = d.kind else { return nil }
        let line = firstLine, side: CGFloat = 16
        return CGRect(x: leftEdge + container.padding + d.indent, y: line.minY + (line.height - side) / 2, width: side, height: side)
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: leftEdge, y: 0, width: container.width, height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let decoration else { super.draw(at: point, in: context); return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let (padding, width) = container
        let height = layoutFragmentFrame.height
        let line = firstLine
        let left = point.x + leftEdge           // the container's left edge, in the drawing context

        if case .codeBlock = decoration.kind {
            NSColor.quaternaryLabelColor.withAlphaComponent(0.12).setFill()
            CGRect(x: left + padding - 4, y: point.y, width: width - 2 * padding + 8, height: height).fill()
        }
        super.draw(at: point, in: context)

        switch decoration.kind {
        case .bullet:
            NSColor.labelColor.setFill()
            let d: CGFloat = 5
            NSBezierPath(ovalIn: CGRect(x: left + padding + decoration.indent + 4, y: point.y + line.midY - d / 2, width: d, height: d)).fill()
        case .task(let checked):
            if let rect = checkboxRect {
                let name = checked ? "checkmark.circle.fill" : "circle"
                let palette: [NSColor] = checked ? [.white, .controlAccentColor] : [.secondaryLabelColor]
                let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular).applying(.init(paletteColors: palette))
                NSImage(systemSymbolName: name, accessibilityDescription: checked ? "Checked" : "Unchecked")?
                    .withSymbolConfiguration(config)?
                    .draw(in: rect.offsetBy(dx: point.x, dy: point.y), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .quote(let depth):
            NSColor.tertiaryLabelColor.setFill()
            for level in 0..<depth {
                NSBezierPath(roundedRect: CGRect(x: left + padding + CGFloat(level) * LivePreviewStyler.quoteStep + 2, y: point.y, width: 3, height: height),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
        case .rule:
            NSColor.separatorColor.setFill()
            CGRect(x: left + padding, y: point.y + line.midY - 0.5, width: width - 2 * padding, height: 1).fill()
        case .codeBlock:
            break
        }
    }
}
