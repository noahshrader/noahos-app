import SwiftUI

/// One line of the Tasks view: a checkbox, the title (written in place), and at the right the time and a repeat mark. The
/// same layout holds a reminder, the one being typed and a suggestion, so a new reminder appears where it will stay.
struct TaskLine<Title: View, Trailing: View>: View {
    var isCompleted = false
    var toggle: (() -> Void)?
    @ViewBuilder let title: Title
    @ViewBuilder let trailing: Trailing

    @Environment(\.typography) private var typography

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            checkbox
            title.frame(maxWidth: .infinity, alignment: .leading)
            trailing.frame(height: typography.lineHeight(.taskTitle))
        }
        .padding(.vertical, typography.taskRowPadding)
    }

    /// The checkbox: a button when the line has something to do with it (`toggle`); otherwise (the reminder being typed, a suggestion) only drawn, not a disabled button, which a
    /// screen reader would still offer and which is drawn dimmed.
    @ViewBuilder private var checkbox: some View {
        let image = Image(nsImage: typography.checkboxImage(checked: isCompleted) ?? NSImage())
            .frame(width: typography.checkboxSide, height: typography.lineHeight(.taskTitle))
        if let toggle {
            Button(action: toggle) { image.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(isCompleted ? "Mark as not done" : "Mark as done")
        } else {
            image.accessibilityHidden(true)
        }
    }
}

/// The title, written in place: an AppKit text view, whose one layout is what it is measured by (`sizeThatFits`), what it draws and what it is edited in, so the row is always as tall as the lines
/// the title is on. (SwiftUI's vertical `TextField`, and an `NSTextField`, ask for a height laid out a few points narrower than the text is drawn, so a title just short of the column's width was
/// given a blank second line; and edited in a field editor that wraps at a width of its own.) Return ends it (`onSubmit`), Escape is `onCancel` and Delete in an empty title `onDeleteEmpty`; a new
/// line can never be typed or pasted, since a reminder's title is one line. A done reminder is grey and struck through, and plain while it is edited. `isEditing` follows the view holding the
/// keyboard, and setting it gives the view the keyboard or takes it away.
private struct TaskTitleField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    var isCompleted = false
    @Binding var isEditing: Bool
    var isEnabled = true
    let onSubmit: () -> Void
    var onCancel: () -> Void = {}
    var onDeleteEmpty: (() -> Void)?

    func makeNSView(context: Context) -> TitleTextView {
        let view = TitleTextView()
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0      // the text starts at the view's edge, as the checkbox's column ends
        view.textContainer?.widthTracksTextView = true
        view.delegate = context.coordinator
        view.focusChanged = { [weak coordinator = context.coordinator] focused in coordinator?.parent.isEditing = focused }
        return view
    }

    func updateNSView(_ view: TitleTextView, context: Context) {
        context.coordinator.parent = self
        let typography = context.environment.typography
        let font = typography.platformFont(.taskTitle)
        let editing = view.window?.firstResponder === view
        let lines = NSMutableParagraphStyle()      // each line the task title's height, as the checkbox beside the first is (`TaskLine`) and as the editor sets its lines
        lines.minimumLineHeight = typography.fixedLineHeight(.taskTitle, font: font)
        lines.maximumLineHeight = lines.minimumLineHeight
        let layout: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: lines, .baselineOffset: typography.lineCentering(.taskTitle, font: font)]      // centred in the line, as the checkbox is
        view.isEditable = isEnabled
        view.isSelectable = isEnabled
        view.placeholder = NSAttributedString(string: placeholder, attributes: layout.merging([.foregroundColor: NSColor.placeholderTextColor]) { $1 })
        var attributes = layout.merging([.foregroundColor: isCompleted ? NSColor.secondaryLabelColor : NSColor.labelColor]) { $1 }
        view.typingAttributes = attributes
        if !editing {
            if isCompleted { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            let shown = NSAttributedString(string: text, attributes: attributes)
            if !view.attributedString().isEqual(to: shown) { view.textStorage?.setAttributedString(shown) }      // renamed elsewhere, completed or not
        }
        // The keyboard follows `isEditing`, after this update: giving or taking it tells the binding again, which is not to be changed during an update.
        if isEditing, !editing {
            DispatchQueue.main.async { if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) } }
        } else if !isEditing, editing {
            DispatchQueue.main.async { if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) } }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TitleTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 200
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)      // the width it is drawn at: the same container, laid out once
        layout.ensureLayout(for: container)
        let height = view.string.isEmpty ? context.environment.typography.lineHeight(.taskTitle) : layout.usedRect(for: container).height
        return CGSize(width: width, height: height.rounded(.up))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// The text view, telling when it takes the keyboard and lets it go, and drawing the placeholder while it is empty.
    final class TitleTextView: NSTextView {
        var focusChanged: (Bool) -> Void = { _ in }
        var placeholder: NSAttributedString? { didSet { if string.isEmpty { needsDisplay = true } } }

        override func becomeFirstResponder() -> Bool {
            guard super.becomeFirstResponder() else { return false }
            focusChanged(true)
            needsDisplay = true
            return true
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))      // no selection left drawn
            focusChanged(false)
            return true
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if string.isEmpty, let placeholder { placeholder.draw(at: textContainerOrigin) }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TaskTitleField
        init(_ parent: TaskTitleField) { self.parent = parent }

        /// The title as typed; a line break (pasted) is joined into the line and ends it, as Return does.
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let typed = view.string
            guard typed.contains(where: \.isNewline) else { parent.text = typed; return }
            let joined = typed.split(whereSeparator: \.isNewline).joined(separator: " ")
            view.string = joined
            parent.text = joined
            parent.onSubmit()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                parent.onSubmit()
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
            case #selector(NSResponder.deleteBackward(_:)) where textView.string.isEmpty && parent.onDeleteEmpty != nil:
                parent.onDeleteEmpty?()
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                textView.window?.makeFirstResponder(nil)      // Tab leaves the title, as it leaves a field
            default:
                return false
            }
            return true
        }
    }
}

