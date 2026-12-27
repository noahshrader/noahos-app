import UIKit

/// The text view that shows over a table's cell while it is edited. It has an undo history of its own, so that undo there undoes what was typed
/// there; the note's history gets one step for all of it when the cell is left. Tab and Shift-Tab (a keyboard) go to the next and the previous cell,
/// Escape leaves it.
final class InlineEditUITextView: UITextView, EditableText {
    var onResign: (() -> Void)?
    var onTab: ((_ forward: Bool) -> Void)?
    var onEscape: (() -> Void)?
    /// (Lazy: `UITextView(usingTextLayoutManager:)` does not run this class's own initializers.)
    private lazy var history = UndoManager()
    override var undoManager: UndoManager? { history }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        onResign?()
        return true
    }

    func forgetHistory() { history.removeAllActions() }

    override var keyCommands: [UIKeyCommand]? {
        let next = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tabForward))
        let previous = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(tabBackward))
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escaped))
        for command in [next, previous, escape] { command.wantsPriorityOverSystemBehavior = true }
        return (super.keyCommands ?? []) + [next, previous, escape]
    }

    @objc private func tabForward() { onTab?(true) }
    @objc private func tabBackward() { onTab?(false) }
    @objc private func escaped() { onEscape?() }

    var isComposing: Bool { markedTextRange != nil }
    var content: String { text }
    var selection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }
    func apply(_ edit: TextEdit, selection: NSRange?) { applyEdit(edit, selection: selection) }
}

/// Editing the text of a table's cells in place, as the Mac does (`TableCellEditing` there). A cell is edited in a text view laid over it
/// (`InlineEditUITextView`), styled as the cell is drawn; whatever is typed there is written into the note's text at once, so the table, which is
/// drawn from that text, grows and wraps as the text does. Tapping a cell edits it; Return goes to the next cell (a new row after the last), and
/// the table button of the bar above the keyboard has what can be done with the cell's row and column while one is edited. Which cell is edited,
/// going to another, changing the table and the note's undo step are `TableCellSession`'s, the same on the Mac; this is the text view and where it is.
@MainActor final class PhoneTableCellEditing: NSObject, UITextViewDelegate, TableCellPresenter {
    typealias Cell = TableCellSession.Cell
    typealias ActiveCell = TableCellSession.ActiveCell
    typealias Caret = TableCellSession.Caret

    weak var host: NoteUITextView?
    private let session = TableCellSession()
    /// The tables of the note as it is now; nil while that is not known.
    var tables: () -> [TableBlock]? { get { session.tables } set { session.tables = newValue } }
    /// Makes a change to the note's text.
    var apply: (TextEdit) -> Void { get { session.apply } set { session.apply = newValue } }
    /// The cell that is edited changed (nil: none is).
    var activeCellChanged: (ActiveCell?) -> Void { get { session.activeCellChanged } set { session.activeCellChanged = newValue } }
    /// Removes the table that begins at an offset, with its line break.
    var removeTable: (_ start: Int) -> Void { get { session.removeTable } set { session.removeTable = newValue } }
    var typography = Typography() { didSet { styler.typography = typography } }

    /// The text view over the cell being edited, if one is.
    var editingView: InlineEditUITextView? { active == nil ? nil : view }

    var active: ActiveCell? { session.active }
    /// The text view over the cell being edited (hidden when none is).
    private let view: InlineEditUITextView
    private let styler = LivePreviewStyler()
    private var isLoading = false

    override init() {
        view = InlineEditUITextView(usingTextLayoutManager: true)
        super.init()
        session.presenter = self
        styler.isCell = true
        view.delegate = self
        view.configureMarkdownTyping()
        view.returnKeyType = .next
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainer.lineFragmentPadding = 0      // the cell's padding is its inset, as it is where the table is drawn
        view.linkTextAttributes = [:]                  // the text has its own look for links, the same as is drawn when it is not edited
        view.isHidden = true
        view.accessibilityLabel = "Table cell"
        view.onResign = { [weak self] in self?.session.close() }
        view.onTab = { [weak self] forward in self?.session.move(forward ? .next : .previous, caret: .all) }
        view.onEscape = { [weak self] in self?.session.close(giveFocusBack: true) }
    }

    // MARK: Opening and closing

    /// Edits `cell` of the table that begins at offset `start`.
    func edit(_ cell: Cell, ofTableAt start: Int, caret: Caret) { session.edit(cell, ofTableAt: start, caret: caret) }

    /// Where the table that has the character at `offset` in it, or at its end, begins.
    func tableStart(containing offset: Int) -> Int? { session.tableStart(containing: offset) }

    /// Leaves the cell. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the note's any more: it
    /// was loaded again).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) { session.close(giveFocusBack: giveFocusBack, undoable: undoable) }

    /// The table, or the cell, is not what it was (the note's text changed): the text view follows the cell, or goes if it is gone.
    func tablesDidChange() { session.tablesDidChange() }

    var noteText: String? { host?.text }
    var noteUndoManager: UndoManager? { host?.undoManager }
    var canEdit: Bool { host?.isEditable == true }

