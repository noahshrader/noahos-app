import SwiftUI

/// The goals check's suggested tasks, at the top of the Tasks view, in a grey a shade lighter than a card's (the system's tertiary fill, which stands off the sidebar's surface),
/// its light bulb in the accent colour, as wide as the column's text (from the title's left to its sync icon's right): each one's title and, under it, its notes. Its handle drags
/// it to a day; under the pointer, a plus adds it to today and a cross dismisses it, and the context menu adds it to any day of the view. Added or dismissed, it leaves the box for good.
/// The heading, with how many there are, rolls them up and opens them, which the Mac keeps.
struct SuggestionsBox: View {
    let suggestions: [TaskSuggestion]
    @Environment(\.typography) private var typography
    @AppStorage(TasksModel.suggestionsCollapsedKey) private var isCollapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation { isCollapsed.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb").foregroundStyle(Color.accentColor)
                    Text("Suggestions").font(typography.font(.heading(5)))
                    Text("\(suggestions.count)").font(typography.font(.taskDate)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    FoldChevron(isFolded: isCollapsed).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Suggestions, \(suggestions.count)")
            .accessibilityHint(isCollapsed ? "Show" : "Hide")
            .accessibilityAddTraits(.isHeader)
            if !isCollapsed { ForEach(suggestions) { SuggestionRow(suggestion: $0) } }
        }
        .padding(.vertical, 10).padding(.horizontal, TaskRow.handleWidth)      // the same room at both sides; the rows' handles sit in the one at the left
        .background(RoundedRectangle(radius: Radius.panel).fill(Color(nsColor: .tertiarySystemFill)))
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
