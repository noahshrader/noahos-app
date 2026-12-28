import SwiftUI

/// Keeps the Tasks view's suggestions (`TasksModel.suggestions`) those of the open vault's goals check, and tells the vault when one is used (added to a day or dismissed).
/// A view of its own, behind the app's first view, so that only it is drawn again as the vault's notes change.
struct TaskSuggestionsFeed: View {
    let vault: VaultCore
    let tasks: TasksModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: vault.taskSuggestions, initial: true) { _, suggestions in tasks.suggestions = suggestions }
            .onAppear { tasks.suggestionUsed = { [weak vault] id in vault?.useSuggestion(id) } }
    }
}
