import SwiftUI

/// The goals check's suggested tasks, the first section of the Tasks view, made as every day's is: a heading (`SidebarHeading`, in the secondary colour where a day's is primary, how
/// many there are where a day has its date) that rolls them up, and the suggestions as rows (`TaskLine`: the checkbox, the title). They start rolled up each time. Its rows' handle drags
/// one to a day; under the pointer, a plus adds it to today and a cross dismisses it, and the context menu adds it to any day of the view. Added or dismissed, it leaves the section for good.
struct SuggestionsSection: View {
    let suggestions: [TaskSuggestion]      // shown first in the column, so its heading is on the line of the sidebar's header
    @Environment(\.typography) private var typography
    @State private var isCollapsed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarHeading(title: "Suggestions", detail: "\(suggestions.count)", color: .secondary,
                           fold: .init(isCollapsed: isCollapsed, toggle: { withAnimation { isCollapsed.toggle() } }), lineHeight: HeaderIcon.boxSide)
                .padding(.bottom, TaskRow.headingGap)
            if !isCollapsed { ForEach(suggestions) { SuggestionRow(suggestion: $0) } }
            Color.clear.frame(height: typography.taskSectionSpacing).accessibilityHidden(true)
        }
    }
}

/// A suggestion as a reminder's row is laid out (`TaskLine`, `handleAndActions`): its title, a handle at the left and its buttons at the right under the pointer. Its notes show when
/// the pointer rests on it, as a tooltip. Its checkbox is not one to tick, as a new reminder's line has none.
private struct SuggestionRow: View {
    let suggestion: TaskSuggestion
    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography
    @State private var isHovered = false

    var body: some View {
        TaskLine {
            Text(suggestion.title).font(typography.font(.taskTitle))
        } trailing: { EmptyView() }
        .handleAndActions(payload: suggestion.dragID, isHovered: $isHovered,
                          actions: [RowAction(label: "Add to Today", symbol: "plus") { tasks.add(suggestion, on: tasks.today) },
                                    RowAction(label: "Dismiss suggestion", symbol: "xmark") { tasks.dismiss(suggestion) }])
        .help(suggestion.notes)
        .contextMenu {
            Menu("Add to", systemImage: "calendar.badge.plus") {
                ForEach(tasks.suggestionDays) { section in
                    Button(section.title) { tasks.add(suggestion, to: section) }
                }
            }
            Button("Dismiss", systemImage: "xmark") { tasks.dismiss(suggestion) }
        }
        .padding(.leading, -TaskRow.handleWidth)
        .accessibilityElement(children: .combine)
        .accessibilityHint(suggestion.notes)
        .accessibilityAction(named: "Add to Today") { tasks.add(suggestion, on: tasks.today) }
        .accessibilityAction(named: "Dismiss") { tasks.dismiss(suggestion) }
    }
}
