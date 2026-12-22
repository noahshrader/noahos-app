import SwiftUI

/// The column at the right of the note panel, opened from the header's right sidebar button: the Tasks view, the person's
/// Apple Reminders laid out by day, or the Feed, as the header's icons choose.
struct RightSidebarView: View {
    /// From the column's edge to the text of its headings and rows.
    static let contentInset: CGFloat = 20

    @Environment(TasksModel.self) private var tasks
    @AppStorage(WindowLayout.rightSidebarTab) private var tab = RightSidebarTab.tasks

    var body: some View {
        ZStack(alignment: .top) {
            switch tab {
            case .tasks:
                switch tasks.access {
                case .granted: TaskList()
                case .notDetermined: TasksAccessNotice(denied: false)
                case .denied: TasksAccessNotice(denied: true)
                }
            case .feed: FeedView()
            }
        }
        .task { await tasks.start() }
    }
}

/// The column's header, in the window's top strip: a tab for each thing it shows, and to the left of the button that closes the
/// column, one that brings the reminders up to date (they also update by themselves). Laid over the panel by `NotePanel`, above
/// the blur that the strip puts over what scrolls under it.
struct RightSidebarHeader: View {
    @Environment(TasksModel.self) private var tasks
    @AppStorage(WindowLayout.rightSidebarTab) private var selected = RightSidebarTab.tasks

    var body: some View {
        HStack(spacing: HeaderIcon.spacing) {
            ForEach(RightSidebarTab.allCases, id: \.self) { tab in
                let isSelected = tab == selected
                Button { selected = tab } label: { HeaderIcon(systemImage: tab.symbol, isOn: isSelected) }
                    .buttonStyle(HeaderIconButtonStyle())
                    .help(tab.title)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            if selected == .tasks, tasks.access == .granted {
                Button { Task { await tasks.refresh() } } label: {
                    if tasks.isSyncing { ProgressView().controlSize(.small).frame(width: HeaderIcon.boxSide, height: HeaderIcon.boxSide) }
                    else { HeaderIcon(systemImage: "arrow.clockwise") }
                }
                .buttonStyle(HeaderIconButtonStyle())
                .help("Sync with Reminders")
                .accessibilityLabel("Sync Reminders")
                .padding(.trailing, HeaderIcon.boxSide + HeaderIcon.spacing)   // the button that closes the column is over this corner
            }
        }
        .padding(.leading, RightSidebarView.contentInset - (HeaderIcon.boxSide - HeaderIcon.glyphSize) / 2)   // the first icon's glyph is where the text starts
        .padding(.trailing, DetailToolbar.trailingInset)
        .frame(height: WindowLayout.topStripHeight)
    }
}

/// The days, one under another, each with its reminders; the first day's heading starts below the top strip and what scrolls
/// up passes under it. A plain stack, not a lazy one: the rows' heights (their titles wrap) are known only once they are laid
/// out, so a lazy stack's estimate of the whole is corrected as the person scrolls, and the scroll view jumps by the difference,
/// which shows as a jitter when the list is pulled past its top. The days and months are few (a week and a set number of months), so
/// there is nothing to gain from laziness.
private struct TaskList: View {
    @Environment(TasksModel.self) private var tasks
    /// The headings rolled up, which stay so the next time (`CollapsedSections`, as on the phone).
    @State private var collapsed = CollapsedSections.load()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let message = tasks.message { TasksMessage(text: message) { tasks.message = nil } }
                ForEach(tasks.sections) { section in
                    TaskSectionView(section: section, isCollapsed: collapsed.isCollapsed(section),
                                    toggle: { withAnimation { collapsed.toggle(section, among: tasks.sections) } },
                                    expand: { withAnimation { collapsed.expand(section) } })
                }
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, 24)
        }
        .contentMargins(.top, WindowLayout.topStripHeight, for: .scrollContent)
        .onChange(of: collapsed) { collapsed.save() }
        .onDisappear { tasks.finishDraft() }   // a new reminder does not wait for the person to come back to the tab
    }
}

/// A day's (or month's) heading, its reminders and, under them, the room that adds one: a click there starts a new reminder. The heading rolls the
/// reminders up (`isCollapsed`, `toggle`) when there are any; a reminder added or dropped here opens the section (`expand`) so that it is seen.
private struct TaskSectionView: View {
    let section: ReminderSection
    let isCollapsed: Bool
    let toggle: () -> Void
    let expand: () -> Void

    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography
    /// The parts of the section that take a drop at its end that the pointer is over.
    @State private var endTargets: Set<String> = []

    private var isPastDue: Bool { section.kind == .pastDue }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SidebarHeading(title: section.title, detail: section.dateLabel, color: isPastDue ? .red : .primary,
                           fold: section.reminders.isEmpty ? nil : .init(isCollapsed: isCollapsed, toggle: toggle))      // there is nothing to roll up in an empty day
                .padding(.bottom, 2)
                .modifier(DropsAtEnd(section: section, part: "heading", targets: $endTargets, expand: expand))

            let draft = tasks.draft?.sectionID == section.id ? tasks.draft : nil
            if !isCollapsed {
                ForEach(section.reminders) { reminder in
                    TaskRow(reminder: reminder, section: section)
                    if let draft, draft.afterID == reminder.id { DraftRow(draft: draft).id(draft.id) }
                }
            }
            if let draft, isCollapsed || !section.reminders.contains(where: { $0.id == draft.afterID }) { DraftRow(draft: draft).id(draft.id) }

            Color.clear
                .frame(height: typography.taskSectionSpacing)
                .contentShape(Rectangle())
                .onTapGesture { expand(); tasks.beginDraft(in: section) }
                .overlay(alignment: .top) { if !endTargets.isEmpty { TaskDropLine() } }
                .accessibilityHidden(true)
                .modifier(DropsAtEnd(section: section, part: "room", targets: $endTargets, expand: expand))
        }
    }
}

/// A place that takes a dropped reminder at the end of a section: its heading, and the room under its last reminder, which are
/// one drop. `targets` tells which of them the pointer is over (the line that shows the drop is under the last reminder, or under
/// the heading of a section that has none).
private struct DropsAtEnd: ViewModifier {
    let section: ReminderSection
    let part: String
    @Binding var targets: Set<String>
    let expand: () -> Void
    @Environment(TasksModel.self) private var tasks

    func body(content: Content) -> some View {
        content.dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            expand()
            tasks.drop(id, in: section.id)
            return true
        } isTargeted: { isTargeted in
            if isTargeted { targets.insert(part) } else { targets.remove(part) }
        }
    }
}

private struct TasksMessage: View {
    let text: String
    let dismiss: () -> Void
    @Environment(\.typography) private var typography

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(typography.font(.taskDetail)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .padding(.bottom, 12)
    }
}

/// What stands in for the days until the person has let the app into their reminders.
private struct TasksAccessNotice: View {
    let denied: Bool
    @Environment(TasksModel.self) private var tasks

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 28)).foregroundStyle(.tertiary)
            Text(denied ? "Reminders Is Turned Off for NoahOS" : "Show Your Reminders Here").font(.headline)
            Text(denied ? "Allow access in System Settings > Privacy & Security > Reminders." : "NoahOS reads and changes your reminders in the Reminders app. Nothing leaves your Mac except through iCloud.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if denied {
                Button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
                }
            } else {
                Button("Allow Access") { Task { await tasks.requestAccess() } }.buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, RightSidebarView.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
