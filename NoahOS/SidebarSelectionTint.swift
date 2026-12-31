import AppKit
import SwiftUI

/// Paints the sidebar's selection in the Noah Shrader theme's accent (`AccentChoice`), where AppKit paints it in the system's. Placed behind a sidebar list (`.background`).
///
/// A `List` in the sidebar style draws its selection as a visual-effect view of the selection material, under the row's content, which is the system's accent whatever the app's tint.
/// So, in the rows of the lists this is behind, a view of the accent's solid shade (`AccentChoice.deep`, which white reads on) is laid inside that effect view, which is clipped to the selection's
/// rounded shape and so clips it too: the selection keeps its exact place and shape, and the row stays selected as AppKit knows it, so its text is still white on it and the selection still
/// turns grey when the window or the list is not the one in use (the accent is laid over the emphasized selection only). Elsewhere, and in the default theme, the selection is the system's.
struct SidebarSelectionTint: NSViewRepresentable {
    /// The accent to paint, nil for the system's.
    let accent: AccentChoice?

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.accent = accent; view.attach() }

    final class Anchor: NSView {
        var accent: AccentChoice?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.attach() }   // the list is a sibling, and is not there yet
        }

        func attach() {
            guard let outline = coveredList?.documentView as? NSOutlineView else { return }
            SidebarSelectionTint.mark(outline, accent)
            outline.enumerateAvailableRowViews { row, _ in
                SidebarSelectionTint.install(on: type(of: row))
                SidebarSelectionTint.refresh(row)
            }
        }
    }

    // MARK: The lists painted, and their accent

    nonisolated(unsafe) private static var accentKey: UInt8 = 0

    /// Marks `outline` as one whose selection is painted in `accent` (nil: the system's).
    private static func mark(_ outline: NSOutlineView, _ accent: AccentChoice?) {
        objc_setAssociatedObject(outline, &accentKey, accent?.rawValue, .OBJC_ASSOCIATION_COPY_NONATOMIC)
    }

    private static func accent(of row: NSTableRowView) -> AccentChoice? {
        guard let table = row.superview as? NSTableView, let name = objc_getAssociatedObject(table, &accentKey) as? String else { return nil }
        return AccentChoice(rawValue: name)
    }

    // MARK: The rows

    private static var installed = Set<ObjectIdentifier>()

    /// Has the rows of SwiftUI's row-view class lay the accent again whenever their selection, their emphasis or their layout (where AppKit adds the selection's view) changes. Wrapped on
    /// the class, once, so it holds for every row the list makes or reuses; a row of a list that is not marked is left as the system draws it.
    private static func install(on type: AnyClass) {
        guard installed.insert(ObjectIdentifier(type)).inserted else { return }
        for selector in [#selector(setter: NSTableRowView.isSelected), #selector(setter: NSTableRowView.isEmphasized)] {
            guard let method = class_getInstanceMethod(type, selector) else { continue }
            typealias Function = @convention(c) (NSTableRowView, Selector, Bool) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
            let wrapped: @convention(block) (NSTableRowView, Bool) -> Void = { row, on in
                original(row, selector, on)
                refresh(row)
            }
            class_replaceMethod(type, selector, imp_implementationWithBlock(wrapped), method_getTypeEncoding(method))
        }
        let layout = #selector(NSView.layout)
        if let method = class_getInstanceMethod(type, layout) {
            typealias Function = @convention(c) (NSTableRowView, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
            let wrapped: @convention(block) (NSTableRowView) -> Void = { row in
                original(row, layout)
                refresh(row)
            }
            class_replaceMethod(type, layout, imp_implementationWithBlock(wrapped), method_getTypeEncoding(method))
        }
    }

    /// Lays the accent in `row`'s selection, or takes it away, as the row is now.
    fileprivate static func refresh(_ row: NSTableRowView) {
        guard let selection = row.subviews.lazy.compactMap({ $0 as? NSVisualEffectView }).first(where: { $0.material == .selection }) else { return }
        let existing = selection.subviews.lazy.compactMap { $0 as? AccentFill }.first
        guard let accent = accent(of: row), row.isSelected, row.isEmphasized else { existing?.isHidden = true; return }
        let fill = existing ?? {
            let fill = AccentFill(frame: selection.bounds)
            fill.autoresizingMask = [.width, .height]
            selection.addSubview(fill)
            return fill
        }()
        fill.accent = accent
        fill.isHidden = false
    }
}

/// The accent's solid shade, filling the selection's view (which clips it to the selection's shape).
private final class AccentFill: NSView {
    var accent = AccentChoice.standard { didSet { if accent != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = CGColor(srgbRed: accent.deep.red, green: accent.deep.green, blue: accent.deep.blue, alpha: 1) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }      // clicks are the row's
}
