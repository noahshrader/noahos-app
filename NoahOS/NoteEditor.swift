import SwiftUI
import AppKit

/// One open note: its text view's side of it (formatting, the title, links, files dropped in), over the note's life on disk
/// (`NoteFileSession`: loading, saving, changes made to the file by anything else). The live text is the text view's own string; this
/// class never keeps a second copy of it.
@MainActor @Observable final class NoteEditor {
    typealias Status = NoteFileSession.Status
    typealias Conflict = NoteFileSession.Conflict

    let noteID: String
    let url: URL
    /// The note's life on disk, whose alerts the screen shows.
    @ObservationIgnored let file: NoteFileSession
    /// Where the files this note embeds are, for showing them in the text.
    let embeds: EmbedSource?
    /// Counts the times the vault's files changed, so that what shows of them is made again.
    private(set) var embedsVersion = 0

    var status: Status { file.status }
    /// What the menus can do with the note's properties as it is now (`NoteProperties.change(for:)`), kept as it is edited so that a
    /// menu, which is built from it, never offers what was just done.
    private(set) var propertiesChange: PropertiesChange?
    var text: String { file.text }                // the text of the last load from disk; the view shows it whenever `loadCount` changes. Not the live buffer.
    var loadCount: Int { file.loadCount }
    var keepsPositionOnLoad: Bool { file.keepsPositionOnLoad }
    var isDirty: Bool { file.isDirty }
    var changedOnDisk: Bool { file.changedOnDisk }  // unsaved edits, and the file was modified underneath them
    @ObservationIgnored let formatting = FormattingSession()
    /// What the formatting controls show: what the caret is in, and what is asked for at it.
    var format: CaretFormat { formatting.format }
    var pending: PendingStyle { formatting.pending }
    var conflict: Conflict? { get { file.conflict } set { file.conflict = newValue } }
    var errorMessage: String? { get { file.errorMessage } set { file.errorMessage = newValue } }

    @ObservationIgnored weak var textView: NSTextView?
    @ObservationIgnored private let notify: @MainActor (String) -> Void
    @ObservationIgnored private let followLink: @MainActor (_ target: String, _ heading: String?) -> Void
    @ObservationIgnored private let foldsChanged: @MainActor (Set<String>) -> Void
    /// The headings folded in this note (`FoldableHeading.key`), as they were saved and as the person has changed them since.
    @ObservationIgnored private(set) var folds: Set<String>
    @ObservationIgnored private var pendingHeading: String?
    @ObservationIgnored private var focusOnLoad: Bool
    @ObservationIgnored private var pendingProperties: PropertiesChange?

    /// - Parameters:
    ///   - heading: scroll here once the note is shown (`[[Note#Heading]]`)
    ///   - focus: put the caret in the note once it is shown (a note just created)
    ///   - folds: the headings that are folded when the note is shown; `foldsChanged` hears of every change
    init(noteID: String, url: URL, heading: String? = nil, focus: Bool = false, properties: PropertiesChange? = nil,
         folds: Set<String> = [], foldsChanged: @escaping @MainActor (Set<String>) -> Void = { _ in }, embeds: EmbedSource? = nil,
         notify: @escaping @MainActor (String) -> Void,
         followLink: @escaping @MainActor (_ target: String, _ heading: String?) -> Void) {
        self.noteID = noteID; self.url = url; self.pendingHeading = heading; self.focusOnLoad = focus; self.pendingProperties = properties
        self.notify = notify; self.followLink = followLink
        self.folds = folds; self.foldsChanged = foldsChanged; self.embeds = embeds
        file = NoteFileSession(url: url, permissionMessage:
            "NoahOS does not have permission to change files in this folder. Choose the vault folder again (File > Open Vault Folder) to allow it.",
                               notify: notify)
        file.liveText = { [weak self] in self?.textView?.string }
        formatting.text = { [weak self] in self?.textView }
        formatting.cell = { [weak self] in self?.cell }
        formatting.canEdit = { [weak self] in self?.status == .ready }
        formatting.pendingChanged = { [weak self] new in
            let code = new.styles.contains(.code)
            (self?.textView as? EditorNSTextView)?.inlineCodeCaret.state = !code ? .idle : new.closing == 0 ? .waiting(at: new.location) : .typing
        }
        file.didLoad = { [weak self] text in self?.propertiesChange = text.flatMap { NoteProperties.change(for: $0) } }
    }

