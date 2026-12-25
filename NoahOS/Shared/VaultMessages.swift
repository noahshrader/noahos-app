import SwiftUI

extension View {
    /// What the vault has to tell the person, as alerts (`VaultMessages`), the same on the Mac and the phone. Every window or tab that can cause them shows them.
    func showsVaultMessages(of vault: VaultCore) -> some View { modifier(VaultMessages(vault: vault)) }
}

/// Notices (such as edits that were kept as a copy, or what cleaning up a note's formatting found) and errors (an operation that was refused, a note that could not be saved).
private struct VaultMessages: ViewModifier {
    @Bindable var vault: VaultCore

    func body(content: Content) -> some View {
        content
            .alert("Please Note", isPresented: .isPresent($vault.notice)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(vault.notice ?? "")
            }
            .alert("Couldn’t Finish That", isPresented: .isPresent($vault.errorMessage)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(vault.errorMessage ?? "")
            }
    }
}
