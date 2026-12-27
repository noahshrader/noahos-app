import Foundation

/// A text view's text, as the formatting controls see it, on either platform.
@MainActor protocol EditableText: AnyObject {
    var content: String { get }
    var selection: NSRange { get set }
    /// Whether an input method is composing text there (marked text), which nothing is to change under.
    var isComposing: Bool { get }
    /// Applies one targeted edit as a single undoable replacement, through the view's own change protocol so its delegate, undo and
    /// the note's unsaved flag all see it. The selection afterwards is the edit's, unless `selection` says otherwise.
    func apply(_ edit: TextEdit, selection: NSRange?)
}

/// What the formatting controls show for the caret, and what they do to the text there: bold, italic, strike and code (at an empty
/// caret they wait for the first thing typed, `typeStyled`), the block styles, checking a task, a code block. The same on the Mac
/// and the phone; the text itself is the view's, reached through `text`.
@MainActor @Observable final class FormattingSession {
    /// What the text at the caret is in.
    private(set) var caretFormat = CaretFormat()
    /// Bold, italic, strike or code asked for at an empty caret, which the text does not have yet: they are written round what is typed
    /// there (`typeStyled`), so that no Markdown shows before it.
    private(set) var pending = PendingStyle()
    /// Whether the caret is in the note's title, which is a name and has no formatting: the controls are off there, until the caret gets to the first line of the text.
    var inTitle = false

    /// The note's text, if it is open.
    @ObservationIgnored var text: () -> EditableText? = { nil }
    /// The text of a table's cell while one is edited, where inline formatting goes and the rest does not.
    @ObservationIgnored var cell: () -> EditableText? = { nil }
    /// Whether the note can be changed.
    @ObservationIgnored var canEdit: () -> Bool = { false }
    /// What was asked for at the caret changed.
    @ObservationIgnored var pendingChanged: (PendingStyle) -> Void = { _ in }
    /// A task was checked or unchecked: an edit that is whole as it is made, which the note saves at once rather than after the pause it leaves for typing (what shows
    /// the note elsewhere, the planner's day card, follows it at once).
    @ObservationIgnored var taskToggled: () -> Void = {}
    @ObservationIgnored private var isTypingStyled = false

    /// What the formatting controls show: what the caret is in, and what is asked for at it.
    var format: CaretFormat {
        var f = caretFormat
        f.bold = f.bold || pending.styles.contains(.bold); f.italic = f.italic || pending.styles.contains(.italic)
        f.strike = f.strike || pending.styles.contains(.strike); f.code = f.code || pending.styles.contains(.code)
        return f
    }

    func setFormat(_ new: CaretFormat) { if new != caretFormat { caretFormat = new } }

    // MARK: The note as a whole

    /// What a menu can do with the note's properties as its text is now (`NoteProperties.change(for:)`), told whenever the text changes,
    /// so that a menu, which is built from it, never offers what was just done.
    private(set) var propertiesChange: PropertiesChange?

    /// `text` is the note's text as it is now, nil if it has none (it cannot be edited). `propertiesShown`: whether its properties are shown, when the model that was
    /// parsed for exactly this text says so (so that it is not read again for every key); nil when there is no such model (a load, a change not styled yet).
    func textChanged(to text: String?, propertiesShown: Bool? = nil) {
        let change: PropertiesChange?
        if let text, let propertiesShown { change = NoteProperties.change(for: text, shown: propertiesShown) }
        else { change = text.flatMap { NoteProperties.change(for: $0) } }
        if change != propertiesChange { propertiesChange = change }
    }

    /// Enables the note's properties (puts the default ones at its top) or disables them (takes them all out), as one undoable change.
    func perform(_ change: PropertiesChange) {
        guard canEdit(), let tv = text(), let edit = NoteProperties.edit(change, in: tv.content, on: Date()) else { return }
        tv.apply(edit, selection: nil)
    }

