import SwiftUI

extension View {
    /// What swiping a note's row does, the same on the Mac (two fingers on the trackpad) and the phone. From the leading edge, a swipe all
    /// the way pins the note, or takes its pin away. From the trailing edge there is a Delete button and nothing more: a long swipe does not
    /// delete, and the button only asks (`confirmingDeletion`).
    func noteRowSwipeActions(isPinned: Bool, togglePin: @escaping () -> Void, requestDelete: @escaping () -> Void) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            PinButton(isPinned: isPinned, action: SwipeSettle.after(togglePin)).tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            DeleteButton(action: requestDelete)
        }
    }
}

/// A pin moves the row to another section (or takes a section away), which on the Mac, while AppKit is still animating the row's swipe closed, ends in an exception in its table (the swipe's
/// animation finds the row gone): so what a swipe does to the list waits for the animation. The phone's list is not asked to wait.
private enum SwipeSettle {
    #if os(macOS)
    /// How long AppKit takes to close a swiped row, and a little more.
    private static let delay = Duration.milliseconds(450)

    static func after(_ action: @escaping () -> Void) -> () -> Void {
        { Task { @MainActor in try? await Task.sleep(for: delay); action() } }
    }
    #else
    static func after(_ action: @escaping () -> Void) -> () -> Void { action }
    #endif
}
