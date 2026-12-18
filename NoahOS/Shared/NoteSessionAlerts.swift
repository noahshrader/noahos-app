import SwiftUI

extension View {
    /// The alerts of an open note's session: the file changed under the person's edits (which version to keep, nothing is overwritten
    /// before they choose), the file is gone, and a save that failed. The same on the Mac and the phone.
    func noteSessionAlerts(_ session: NoteFileSession) -> some View { modifier(NoteSessionAlerts(session: session)) }
}

private struct NoteSessionAlerts: ViewModifier {
    @Bindable var session: NoteFileSession

    func body(content: Content) -> some View {
        content
            .alert(conflictTitle, isPresented: Binding(get: { session.conflict != nil }, set: { if !$0 { session.conflict = nil } }), presenting: session.conflict) { conflict in
                switch conflict {
                case .changedOnDisk(let onDisk):
                    Button("Keep My Version") { Task { await session.keepMine(overwriting: onDisk) } }
                    Button("Save Mine as a Copy") { Task { await session.saveMineAsCopy() } }
                    Button("Use Version on Disk", role: .destructive) { Task { await session.useDiskVersion() } }
                    Button("Cancel", role: .cancel) {}
                case .deletedOnDisk:
                    Button("Save Mine as a Copy") { Task { await session.saveMineAsCopy() } }
                    Button("Cancel", role: .cancel) {}
                }
            } message: { conflict in
                switch conflict {
                case .changedOnDisk: Text("Something else changed this note after you opened it. Nothing has been overwritten. Choose which version to keep.")
                case .deletedOnDisk: Text("This note was deleted or moved after you opened it. Your edits are still here; you can save them as a new note.")
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(session.errorMessage ?? "") }
    }

    private var conflictTitle: String {
        if case .deletedOnDisk? = session.conflict { return "This Note Is Gone" }
        return "This Note Changed on Disk"
    }
}