/// A reminder: its checkbox completes it, its title is edited where it is, Return starts another under it, and its details
/// (notes, date, time, repeat, list) open from the row's hover buttons or the context menu. Its handle at the left drags it to
/// another day.
struct TaskRow: View {
    let reminder: Reminder
    let section: ReminderSection

    @Environment(TasksModel.self) private var tasks
    @Environment(\.typography) private var typography
    @State private var title: String
    @State private var isHovered = false
    @State private var showsDetails = false
    @State private var isDropTarget = false
    @State private var isEditing = false

    init(reminder: Reminder, section: ReminderSection) {
        self.reminder = reminder
        self.section = section
        _title = State(initialValue: reminder.title)
    }

    static let handleWidth: CGFloat = 16
    /// The room between a section's heading and its first row.
    static let headingGap: CGFloat = 2

    private var isSaving: Bool { tasks.savingIDs.contains(reminder.id) }
    var body: some View {
        TaskLine(isCompleted: reminder.isCompleted, toggle: { tasks.toggle(reminder.id) }) {
            TaskTitleField(placeholder: "Title", text: $title, isCompleted: reminder.isCompleted, isEditing: $isEditing, isEnabled: !isSaving, onSubmit: submit,
                           onCancel: { title = reminder.title; isEditing = false })
                .endsEditingOnClickOutside(isEditing)
        } trailing: {
            HStack(spacing: 4) {
                if reminder.isRecurring { Image(systemName: "arrow.trianglehead.2.clockwise").accessibilityLabel("Repeats") }
                if let time = reminder.due.time { Text(time.formatted) }
            }
            .font(typography.font(.taskDetail))
            .foregroundStyle(.secondary)
            .fixedSize()
        }
        .handleAndActions(payload: reminder.id, isHovered: $isHovered, showsHandle: !isSaving, showsActions: showsDetails,
                          actions: [RowAction(label: "Edit task details", symbol: "gearshape") { showsDetails = true },
                                    RowAction(label: "Delete task", symbol: "trash") { tasks.delete(reminder.id) }])
        .overlay(alignment: .top) {
            if isDropTarget { TaskDropLine().padding(.leading, Self.handleWidth) }   // the row is wider than the column by its handle's room
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            tasks.drop(id, in: section.id, before: reminder.id)
            return true
        } isTargeted: { isDropTarget = $0 }
        .onChange(of: reminder.title) { _, new in if !isEditing { title = new } }
        .onChange(of: isEditing) { _, editing in if !editing { commitTitle() } }
        .popover(isPresented: $showsDetails, arrowEdge: .leading) { TaskDetailsForm(reminder: reminder) }
        .contextMenu {
            Button("Edit Details…", systemImage: "gearshape") { showsDetails = true }
            DeleteButton { tasks.delete(reminder.id) }
        }
        .opacity(isSaving ? 0.6 : 1)
        .padding(.leading, -Self.handleWidth)   // the handle's room is the gutter at the left of the column's text (`handleAndActions`)
    }

