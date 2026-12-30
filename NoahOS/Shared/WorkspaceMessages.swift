import SwiftUI

extension View {
    /// What the workspace has to tell the person, as alerts (`WorkspaceMessages`), the same on the Mac and the phone. Every window or tab that can cause them shows them.
    func showsWorkspaceMessages(of workspace: WorkspaceCore) -> some View { modifier(WorkspaceMessages(workspace: workspace)) }
}

/// Notices (such as edits that were kept as a copy, or what cleaning up a note's formatting found) and errors (an operation that was refused, a note that could not be saved).
private struct WorkspaceMessages: ViewModifier {
    @Bindable var workspace: WorkspaceCore

    func body(content: Content) -> some View {
        content
            .alert("Please Note", isPresented: .isPresent($workspace.notice)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(workspace.notice ?? "")
            }
            .alert("Couldn’t Finish That", isPresented: .isPresent($workspace.errorMessage)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(workspace.errorMessage ?? "")
            }
    }
}
