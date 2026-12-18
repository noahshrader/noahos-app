import SwiftUI

extension View {
    /// What swiping a note's row does, the same on the Mac (two fingers on the trackpad) and the phone. From the leading edge, a swipe all
    /// the way pins the note, or takes its pin away. From the trailing edge there is a Delete button and nothing more: a long swipe does not
    /// delete, and the button only asks (`confirmingNoteDeletion`).
    func noteRowSwipeActions(isPinned: Bool, togglePin: @escaping () -> Void, requestDelete: @escaping () -> Void) -> some View {
        swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin", action: togglePin).tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive, action: requestDelete)
        }
    }

    /// The question that comes before a note is deleted: it is asked when `note` is set, and the note is deleted only if it is answered yes.
    func confirmingNoteDeletion(of note: Binding<NoteRecord?>, delete: @escaping (NoteRecord) -> Void) -> some View {
        confirmationDialog(
            note.wrappedValue.map { "Delete “\($0.title)”?" } ?? "",
            isPresented: Binding(get: { note.wrappedValue != nil }, set: { if !$0 { note.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: note.wrappedValue
        ) { note in
            #if os(macOS)
            Button("Move to Trash", role: .destructive) { delete(note) }
            #else
            Button("Delete", role: .destructive) { delete(note) }
            #endif
        } message: { _ in
            #if os(macOS)
            Text("It goes to the Trash, and can be put back from there.")
            #else
            Text("It is deleted from the vault, on every device.")
            #endif
        }
    }
}
