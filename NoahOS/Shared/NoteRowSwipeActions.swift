import SwiftUI

extension View {
    /// What swiping a note's row does, the same on the Mac (two fingers on the trackpad) and the phone. From the leading edge, a swipe all
    /// the way pins the note, or takes its pin away (not on a note that cannot be pinned, `VaultCore.canPin`). From the trailing edge there is a Delete button and nothing more: a long swipe does not
    /// delete, and the button only asks (`confirmingDeletion`).
    func noteRowSwipeActions(canPin: Bool, isPinned: Bool, togglePin: @escaping () -> Void, requestDelete: @escaping () -> Void) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            if canPin { PinButton(isPinned: isPinned, action: togglePin).tint(.orange) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            DeleteButton(action: requestDelete)
        }
    }
}
