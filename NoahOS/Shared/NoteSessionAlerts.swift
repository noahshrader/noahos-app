import SwiftUI

extension View {
    /// What an open note's session asks of the person: the file changed under their edits and the two cannot be combined, or iCloud
    /// kept another version of it (which version to keep, shown by `NoteConflictSheet` and `NoteVersionSheet`; nothing is
    /// overwritten before they choose), the file is gone, and a save that failed. The same on the Mac and the phone.
    func noteSessionAlerts(_ session: NoteFileSession) -> some View { modifier(NoteSessionAlerts(session: session)) }
}

private struct NoteSessionAlerts: ViewModifier {
    @Bindable var session: NoteFileSession

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { choosesVersion }, set: { if !$0, choosesVersion { session.conflict = nil } })) {
                switch session.conflict {
                case .changedOnDisk(let onDisk)?: NoteConflictSheet(session: session, onDisk: onDisk)
                case .otherVersion(let other)?: NoteVersionSheet(session: session, other: other)
                default: EmptyView()
                }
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

    /// Whether the person is choosing between two versions of the note, in a sheet.
    private var choosesVersion: Bool {
        switch session.conflict {
        case .changedOnDisk?, .otherVersion?: true
        case .deletedOnDisk?, nil: false
        }
    }
}