    private func commitTitle() {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = reminder.title } else { tasks.rename(reminder.id, to: title) }
    }

    /// Return: keeps the title and opens a new reminder under this one, as typing in a list does.
    private func submit() {
        commitTitle()
        isEditing = false
        tasks.beginDraft(in: section, after: reminder.id)
    }
}

extension View {
    /// What a row of the Tasks view (a reminder, a suggestion) has at its sides: a handle at the left that drags it, as `payload`, to a day, and, at the right, its buttons (`actions`).
    /// Both show under the pointer (`isHovered`, which this keeps); the handle where `showsHandle`, the buttons also while `showsActions`. On the row's first line, however many lines
    /// its title wraps to. The row is given the room for its handle, so that the pointer stays over it on its way there: the caller ends with `.padding(.leading, -TaskRow.handleWidth)`,
    /// as that room is the gutter at the left of the column's text, after what else it puts on the row (a drop target, a menu) that is to take in the handle's room.
    func handleAndActions(payload: String, isHovered: Binding<Bool>, showsHandle: Bool = true, showsActions: Bool = false, actions: [RowAction]) -> some View {
        modifier(RowHandleAndActions(payload: payload, isHovered: isHovered, showsHandle: showsHandle, showsActions: showsActions, actions: actions))
    }
}

private struct RowHandleAndActions: ViewModifier {
    let payload: String
    @Binding var isHovered: Bool
    let showsHandle: Bool
    let showsActions: Bool
    let actions: [RowAction]
    @Environment(\.typography) private var typography

    /// The row's first line with its padding, which the handle and the buttons are centred on.
    private var firstLineHeight: CGFloat { typography.lineHeight(.taskTitle) + 2 * typography.taskRowPadding }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isHovered || showsActions { RowActions(actions: actions).frame(height: firstLineHeight) }
            }
            .padding(.leading, TaskRow.handleWidth)
            .overlay(alignment: .topLeading) {
                TaskDragHandle(payload: payload, height: firstLineHeight).opacity(isHovered && showsHandle ? 1 : 0)
            }
            .onHover { isHovered = $0 }
    }
}

/// The handle at a row's left (a reminder's, a suggestion's) that drags it to a day, as `payload`, beside the row's first line (`height`).
struct TaskDragHandle: View {
    let payload: String
    let height: CGFloat

    var body: some View {
        Image(systemName: "ellipsis").rotationEffect(.degrees(90)).font(.system(size: 11)).foregroundStyle(.secondary)
            .frame(width: TaskRow.handleWidth, height: height)
            .contentShape(Rectangle())
            .pointerStyle(.grabIdle)
            .draggable(payload) { Color.clear.frame(width: 1, height: 1) }      // nothing is carried under the pointer: the line where it will land shows the drop
            .help("Drag to a day")
    }
}

/// A button of a row's hover actions.
struct RowAction {
    let label: String
    let symbol: String
    let action: () -> Void
}

/// The buttons that show over a row under the pointer: a reminder's details and delete, a suggestion's add and dismiss.
struct RowActions: View {
    let actions: [RowAction]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(actions, id: \.label) { button($0.label, $0.symbol, $0.action) }
        }
        .padding(2)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
    }

    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).frame(width: 22, height: 22).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The line a new reminder is typed on. Return or clicking anywhere else keeps it (an empty one is dropped), Escape or Delete on an
/// empty line drops it. Each draft has a line of its own (`.id(draft.id)`): one that lets go late must not act for the next.
struct DraftRow: View {
    let draft: TasksModel.Draft

    @Environment(TasksModel.self) private var tasks
    @State private var isEditing = false

    var body: some View {
        TaskLine {
            TaskTitleField(placeholder: "New task…", text: tasks.titleBinding(for: draft), isEditing: $isEditing, onSubmit: { tasks.commitDraft(draft.id) },
                           onCancel: { tasks.cancelDraft() }, onDeleteEmpty: { tasks.cancelDraft() })
                .endsEditingOnClickOutside(isEditing)
        } trailing: { EmptyView() }
        .onAppear { isEditing = true }
        .onChange(of: isEditing) { _, editing in if !editing { tasks.commitDraft(draft.id) } }
    }
}

/// The line that shows where a dragged reminder will land: above a row, or under the last one of a section. It starts where the
/// titles' checkboxes end, measured from the left of the column's text.
struct TaskDropLine: View {
    @Environment(\.typography) private var typography

    var body: some View {
        Capsule().fill(.tint).frame(height: 2).padding(.leading, typography.checkboxSide)
    }
}
