import SwiftUI

/// Keeps the Tasks view's suggestions (`TasksModel.suggestions`) those of the open workspace's goals check, and tells the workspace when one is used (added to a day or dismissed).
/// A view of its own, behind the app's first view, so that only it is drawn again as the workspace's notes change.
struct TaskSuggestionsFeed: View {
    let workspace: WorkspaceCore
    let tasks: TasksModel

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: workspace.taskSuggestions, initial: true) { _, suggestions in tasks.suggestions = suggestions }
            .onAppear { tasks.suggestionUsed = { [weak workspace] id in workspace?.useSuggestion(id) } }
    }
}