    func present(_ cell: Cell, of block: TableBlock, caret: Caret) {
        guard let host else { return }
        if view.superview == nil { host.addSubview(view) }
        host.selectedRange = NSRange(location: NSMaxRange(block.range), length: 0)      // the note's selection is in the table
        isLoading = true
        view.text = MarkdownTable.text(ofCell: block.table.rows[cell.row][cell.column])
        view.forgetHistory()
        isLoading = false
        view.isHidden = false
        view.inputAccessoryView = host.keyboardBar      // the bar, if there is one, goes with the keyboard to the cell
        reposition(ensuringLayout: true)
        _ = view.becomeFirstResponder()
        switch caret {
        case .start: view.selectedRange = NSRange(location: 0, length: 0)
        case .end: view.selectedRange = NSRange(location: view.text.utf16.count, length: 0)
        case .all: view.selectAll(nil)
        case .point(let point):
            let position = view.closestPosition(to: view.convert(point, from: host)) ?? view.endOfDocument
            view.selectedTextRange = view.textRange(from: position, to: position)
        }
        restyle()
        scrollToCaret()
    }

    func dismiss() { view.isHidden = true }

    func didClose(giveFocusBack: Bool) {
        guard let host else { return }
        host.inputAccessoryView = host.keyboardBar
        if giveFocusBack { _ = host.becomeFirstResponder() } else if view.isFirstResponder { _ = view.resignFirstResponder() }
    }

    // MARK: Where the text view is

    /// The table's drawing and where its top left is, in the text view's coordinates.
    private func geometry(ensuringLayout: Bool) -> (look: TableLook, origin: CGPoint)? {
        guard let host, let active, let layout = host.textLayoutManager, let content = layout.textContentManager as? NSTextContentStorage,
              let location = content.location(content.documentRange.location, offsetBy: active.table) else { return nil }
        var found: PreviewFragment?
        layout.enumerateTextLayoutFragments(from: location, options: ensuringLayout ? [.ensuresLayout] : []) { fragment in
            found = fragment as? PreviewFragment
            return false
        }
        guard let fragment = found, let look = fragment.tableLook, let box = fragment.tableRect,
              active.cell.row < look.rowHeights.count, active.cell.column < look.columnWidths.count else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (look, CGPoint(x: host.textContainerInset.left + frame.minX + box.minX, y: host.textContainerInset.top + frame.minY + box.minY))
    }

    /// Puts the text view over its cell.
    func reposition(ensuringLayout: Bool = false) {
        guard let active, let (look, top) = geometry(ensuringLayout: ensuringLayout) else { return }
        let rect = look.rect(of: active.cell).offsetBy(dx: top.x, dy: top.y)
        if view.frame != rect { view.frame = rect }
        view.textContainerInset = UIEdgeInsets(top: typography.tableCellPaddingY, left: typography.tableCellPaddingX,
                                               bottom: typography.tableCellPaddingY, right: typography.tableCellPaddingX)
    }

    /// The caret is brought into view when it moves, or the cell grows.
    private func scrollToCaret() {
        guard let host, let caret = view.selectedTextRange?.end else { return }
        host.scrollRectToVisible(view.convert(view.caretRect(for: caret), to: host).insetBy(dx: 0, dy: -12), animated: false)
    }

    // MARK: Styling the text

    private func restyle() {
        guard !view.isComposing, let active, let block = session.currentBlock() else { return }
        view.typingAttributes = TableLook.restyle(view.textStorage, with: styler, selection: view.selectedRange, header: active.cell.row == 0,
                                                  alignment: block.table.alignments[active.cell.column])
    }

    // MARK: Text view delegate

    func textViewDidChange(_ textView: UITextView) {
        guard !isLoading, session.currentBlock() != nil else { return }
        restyle()
        if session.write(cellText: view.text) { scrollToCaret() }
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isLoading else { return }
        restyle()
    }

    /// Return goes to the next cell, and makes a row after the last; a line break is only ever pasted in.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
        guard replacement == "\n" else { return true }
        session.move(.next, caret: .all)
        return false
    }

    /// What the table button offers while a cell is edited: its row, its column, and the table (`TableCommands`).
    func menuElements() -> [UIMenuElement] {
        guard let active, let table = session.currentBlock()?.table else { return [] }
        func submenu(_ title: String, _ symbol: String, _ groups: [[TableCommand]]) -> UIMenu {
            let sections = groups.map { group in
                UIMenu(options: .displayInline, children: group.map { command in
                    UIAction(title: command.title, attributes: command.isEnabled ? [] : .disabled, state: command.isChecked ? .on : .off) { [weak self] _ in
                        self?.session.change(command.change, thenEdit: command.thenEdit)
                    }
                })
            }
            return UIMenu(title: title, image: UIImage(systemName: symbol), children: sections)
        }
        let delete = UIAction(title: "Delete Table", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.session.deleteTable(at: active.table)
        }
        return [submenu("Row", "rectangle.split.1x2", TableCommands.row(of: active.cell, in: table)),
                submenu("Column", "rectangle.split.2x1", TableCommands.column(of: active.cell, in: table)),
                UIMenu(options: .displayInline, children: [delete])]
    }
}
