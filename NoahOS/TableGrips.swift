import AppKit

/// The handle at the top of a table's column, or at the left of its row, while a cell of it is edited. A click opens the menu of what
/// can be done with the column or row, a drag moves it. The table's header row cannot be moved (a Markdown table has its header
/// first), so its handle only clicks.
final class TableGrip: NSView {
    enum Axis { case column, row }

    let axis: Axis
    var isDraggable = true { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    /// While it is dragged and when it is let go: where the pointer is, in the text view's coordinates.
    var onDrag: ((NSPoint) -> Void)?
    var onDrop: ((NSPoint) -> Void)?

    static let length: CGFloat = 26, thickness: CGFloat = 12
    private var pressedAt: NSPoint?
    private var isDragging = false { didSet { needsDisplay = true } }
    private var isHovered = false { didSet { needsDisplay = true } }

    init(axis: Axis) {
        self.axis = axis
        super.init(frame: NSRect(origin: .zero, size: axis == .column ? NSSize(width: Self.length, height: Self.thickness) : NSSize(width: Self.thickness, height: Self.length)))
        setAccessibilityRole(.button)
        setAccessibilityLabel(axis == .column ? "Column options" : "Row options")
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.thickness / 2, yRadius: Self.thickness / 2)
        (isDragging ? NSColor.controlAccentColor : isHovered ? NSColor.controlColor : NSColor.windowBackgroundColor).setFill()
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.lineWidth = 1
        shape.stroke()
        (isDragging ? NSColor.white : NSColor.secondaryLabelColor).setFill()
        for i in -1...1 {
            let center = axis == .column ? NSPoint(x: bounds.midX + CGFloat(i) * 5, y: bounds.midY) : NSPoint(x: bounds.midX, y: bounds.midY + CGFloat(i) * 5)
            NSBezierPath(ovalIn: NSRect(x: center.x - 1.25, y: center.y - 1.25, width: 2.5, height: 2.5)).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }

    private func point(of event: NSEvent) -> NSPoint { superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow }

    override func mouseDown(with event: NSEvent) { pressedAt = event.locationInWindow; isDragging = false }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedAt, isDraggable else { return }
        if !isDragging {
            guard hypot(event.locationInWindow.x - pressedAt.x, event.locationInWindow.y - pressedAt.y) > 3 else { return }
            isDragging = true
        }
        onDrag?(point(of: event))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedAt = nil; isDragging = false }
        guard pressedAt != nil else { return }
        if isDragging { onDrop?(point(of: event)) } else { onClick?() }
    }
}

/// The line that shows where a dragged row or column will be put.
final class TableDropLine: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        layer?.cornerRadius = 1.5
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateLayer() { layer?.backgroundColor = NSColor.controlAccentColor.cgColor }
    override var wantsUpdateLayer: Bool { true }
}
