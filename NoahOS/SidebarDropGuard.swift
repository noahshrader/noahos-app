import AppKit
import SwiftUI

/// Keeps a drop in the sidebar from crashing the app. Placed behind the list (`.background`).
///
/// SwiftUI's `List` lets a folder be dropped on a row or between rows, through AppKit's outline view. Just under a row, with
/// the pointer a little to the right, AppKit offers the drop as that row's first child. For a row showing nothing under it (a
/// folder with no subfolders, or a closed one) SwiftUI accepts the offer and then looks up the child before the first:
/// "index -1 out of bounds". Such an offer is turned into the one that is meant, the place right below the row at its own
/// level, before SwiftUI sees it. Everything else about the drag is SwiftUI's own.
struct SidebarDropGuard: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.attach() }

    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.attach() }   // the list is a sibling, and is not there yet
        }

        func attach() {
            guard let source = (coveredList?.documentView as? NSOutlineView)?.dataSource else { return }
            SidebarDropGuard.install(on: source)
        }
    }

    private static var guarded = Set<ObjectIdentifier>()

    /// Wraps the two drop methods of the list's data source. They are wrapped on its class, which is SwiftUI's for lists
    /// selecting a `SidebarItem` (this one only), so it holds if SwiftUI makes the list again.
    private static func install(on source: NSOutlineViewDataSource) {
        guard let type: AnyClass = object_getClass(source), guarded.insert(ObjectIdentifier(type)).inserted else { return }

        let validate = #selector(NSOutlineViewDataSource.outlineView(_:validateDrop:proposedItem:proposedChildIndex:))
        if let method = class_getInstanceMethod(type, validate) {
            typealias Function = @convention(c) (AnyObject, Selector, NSOutlineView, AnyObject, AnyObject?, Int) -> UInt
            let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
            let wrapped: @convention(block) (AnyObject, NSOutlineView, AnyObject, AnyObject?, Int) -> UInt = { source, outline, info, item, index in
                let place = meant(item, index, in: outline)
                if place.index != index { outline.setDropItem(place.item, dropChildIndex: place.index) }   // where the line is drawn, and what is dropped on
                return original(source, validate, outline, info, place.item, place.index)
            }
            class_replaceMethod(type, validate, imp_implementationWithBlock(wrapped), method_getTypeEncoding(method))
        }

        let accept = #selector(NSOutlineViewDataSource.outlineView(_:acceptDrop:item:childIndex:))
        if let method = class_getInstanceMethod(type, accept) {
            typealias Function = @convention(c) (AnyObject, Selector, NSOutlineView, AnyObject, AnyObject?, Int) -> Bool
            let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
            let wrapped: @convention(block) (AnyObject, NSOutlineView, AnyObject, AnyObject?, Int) -> Bool = { source, outline, info, item, index in
                let place = meant(item, index, in: outline)
                return original(source, accept, outline, info, place.item, place.index)
            }
            class_replaceMethod(type, accept, imp_implementationWithBlock(wrapped), method_getTypeEncoding(method))
        }
    }

    /// The place a drop offered as child `index` of `item` is meant for.
    private static func meant(_ item: AnyObject?, _ index: Int, in outline: NSOutlineView) -> (item: AnyObject?, index: Int) {
        guard let item, index != NSOutlineViewDropOnItemIndex, outline.numberOfChildren(ofItem: item) == 0 else { return (item, index) }
        let position = outline.childIndex(forItem: item)
        guard position >= 0 else { return (item, NSOutlineViewDropOnItemIndex) }
        return (outline.parent(forItem: item) as AnyObject?, position + 1)
    }
}
