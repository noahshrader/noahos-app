#if DEBUG
import AppKit

extension NSOutlineView {
    /// Debug builds only. Drops the row `from` as child `index` of the row `to` (`NSOutlineViewDropOnItemIndex`: on it), through
    /// the list's own data source as AppKit does it, since a scenario cannot move the pointer. Returns whether it was taken.
    func simulateDrop(row from: Int, onto to: Int, childIndex index: Int) async -> Bool {
        guard let source = dataSource, let dragged = item(atRow: from), let target = item(atRow: to),
              let writer = source.outlineView?(self, pasteboardWriterForItem: dragged) else { return false }
        // only what the app reads: the file promise SwiftUI adds can be received in a real drag only
        let board = NSPasteboard(name: NSPasteboard.Name("devdrop-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([writer])
        let json = board.data(forType: .init("public.json"))
        board.clearContents()
        guard let json else { return false }
        board.setData(json, forType: .init("public.json"))
        let row = rect(ofRow: to)
        let info = FakeDrag(board: board, window: window, point: convert(NSPoint(x: row.midX, y: row.maxY), to: nil), source: self)
        return await withCheckedContinuation { done in
            RunLoop.main.perform {   // outside any Swift task, as AppKit calls it
                MainActor.assumeIsolated {
                    let allowed = source.outlineView?(self, validateDrop: info, proposedItem: target, proposedChildIndex: index) ?? []
                    done.resume(returning: !allowed.isEmpty && source.outlineView?(self, acceptDrop: info, item: target, childIndex: index) == true)
                }
            }
        }
    }
}

private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingSource: Any?
    init(board: NSPasteboard, window: NSWindow?, point: NSPoint, source: Any?) { draggingPasteboard = board; draggingDestinationWindow = window; draggingLocation = point; draggingSource = source }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { 4242 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
#endif
