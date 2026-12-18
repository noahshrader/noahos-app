import AppKit

/// Editing a note's properties in place. A value is edited in a text view laid over it (`InlineEditTextView`), the same way a table's
/// cell is; what is typed is written into the note's frontmatter at once, as that property's own lines, so that the box, which is
/// drawn from that text, grows and wraps as the text does. A date is chosen in a calendar instead. Return and Tab leave the value,
/// Escape puts it back as it was, and what was done in it is one undo step of the note's.
@MainActor final class PropertyEditing: NSObject, NSTextViewDelegate {
    /// Where the caret goes in a value that is edited: a point is in window coordinates.
    enum Caret { case end, point(NSPoint) }

    weak var host: EditorNSTextView?
    /// The note's properties as it is now; nil while that is not known.
    var block: () -> PropertiesBlock? = { nil }
    /// Makes a change to the note's text, which is an undo step of its own.
    var apply: (TextEdit) -> Void = { _ in }
    /// The value that is edited changed (nil: none is).
    var activeChanged: (Int?) -> Void = { _ in }
    var typography = Typography()

    private(set) var active: Int?
    /// Whether this is changing the note's text, which nothing else may do in the properties (`LivePreviewModel.blocksEdit`).
    private(set) var isWriting = false
    /// The text view over the value being edited (hidden when none is).
    let view = InlineEditTextView(usingTextLayoutManager: true)
    /// The properties' text when the value was entered, to give the note one undo step for what was done in it.
    private var original = ""
    private var isLoading = false
    private var popover: NSPopover?
    /// Whether a date is being chosen.
    var isChoosingDate: Bool { popover != nil }
    /// The date being chosen: its property, and whether it has a time.
    private var choosing: (row: Int, hasTime: Bool)?

    override init() {
        super.init()
        view.delegate = self
        view.configureForMarkdown()
        view.textContainer?.lineFragmentPadding = 0   // the value is where it is drawn: no padding of its own
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.isHidden = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setAccessibilityLabel("Property value")
        view.onResign = { [weak self] in self?.close() }
    }

    // MARK: Opening and closing

    /// Edits the value of property `row`: typed, or, for a date, chosen.
    func edit(row: Int, caret: Caret) {
        guard let host, host.isEditable, let block = block(), row < block.properties.count else { return }
        close()
        let property = block.properties[row]
        host.setSelectedRange(NSRange(location: NSMaxRange(block.range), length: 0))   // the note's selection is under the properties
        if case .date(let date, let hasTime) = property.value { chooseDate(of: row, from: date, hasTime: hasTime); return }
        if view.superview == nil { host.addSubview(view) }
        original = (host.string as NSString).substring(with: block.range)
        active = row
        activeChanged(row)
        isLoading = true
        view.string = property.value.editableText ?? ""
        view.forgetHistory()
        isLoading = false
        view.isHidden = false
        reposition(ensuringLayout: true)
        host.window?.makeFirstResponder(view)
        switch caret {
        case .end: view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        case .point(let point):
            let index = view.characterIndexForInsertion(at: view.convert(point, from: nil))
            view.setSelectedRange(NSRange(location: min(index, view.string.utf16.count), length: 0))
        }
        restyle()
    }

    /// Leaves the value. What was done in it is one undo step of the note's, unless `undoable` is false (the text is not the note's
    /// any more: it was loaded again, or the change was taken back).
    func close(giveFocusBack: Bool = false, undoable: Bool = true) {
        popover?.close()
        popover = nil; choosing = nil
        guard let host, active != nil else { return }
        active = nil
        view.isHidden = true
        activeChanged(nil)
        if undoable, let block = block() {
            let final = (host.string as NSString).substring(with: block.range)
            if final != original {
                // the note's own undo history was left out while the value was edited: put the properties back as they were, then make the change
                write(TextEdit(range: block.range, replacement: original, selection: NSRange(location: original.utf16.count, length: 0)), undoable: false)
                write(TextEdit(range: NSRange(location: 0, length: original.utf16.count), replacement: final, selection: NSRange(location: final.utf16.count, length: 0)), undoable: true)
            }
        }
        if giveFocusBack { host.window?.makeFirstResponder(host) }
    }

    /// Puts the properties back as they were when the value was entered, and leaves it.
    private func cancel() {
        if let block = block(), active != nil {
            write(TextEdit(range: block.range, replacement: original, selection: NSRange(location: original.utf16.count, length: 0)), undoable: false)
        }
        close(giveFocusBack: true, undoable: false)
    }

    /// The properties are not what they were (the note's text changed): the text view follows the value, or goes if it is gone.
    func propertiesDidChange() {
        guard let active else { return }
        guard let block = block(), active < block.properties.count else { close(undoable: false); return }
        reposition(ensuringLayout: true)
    }

    private func write(_ edit: TextEdit, undoable: Bool) {
        let undo = host?.undoManager
        isWriting = true
        if !undoable { undo?.disableUndoRegistration() }
        apply(edit)
        if !undoable { undo?.enableUndoRegistration() }
        isWriting = false
    }

    // MARK: Where the text view is

