import SwiftUI

/// The goals check's suggested tasks, at the top of the Tasks view, in a pill (`Pill`: an accordion) as wide as the column's text (from the title's left to its sync icon's right),
/// its light bulb in the accent colour: each one's title and, under it, its notes. Its handle drags it to a day; under the pointer, a plus adds it to today and a cross dismisses
/// it, and the context menu adds it to any day of the view. Added or dismissed, it leaves the box for good. The heading, with how many there are, opens them; they start rolled up.
struct SuggestionsBox: View {
    let suggestions: [TaskSuggestion]
    @Environment(\.typography) private var typography
    @State private var isCollapsed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PillAccordionHeading(title: "Suggestions", systemImage: "lightbulb", count: suggestions.count, isCollapsed: isCollapsed) { withAnimation { isCollapsed.toggle() } }
            if !isCollapsed { ForEach(suggestions) { SuggestionRow(suggestion: $0) } }
        }
        .pill()      // the rows' handles sit in the room at its left, which is as wide as a handle (`TaskRow.handleWidth`)
        .padding(.bottom, typography.taskSectionSpacing)
    }
}

private struct SuggestionRow: View {
    let suggestion: TaskSuggestion
    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography
    @State private var isHovered = false

    private var firstLineHeight: CGFloat { typography.lineHeight(.taskTitle) + 2 * typography.taskRowPadding }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(suggestion.title).font(typography.font(.taskTitle))
            if !suggestion.notes.isEmpty { Text(suggestion.notes).font(typography.font(.taskDetail)).foregroundStyle(.secondary).lineLimit(3) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, typography.taskRowPadding)
        .overlay(alignment: .topTrailing) {
            if isHovered {
                RowActions(actions: [RowAction(label: "Add to Today", symbol: "plus") { tasks.add(suggestion, on: tasks.today) },
                                     RowAction(label: "Dismiss suggestion", symbol: "xmark") { tasks.dismiss(suggestion) }])
                    .frame(height: firstLineHeight)
            }
        }
        .padding(.leading, TaskRow.handleWidth)
        .overlay(alignment: .topLeading) { TaskDragHandle(payload: suggestion.dragID, height: firstLineHeight).opacity(isHovered ? 1 : 0) }
        .padding(.leading, -TaskRow.handleWidth)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Menu("Add to", systemImage: "calendar.badge.plus") {
                ForEach(tasks.suggestionDays) { section in
                    Button(section.title) { tasks.add(suggestion, to: section) }
                }
            }
            Button("Dismiss", systemImage: "xmark") { tasks.dismiss(suggestion) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Add to Today") { tasks.add(suggestion, on: tasks.today) }
        .accessibilityAction(named: "Dismiss") { tasks.dismiss(suggestion) }
    }
}