    /// Cleans up the note's formatting (`FormatCleanup`) as one undoable change to what differs, the caret kept where it was in the text.
    /// What to tell the person if the note was left as it was for a reason, otherwise nil.
    func cleanUpFormatting(noteID: String) -> String? {
        guard canEdit(), let tv = text() else { return "“\(FormatCleanup.displayName(of: noteID))” can’t be edited yet, so it was left as it was." }
        switch FormatCleanup.clean(tv.content) {
        case .cleaned(let cleaned):
            if let edit = TextEdit.diff(from: tv.content, to: cleaned, keeping: tv.selection) { tv.apply(edit, selection: nil) }
            return nil
        case .unchanged: return nil
        case .declined: return FormatCleanup.declinedNotice(for: noteID)
        }
    }

    private func apply(_ edit: TextEdit, selection: NSRange? = nil) {
        guard canEdit() else { return }
        text()?.apply(edit, selection: selection)
    }

    // MARK: Inline

    func toggle(_ inline: Formatting.Inline) {
        let cell = cell()
        guard let tv = cell ?? text() else { return }
        let selection = tv.selection
        if cell == nil {
            let here = pending.location == selection.location ? pending.styles : []
            if here.contains(inline) {   // asked for again: taken back (what was typed in it is a span now, which is left as it is)
                setPending(PendingStyle(styles: here.subtracting([inline]), location: selection.location))
                return
            }
            // at an empty caret there is no text to style yet: the style waits for the first thing typed
            if Formatting.startsStyle(inline, in: tv.content, selection: selection) {
                setPending(PendingStyle(styles: here.union([inline]), location: selection.location))
                return
            }
        }
        tv.apply(Formatting.toggle(inline, in: tv.content, selection: selection), selection: nil)
    }

    private func setPending(_ new: PendingStyle) {
        pending = new
        pendingChanged(new)
    }

    /// The caret moved off where styles were asked for, or something was selected: they are forgotten.
    func selectionMoved(to selection: NSRange) {
        if !isTypingStyled, !pending.styles.isEmpty, selection.length > 0 || selection.location != pending.location { setPending(PendingStyle()) }
    }

    /// What is typed where styles are pending is written with them (`Formatting.typing`). False if it is not for this: it is typed as
    /// it is, and the styles are forgotten.
    func typeStyled(_ typed: String, at range: NSRange, in tv: EditableText) -> Bool {
        guard !pending.styles.isEmpty, !isTypingStyled else { return false }
        guard range.length == 0, range.location == pending.location, !tv.isComposing,
              let result = Formatting.typing(typed, under: pending, in: tv.content) else { setPending(PendingStyle()); return false }
        isTypingStyled = true; defer { isTypingStyled = false }
        setPending(result.pending)
        tv.apply(result.edit, selection: nil)
        return true
    }

    /// The third backtick typed on a line of its own makes a code block (`Formatting.fenceTyped`). False if it is not for this.
    private func typeFence(_ typed: String, at range: NSRange, in tv: EditableText) -> Bool {
        guard !tv.isComposing, let edit = Formatting.fenceTyped(typed, at: range, in: tv.content) else { return false }
        tv.apply(edit, selection: nil)
        return true
    }

    /// What the text views ask of every change a person types: whether it is made here instead (styles that were asked for, a code
    /// block that was begun), in which case the view is to leave it. False: it is typed as it is.
    func intercept(typed: String, at range: NSRange, in tv: EditableText) -> Bool {
        typeStyled(typed, at: range, in: tv) || typeFence(typed, at: range, in: tv)
    }

    // MARK: Blocks

    func toggle(_ prefix: Formatting.Prefix) {
        guard cell() == nil, let tv = text(), let edit = Formatting.toggle(prefix, in: tv.content, selection: tv.selection) else { return }
        apply(edit)
    }

    func toggleChecked() {
        guard cell() == nil, let tv = text(), let edit = Formatting.toggleChecked(in: tv.content, selection: tv.selection) else { return }
        apply(edit)
        taskToggled()
    }

    /// A tap on a task's checkbox: toggles that task and leaves the caret where it was.
    func toggleChecked(atLineStart lineStart: Int) {
        guard let tv = text(), let edit = Formatting.toggleChecked(in: tv.content, selection: NSRange(location: lineStart, length: 0)) else { return }
        apply(edit, selection: tv.selection)
        taskToggled()
    }

    func toggleCodeBlock() {
        guard cell() == nil, let tv = text(), let edit = Formatting.toggleCodeBlock(in: tv.content, selection: tv.selection) else { return }
        apply(edit)
    }
}
