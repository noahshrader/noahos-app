import Foundation

/// What the note's menu does to a note's file on the phone, which the Mac does in the open note's editor (`WorkspaceCore` has the rest of what changes the workspace).
extension PhoneWorkspace {
    /// Enables the note's properties or disables them, in its file, after what was typed in it is saved.
    func changeProperties(of id: String, _ change: PropertiesChange) {
        Task {
            await saveOpenNotes()
            _ = await perform("The properties of “\(FormatCleanup.displayName(of: id))” could not be changed") { root in
                try NoteProperties.apply(change, toFileAt: root.appendingPathComponent(id), on: Date())
                return Outcome(id: id)
            }
        }
    }
}
