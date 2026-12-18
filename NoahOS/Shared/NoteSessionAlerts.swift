import SwiftUI

extension View {
    /// What an open note's session asks of the person: the file changed under their edits and the two cannot be combined (which
    /// version to keep, shown by `NoteConflictSheet`; nothing is overwritten before they choose), the file is gone, and a save
    /// that failed. The same on the Mac and the phone.
    func noteSessionAlerts(_ session: NoteFileSession) -> some View { modifier(NoteSessionAlerts(session: session)) }
}

private struct NoteSessionAlerts: ViewModifier {
    @Bindable var session: NoteFileSession

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { changedData != nil }, set: { if !$0, changedData != nil { session.conflict = nil } })) {
                if let onDisk = changedData { NoteConflictSheet(session: session, onDisk: onDisk) }
            }
            .alert("This Note Is Gone", isPresented: Binding(get: { session.conflict == .deletedOnDisk }, set: { if !$0, session.conflict == .deletedOnDisk { session.conflict = nil } })) {
                Button("Save Mine as a Copy") { Task { await session.saveMineAsCopy() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This note was deleted or moved after you opened it. Your edits are still here; you can save them as a new note.")
            }
            .alert("Couldn't Save", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(session.errorMessage ?? "") }
    }

    /// The file's bytes, when it changed under the person's edits and the two cannot be combined.
    private var changedData: Data? {
        if case .changedOnDisk(let data)? = session.conflict { return data }
        return nil
    }
}