    /// The properties' drawing and where its top left is, in the text view's coordinates.
    private func geometry(ensuringLayout: Bool) -> (look: PropertiesLook, origin: CGPoint)? {
        guard let host, let layout = host.textLayoutManager else { return nil }
        var found: PreviewFragment?
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: ensuringLayout ? [.ensuresLayout] : []) { fragment in
            found = fragment as? PreviewFragment
            return false
        }
        guard let fragment = found, let look = fragment.propertiesLook, let box = fragment.propertiesRect else { return nil }
        let origin = host.textContainerOrigin, frame = fragment.layoutFragmentFrame
        return (look, CGPoint(x: origin.x + frame.minX + box.minX, y: origin.y + frame.minY + box.minY))
    }

    /// Puts the text view over its value.
    func reposition(ensuringLayout: Bool = false) {
        guard let active, let (look, top) = geometry(ensuringLayout: ensuringLayout), active < look.rowCount else { return }
        let rect = look.valueRect(ofRow: active).offsetBy(dx: top.x, dy: top.y)
        if view.frame != rect { view.frame = rect }
        view.textContainer?.size = NSSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude)
    }

    // MARK: The text

    private func restyle() {
        guard !view.hasMarkedText(), let storage = view.textStorage, let active, let property = block()?.properties[safe: active] else { return }
        var color = NSColor.labelColor
        if case .tags = property.value { color = .controlAccentColor }
        let attributes: [NSAttributedString.Key: Any] = [.font: typography.platformFont(.property), .foregroundColor: color]
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        view.typingAttributes = attributes
    }

    func textDidChange(_ notification: Notification) {
        guard !isLoading, let active, let property = block()?.properties[safe: active] else { return }
        restyle()
        let edited = NoteProperty(key: property.key, value: property.value.replacingText(view.string)).yaml
        guard edited != (host?.string as NSString?)?.substring(with: property.range) else { return }
        // written into the note, without an undo step of its own (see `close`)
        write(TextEdit(range: property.range, replacement: edited, selection: NSRange(location: property.range.location + edited.utf16.count, length: 0)), undoable: false)
        // the note's text changed, so `propertiesDidChange` has put the text view where its value now is
    }

    /// Return and Tab leave the value, Escape puts it back as it was.
    func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            close(giveFocusBack: true)
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
        default:
            return false
        }
        return true
    }

    // MARK: Adding and removing

    /// What can be done with the note's properties as it is: nothing if it cannot be edited.
    var change: PropertiesChange? { host?.isEditable == true ? host.flatMap { NoteProperties.change(for: $0.string) } : nil }

    /// The kinds of property that can be added to the note.
    var available: [PropertyDefinition] { host.map { NoteProperties.available(in: $0.string) } ?? [] }

    /// Enables the note's properties (puts the default ones at its top) or disables them (takes them all out).
    func perform(_ change: PropertiesChange) {
        guard let host else { return }
        switch change {
        case .add: make(NoteProperties.addition(to: host.string, on: Date()))
        case .remove: make(NoteProperties.removal(from: host.string))
        }
    }

    /// Adds an empty property of this kind, in its place among the note's.
    func add(_ definition: PropertyDefinition) {
        guard let host else { return }
        make(NoteProperties.addition(of: definition, to: host.string, on: Date()))
    }

    /// Takes property `row` out; the last one takes the whole block.
    func remove(row: Int) {
        guard let host else { return }
        make(NoteProperties.removal(ofProperty: row, from: host.string))
    }

    /// Makes a change to the properties, as one undo step, if the note can be edited and there is one to make.
    private func make(_ edit: TextEdit?) {
        guard host?.isEditable == true, let edit else { return }
        close()
        write(edit, undoable: true)
    }

    // MARK: Dates

    /// A calendar over the date's value, in which the date is chosen: each choice is written into the note.
    private func chooseDate(of row: Int, from date: Date, hasTime: Bool) {
        guard let host, let (look, top) = geometry(ensuringLayout: true), row < look.rowCount else { return }
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = hasTime ? [.yearMonthDay, .hourMinute] : .yearMonthDay
        picker.dateValue = date
        picker.target = self
        picker.action = #selector(dateChosen(_:))
        picker.sizeToFit()
        let controller = NSViewController()
        controller.view = picker   // as the system ships it: the picker is the popover's content, with nothing set on it but what it shows
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.show(relativeTo: look.valueRect(ofRow: row).offsetBy(dx: top.x, dy: top.y), of: host, preferredEdge: .maxY)
        self.popover = popover
        choosing = (row, hasTime)
    }

    @objc private func dateChosen(_ picker: NSDatePicker) {
        guard let choosing, let property = block()?.properties[safe: choosing.row] else { return }
        let edited = NoteProperty(key: property.key, value: .date(picker.dateValue, hasTime: choosing.hasTime)).yaml
        guard edited != (host?.string as NSString?)?.substring(with: property.range) else { return }
        write(TextEdit(range: property.range, replacement: edited, selection: NSRange(location: property.range.location + edited.utf16.count, length: 0)), undoable: true)
    }
}

extension PropertiesChange {
    /// What the menus call it.
    var title: String { self == .add ? "Enable Properties" : "Disable Properties" }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
