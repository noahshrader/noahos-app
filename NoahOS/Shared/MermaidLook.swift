#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// How a Mermaid diagram looks in a note: the diagram `MermaidRenderer` has drawn, centred in the text's column and no wider than it nor
/// taller than the most a diagram is given, in the light or the dark drawing as the window's appearance is. Made by `LivePreviewStyler` for
/// the lines of a diagram's code block and drawn by `PreviewFragment` in the room those lines leave; the Markdown stays the text underneath.
final class MermaidLook {
    /// The room the look takes: the column's width, and as tall as the diagram is drawn with its margin above and below it (`Typography.diagramMargin`).
    let size: CGSize
    /// The room above and below the diagram.
    private let margin: CGFloat
    private let diagram: MermaidRenderer.Diagram
    /// The diagram's size as drawn.
    private let drawn: CGSize

    /// `diagram` in a column `width` wide.
    init(_ diagram: MermaidRenderer.Diagram, width: CGFloat, typography: Typography) {
        self.diagram = diagram
        // a diagram is dense, so it is given twice the height a picture is; one that is wider or taller is made smaller, all of it
        let scale = min(1, width / diagram.size.width, typography.embedMaxHeight * 2 / diagram.size.height)
        drawn = CGSize(width: (diagram.size.width * scale).rounded(), height: (diagram.size.height * scale).rounded())
        margin = typography.diagramMargin
        size = CGSize(width: width, height: drawn.height + 2 * margin)
    }

    /// Draws the diagram with the top left of its room at `origin`, in a context whose y axis points down (a text view's, or SwiftUI's), in the dark drawing where `dark` says
    /// so (by default, where what is being drawn is in the dark appearance).
    func draw(at origin: CGPoint, in context: CGContext, dark: Bool = Palette.isDarkAppearance) {
        guard let page = diagram.page(dark: dark) else { return }
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        // a PDF page has its origin at the bottom left: turned over, and scaled to the size it is drawn at
        context.translateBy(x: origin.x + ((size.width - drawn.width) / 2).rounded(), y: origin.y + margin + drawn.height)
        context.scaleBy(x: drawn.width / box.width, y: -drawn.height / box.height)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(page)
    }
}