    /// Brings files that were dropped or pasted into the vault and embeds them at `index`, each on a line of its own. The files
    /// are copied off the main thread (they may be large, or still in iCloud); `scratch` holds those that were made for this, and
    /// is removed when they are in.
    func attach(_ urls: [URL], at index: Int, scratch: URL) {
        guard status == .ready, let embeds else { try? FileManager.default.removeItem(at: scratch); return }
        let length = textView?.string.utf16.count
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                urls.map { url in Result { try VaultOperations.importAttachment(from: url, root: embeds.root) } }
            }.value
            try? FileManager.default.removeItem(at: scratch)
            var paths: [String] = []
            for result in results {
                switch result {
                case .success(let path): if !paths.contains(path) { paths.append(path) }
                case .failure(let error): notify(error.localizedDescription)
                }
            }
            guard !paths.isEmpty, let tv = textView, status == .ready else { return }
            // where it was dropped, unless the text changed while the files were copied: then where the caret is
            let at = tv.string.utf16.count == length ? index : tv.selectedRange().location
            apply(Formatting.insertingEmbeds(of: paths, in: tv.string, at: at))
            embeds.filesAdded()
        }
    }

    /// The vault's files changed: an embed that was not found may be there now.
    func embedsChanged() { embedsVersion += 1 }

    /// The person folded or unfolded headings: remembered with the vault's settings, so it holds the next time the note is opened.
    func setFolds(_ new: Set<String>) {
        guard new != folds else { return }
        folds = new
        foldsChanged(new)
    }

    // MARK: Loading and saving, which are the file session's

    func load() { file.load() }
    func save() async { await file.save() }
    func flush() { file.flush() }
    func diskMayHaveChanged() async { await file.diskMayHaveChanged() }
    func keepMine(overwriting onDisk: Data) async { await file.keepMine(overwriting: onDisk) }
    func useDiskVersion() async { await file.useDiskVersion() }
    func saveMineAsCopy() async { await file.saveMineAsCopy() }

    /// Saves unsaved edits and lets go of the text view, which the next note's editor takes over.
    func close() {
        file.close()
        textView = nil
    }

    // MARK: Links and focus

    /// Called by the text view after it shows text. Only the first real load counts; the empty text shown while loading does not.
    func didShowText() {
        guard loadCount > 0 else { return }
        if let heading = pendingHeading { pendingHeading = nil; jump(toHeading: heading) }
        if focusOnLoad, let tv = textView { focusOnLoad = false; tv.window?.makeFirstResponder(tv) }
        if let change = pendingProperties { pendingProperties = nil; self.change(properties: change) }
    }

    /// Gives the note properties or takes them out, as the Enable and Disable Properties items of its menu do.
    func change(properties change: PropertiesChange) {
        guard status == .ready else { return }
        (textView as? EditorNSTextView)?.properties.perform(change)
    }

    /// Cleans up the note's formatting (`FormatCleanup`) as one undoable change to what differs, the caret kept where it was in the text.
    /// Said only when the note is left as it was for a reason.
    func cleanUpFormatting() {
        guard status == .ready, let tv = textView else { notify("“\(FormatCleanup.displayName(of: noteID))” can’t be edited yet, so it was left as it was."); return }
        switch FormatCleanup.clean(tv.string) {
        case .cleaned(let cleaned):
            if let edit = TextEdit.diff(from: tv.string, to: cleaned, keeping: tv.selectedRange()) { tv.apply(edit, selection: nil) }
        case .unchanged: break
        case .declined: notify(FormatCleanup.declinedNotice(for: noteID))
        }
    }

    func jump(toHeading heading: String) {
        guard let tv = textView, let range = WikiLinkFinder.headingRange(heading, in: tv.string) else { return }
        tv.setSelectedRange(NSRange(location: range.location, length: 0))
        tv.scrollRangeToVisible(range)
        tv.showFindIndicator(for: range)
    }

    /// A click on a link in the text, or "Open Link" with the caret in one. `[[#Heading]]` stays in this note.
    func follow(_ url: URL) -> Bool {
        guard let (target, heading) = WikiLinkURL.parse(url) else { return false }
        followLink(target, heading)
        return true
    }

    func followLinkAtCaret() {
        guard let tv = textView, let link = WikiLinkFinder.link(at: tv.selectedRange().location, in: tv.string), !link.isEmbed else { return }
        followLink(link.target, link.heading)
    }

    // MARK: Editing

    func textDidChange() {
        guard status == .ready else { return }
        file.textDidChange()
        if let live = textView?.string { propertiesChange = NoteProperties.change(for: live) }
    }

    /// Applies one targeted edit as a single undoable replacement, through the text view's own change protocol
    /// (`shouldChangeText`, the change, `didChangeText`) so the delegate, undo and the dirty flag all see it, deletions
    /// included. The selection afterwards is the edit's, unless `selection` says otherwise.
    func apply(_ edit: TextEdit, selection: NSRange? = nil) {
        guard status == .ready else { return }
        textView?.apply(edit, selection: selection)
    }

    /// The text view over a table's cell while one is edited. What the formatting controls do to inline text (bold, a link) they do
    /// there; what is for lines (a heading, a list) they do not do.
    private var cell: NSTextView? { (textView as? EditorNSTextView)?.cells.editingView }

    // MARK: Between the title and the text

    /// The title field, which is the note's first line: the text hands the caret up to it and it hands the caret down.
    @ObservationIgnored weak var titleField: NSTextField?

    /// Return in the title: a new line at the top of the text, with the caret on it.
    func newLineBelowTitle() {
        if let tv = textView, let edit = Formatting.lineBelowTitle(in: tv.string) { apply(edit) }
        focusText(scrollingToCaret: true)
    }

    /// Down from the title: the start of the text.
    func moveIntoText() {
        textView?.setSelectedRange(NSRange(location: 0, length: 0))
        focusText(scrollingToCaret: true)
    }

    /// The caret goes to the end of the title, as it does to the end of a line above.
    func focusTitle() {
        guard let field = titleField, let window = field.window else { return }
        window.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    /// Backspace at the very start of the text (`textStart`: under the properties, if the note has them): an empty first line is
    /// removed, then the caret is in the title.
    func backspaceIntoTitle(textStart: Int) {
        if let text = textView?.string as NSString?, text.length > textStart, text.character(at: textStart) == 0x0A {
            apply(TextEdit(range: NSRange(location: textStart, length: 1), replacement: "", selection: NSRange(location: textStart, length: 0)))
        }
        focusTitle()
    }

    func focusText(scrollingToCaret: Bool = false) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        if scrollingToCaret { tv.scrollRangeToVisible(tv.selectedRange()) }
    }

    func toggle(_ inline: Formatting.Inline) { formatting.toggle(inline) }
    func toggle(_ prefix: Formatting.Prefix) { formatting.toggle(prefix) }
    func toggleChecked() { formatting.toggleChecked() }
    /// A click on a task's checkbox: toggles that task and leaves the caret where it was.
    func toggleChecked(atLineStart lineStart: Int) { formatting.toggleChecked(atLineStart: lineStart) }
    func toggleCodeBlock() { formatting.toggleCodeBlock() }
    func selectionMoved(to selection: NSRange) { formatting.selectionMoved(to: selection) }
    func typeStyled(_ typed: String, at range: NSRange, in tv: NSTextView) -> Bool { formatting.typeStyled(typed, at: range, in: tv) }
    func setFormat(_ new: CaretFormat) { formatting.setFormat(new) }

    /// A table of two rows and two columns after the caret's line (the first of them is the header), with its first cell to write in.
    func insertTable() {
        guard cell == nil, let tv = textView else { return }
        let edit = Formatting.insertingTable(rows: 2, columns: 2, in: tv.string, at: tv.selectedRange().location)
        apply(edit)
        (tv as? EditorNSTextView)?.editCell(.init(row: 0, column: 0), ofTableContaining: edit.selection.location)
    }

    /// Asks for a link's text and address in a sheet, and puts the link where the selection was (or the caret is). A selected web
    /// address is offered as the address.
    func insertLink() {
        guard let tv = cell ?? textView, let window = tv.window else { return }
        let range = tv.selectedRange()
        let selected = (tv.string as NSString).substring(with: range)
        let isAddress = selected.range(of: #"^https?://\S+$"#, options: .regularExpression) != nil
        LinkPrompt.present(text: selected, address: isAddress ? selected : "", in: window) { [weak self, weak tv] text, address in
            guard let self, let tv, NSMaxRange(range) <= (tv.string as NSString).length, let address = Formatting.linkAddress(address) else { return }
            tv.apply(Formatting.link(text: text, address: address, replacing: range), selection: nil)
        }
    }

}

/// The note's text view as the formatting controls see it.
extension NSTextView: EditableText {
    var content: String { string }
    var selection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }
    var isComposing: Bool { hasMarkedText() }

    func apply(_ edit: TextEdit, selection: NSRange?) {
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(selection ?? edit.selection)
    }
}
