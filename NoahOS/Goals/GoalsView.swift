import SwiftUI

/// The Goals view, in the right sidebar beside Tasks: the weekly goals check's results (`GoalsPage`), with tabs at the top that lead to
/// its sections and follow as it scrolls.
struct GoalsView: View {
    @Environment(VaultStore.self) private var store
    @State private var section: GoalsSection? = .overview

    var body: some View {
        let content = store.goalsContent
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SidebarTitle(title: GoalsPage.title(of: content))
                GoalsPage(content: content, progressNote: store.state.goals.progressNote)
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
        }
        .scrollPosition(id: $section, anchor: .top)
        .sidebarTabs(tabs(of: content), selection: Binding(get: { section }, set: { next in withAnimation(WindowLayout.animation) { section = next } }))
    }

    /// A tab for each section there is something to show in.
    private func tabs(of content: GoalsContent) -> [SidebarTabs<GoalsSection>.Item] {
        guard case .ready(let dashboard, let areas) = content else { return [] }
        return GoalsSection.allCases.filter { $0 != .areas || AreasSection.hasContent(dashboard, areas) }.map { .init(id: $0, title: $0.title) }
    }
}
