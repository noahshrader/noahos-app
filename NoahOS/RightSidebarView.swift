import SwiftUI

/// The column at the right of the note panel, opened from the header's right sidebar button: the Tasks view, the person's
/// Apple Reminders laid out by day, the Feed or the Scratchpad, as the header's icons choose.
struct RightSidebarView: View {
    /// From the column's edge to the text of its headings and rows.
    static let contentInset: CGFloat = 20
    /// The room between a tab's title (`RightSidebarTitle`) and what is under it, on every tab, to what is seen of the content: the first heading of Tasks, the first
    /// line of the Scratchpad, the topic tabs of the Feed (and the same again from the tabs to the summary).
    static let contentGap: CGFloat = 12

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
            case .scratchpad: ScratchpadPane()
            }
        }
        .task { await tasks.start() }
    }
}

/// The name of what a tab shows, at the top of it: set as a note's level 4 heading is, with its room above it (the same on every tab) and none
/// below, which is the content's to leave (`contentGap`). The icon of what the tab can do (`accessory`: Tasks' sync, the Scratchpad's pop-out) is at the
/// far right of it, its glyph as far from the edge as the text is from the left; it takes no room of the title's.
struct RightSidebarTitle<Accessory: View>: View {
    @Environment(\.typography) private var typography
    let title: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        Text(title)
            .font(typography.font(.heading(4)))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, typography.spaceBefore(heading: 4))
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: .trailing) { accessory.offset(x: (HeaderIcon.boxSide - HeaderIcon.glyphSize) / 2, y: typography.spaceBefore(heading: 4) / 2) }
    }
}

extension RightSidebarTitle where Accessory == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Brings the reminders up to date (they also update by themselves): the Tasks title's icon.
private struct SyncRemindersButton: View {
    @Environment(TasksModel.self) private var tasks

    var body: some View {
        Button { Task { await tasks.refresh() } } label: {
            if tasks.isSyncing { ProgressView().controlSize(.small).frame(width: HeaderIcon.boxSide, height: HeaderIcon.boxSide) }
            else { HeaderIcon(systemImage: "arrow.clockwise") }
        }
        .buttonStyle(HeaderIconButtonStyle())
        .help("Sync with Reminders")
        .accessibilityLabel("Sync Reminders")
    }
}

/// The column's header, in the window's top strip: a tab for each thing it shows. Laid over the panel by `NotePanel`, above
/// the blur that the strip puts over what scrolls under it.
struct RightSidebarHeader: View {
    @Environment(TasksModel.self) private var tasks
    @AppStorage(WindowLayout.rightSidebarTab) private var selected = RightSidebarTab.tasks

    var body: some View {
        HStack(spacing: HeaderIcon.spacing) {
            ForEach(RightSidebarTab.allCases, id: \.self) { tab in
                let isSelected = tab == selected
                Button { selected = tab } label: { HeaderIcon(systemImage: tab.symbol, isOn: isSelected, badge: tab == .tasks ? tasks.remainingToday : 0) }
                    .buttonStyle(HeaderIconButtonStyle())
                    .help(tab.title)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer(minLength: 0)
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
                RightSidebarTitle(title: RightSidebarTab.tasks.title) { SyncRemindersButton() }.padding(.bottom, RightSidebarView.contentGap)
                if let message = tasks.message { TasksMessage(text: message) { tasks.message = nil } }
                ForEach(tasks.sections) { section in
                    TaskSectionView(section: section, isCollapsed: collapsed.isCollapsed(section),
                                    toggle: { withAnimation { collapsed.toggle(section, among: tasks.sections) } },
                                    expand: { withAnimation { collapsed.expand(section) } })
                }
            }
            .padding(.horizontal, RightSidebarView.contentInset)
            .padding(.bottom, SectionCard.gap)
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
        .background(RoundedRectangle(radius: Radius.box).fill(Color.primary.opacity(Palette.Fill.soft)))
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
            Text(RemindersAccessCopy.title(denied: denied)).font(.headline)
            Text(RemindersAccessCopy.message(denied: denied))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if denied {
                Button(RemindersAccessCopy.openSettingsTitle) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") { NSWorkspace.shared.open(url) }
                }
            } else {
                Button(RemindersAccessCopy.allowTitle) { Task { await tasks.requestAccess() } }.buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, RightSidebarView.contentInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The Scratchpad, in the column: its text, under the tab's title in place of the note's name (the note is the Scratchpad and keeps its name). Its editor is the store's
/// (`VaultStore.scratchpadEditor`), so that what is typed is saved with the others' and follows the note on disk.
private struct ScratchpadPane: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if let editor = store.scratchpadEditor {
                NoteEditorPane(editor: editor, columnHeader: AnyView(title))
                    .id(ObjectIdentifier(editor))
                    .focusedSceneValue(\.noteEditor, editor)      // the formatting commands go to it while the caret is in it
            } else {
                ContentUnavailableView("No Scratchpad Yet", systemImage: Scratchpad.symbol, description: Text("NoahOS makes it, at the top of the vault, when it opens one."))
            }
        }
        .task(id: Scratchpad.note(in: store.index)?.id) { store.syncScratchpadEditor() }
    }

    /// The title, with the icon that pops the Scratchpad out into a window. It is shown by the text view's own header, outside this view's environment, so it holds what it uses.
    private var title: some View {
        let store = store, openWindow = openWindow
        return RightSidebarTitle(title: RightSidebarTab.scratchpad.title) {
            HeaderIconButton(title: "Open in Window", systemImage: "arrow.up.forward.square", help: "Open the Scratchpad in a window") { store.openScratchpadWindow(using: openWindow) }
        }
        .padding(.horizontal, RightSidebarView.contentInset)
        .padding(.bottom, RightSidebarView.contentGap - EditorNSTextView.headerGap)      // the text view leaves its own room under a header
    }
}
