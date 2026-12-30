import SwiftUI
import AppKit

/// One open note: its text view's side of it (formatting, the title, links, files dropped in), over the note's life on disk
/// (`NoteFileSession`: loading, saving, changes made to the file by anything else). The live text is the text view's own string; this
/// class never keeps a second copy of it.
@MainActor @Observable final class NoteEditor {
    typealias Status = NoteFileSession.Status
    typealias Conflict = NoteFileSession.Conflict

    /// The note's id (its path in the workspace). It changes when the note is renamed or moved, which the editor goes through as the same editor: its
    /// text, caret, scroll and undo are kept. The file's own place follows when the file has moved (`NoteFileSession.release`).
    private(set) var noteID: String
    /// The note's title and folder, which are its id's.
    var title: String { NotePath.title(of: noteID) }
    var folder: String { FolderPath.parent(of: noteID) }
    var url: URL { file.url }
    /// The note's life on disk, whose alerts the screen shows.
    @ObservationIgnored let file: NoteFileSession
    /// Where the files this note embeds are, for showing them in the text. Set once the editor is made, by what knows where the workspace's files are.
    @ObservationIgnored var embeds: EmbedSource?
    /// Counts the times the workspace's files changed, so that what shows of them is made again.
    private(set) var embedsVersion = 0

    var status: Status { file.status }
    /// What the menus can do with the note's properties as it is now, kept as it is edited so that a menu, which is built from it, never
    /// offers what was just done.
    var propertiesChange: PropertiesChange? { formatting.propertiesChange }
    var text: String { file.text }                // the text of the last load from disk; the view shows it whenever `loadCount` changes. Not the live buffer.
    var loadCount: Int { file.loadCount }
    var keepsPositionOnLoad: Bool { file.keepsPositionOnLoad }
    func position(afterLoad old: Int) -> Int { file.position(afterLoad: old) }   // a position from before the last load, where it is after it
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
    @ObservationIgnored private let followLink: @MainActor (_ noteID: String, _ target: String, _ heading: String?) -> Void
    @ObservationIgnored private let foldsChanged: @MainActor (_ noteID: String, _ keys: Set<String>) -> Void
    /// The headings folded in this note (`FoldableHeading.key`), as they were saved and as the person has changed them since.
    @ObservationIgnored private(set) var folds: Set<String>
    @ObservationIgnored private var pendingHeading: String?
    @ObservationIgnored private var focusOnLoad: Bool
    /// The caret goes in the title, not the text, when the note is shown: it has no name yet (`WorkspaceCore.blankNotes`).
    @ObservationIgnored var focusesTitleOnLoad = false
    @ObservationIgnored private var pendingProperties: PropertiesChange?

    /// - Parameters:
    ///   - heading: scroll here once the note is shown (`[[Note#Heading]]`)
    ///   - focus: put the caret in the note once it is shown (a note just created)
    ///   - folds: the headings that are folded when the note is shown; `foldsChanged` hears of every change, with the note's id as it is then
    ///   - followLink: given the note's id as it is then, so that a rename does not leave it with the old one
    init(noteID: String, url: URL, heading: String? = nil, focus: Bool = false, properties: PropertiesChange? = nil,
         folds: Set<String> = [], foldsChanged: @escaping @MainActor (_ noteID: String, _ keys: Set<String>) -> Void = { _, _ in },
         notify: @escaping @MainActor (String) -> Void,
         saved: @escaping @MainActor (_ noteID: String) -> Void = { _ in },
         edited: @escaping @MainActor (_ noteID: String) -> Void = { _ in },
         followLink: @escaping @MainActor (_ noteID: String, _ target: String, _ heading: String?) -> Void) {
        self.noteID = noteID; self.pendingHeading = heading; self.focusOnLoad = focus; self.pendingProperties = properties
        self.notify = notify; self.followLink = followLink
        self.folds = folds; self.foldsChanged = foldsChanged
        file = NoteFileSession(url: url, permissionMessage:
            "NoahOS does not have permission to change files in this folder. Choose the workspace folder again (File > Open Workspace Folder) to allow it.",
                               notify: notify)
        #if DEBUG
        file.useLaunchVersions()
        #endif
        file.didSave = { [weak self] in if let self { saved(self.noteID) } }
        file.didEdit = { [weak self] in if let self { edited(self.noteID) } }
        file.liveText = { [weak self] in self?.textView?.string }
        formatting.text = { [weak self] in self?.textView }
        formatting.cell = { [weak self] in self?.cell }
        formatting.canEdit = { [weak self] in self?.status == .ready }
        formatting.taskToggled = { [weak self] in Task { await self?.file.save() } }
        formatting.pendingChanged = { [weak self] new in
            let code = new.styles.contains(.code)
            (self?.textView as? EditorNSTextView)?.inlineCodeCaret.state = !code ? .idle : new.closing == 0 ? .waiting(at: new.location) : .typing
        }
        file.didLoad = { [weak self] text in self?.formatting.textChanged(to: text) }
    }

    /// Brings files that were dropped or pasted into the workspace and embeds them at `index`, each on a line of its own. The files
    /// are copied off the main thread (they may be large, or still in iCloud); `scratch` holds those that were made for this, and
    /// is removed when they are in.
    func attach(_ urls: [URL], at index: Int, scratch: URL) {
        guard status == .ready, let embeds else { try? FileManager.default.removeItem(at: scratch); return }
        let length = textView?.string.utf16.count
        Task {
            let results = await offMain {
                urls.map { url in Result { try WorkspaceOperations.importAttachment(from: url, root: embeds.root) } }
            }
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

    /// The workspace's files changed: an embed that was not found may be there now.
    func embedsChanged() { embedsVersion += 1 }

    /// The person folded or unfolded headings: remembered with the workspace's settings, so it holds the next time the note is opened.
    func setFolds(_ new: Set<String>) {
        guard new != folds else { return }
        folds = new
        foldsChanged(noteID, new)
    }

    // MARK: Renaming and moving

    /// The note is being renamed or moved: it is now `newID`, at once, and what is shown stays as it is. Nothing is written until the file is where
    /// it is going (`finishMove`): the workspace holds the session meanwhile (`NoteFileSession.hold`), so what is typed stays in the buffer.
    func beginMove(to newID: String) { noteID = newID }

    /// The file is where it is going (`url`), or, if the move was refused, where it was (nil: the caller has put the id back with `beginMove`).
    func finishMove(at url: URL?) { file.finishMove(at: url) }

    // MARK: Loading and saving, which are the file session's

    /// `known`: the text the workspace's index holds of the note, shown at once and confirmed by the read (`NoteFileSession.load`).
    func load(seededWith known: String? = nil) { file.load(seededWith: known) }
    func save() async { await file.save() }
    func flush() { file.flush() }
    func diskMayHaveChanged(indexHolds stamp: FileStamp? = nil) async { await file.diskMayHaveChanged(indexHolds: stamp) }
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
        if focusOnLoad, let tv = textView {
            focusOnLoad = false
            if focusesTitleOnLoad { focusTitle() } else { tv.window?.makeFirstResponder(tv) }
        }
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
        if let notice = formatting.cleanUpFormatting(noteID: noteID) { notify(notice) }
    }

    /// Set by what knows the workspace: asks where to keep this note as a PDF and writes it (`WorkspaceStore.exportPDF(of:)`).
    @ObservationIgnored var exportPDFAsked: (() -> Void)?
    func exportPDF() { exportPDFAsked?() }

    func jump(toHeading heading: String) {
        guard let tv = textView, let range = WikiLinkFinder.headingRange(heading, in: tv.string) else { return }
        tv.setSelectedRange(NSRange(location: range.location, length: 0))
        tv.scrollRangeToVisible(range)
        tv.showFindIndicator(for: range)
    }

    /// A click on a link in the text, or "Open Link" with the caret in one. `[[#Heading]]` stays in this note.
    func follow(_ url: URL) -> Bool {
        guard let (target, heading) = WikiLinkURL.parse(url) else { return false }
        followLink(noteID, target, heading)
        return true
    }

    func followLinkAtCaret() {
        guard let tv = textView, let link = WikiLinkFinder.link(at: tv.selectedRange().location, in: tv.string), !link.isEmbed else { return }
        followLink(noteID, link.target, link.heading)
    }

    // MARK: Editing

    /// `propertiesShown`: whether the note's frontmatter is shown as properties, as the model that was just parsed for this text has it (nil: there is none yet).
    func textDidChange(propertiesShown: Bool?) {
        guard status == .ready else { return }
        file.textDidChange()
        if let live = textView?.string { formatting.textChanged(to: live, propertiesShown: propertiesShown) }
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
        if let tv = textView, let edit = Formatting.removingEmptyLineBelowTitle(in: tv.string, textStart: textStart) { apply(edit) }
        focusTitle()
    }

    func focusText(scrollingToCaret: Bool = false) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        if scrollingToCaret { tv.scrollRangeToVisible(tv.selectedRange()) }
    }

    /// A table of two rows and two columns after the caret's line (the first of them is the header), with its first cell to write in.
    func insertTable() {
        guard cell == nil, let tv = textView else { return }
        let edit = Formatting.insertingTable(rows: 2, columns: 2, in: tv.string, at: tv.selectedRange().location)
        apply(edit)
        (tv as? EditorNSTextView)?.editCell(.init(row: 0, column: 0), ofTableContaining: edit.selection.location)
    }

    /// Takes the link at `location` away, leaving its name.
    func removeLink(at location: Int) {
        guard let tv = textView, let edit = Formatting.LinkSheet(text: tv.string, selection: NSRange(location: location, length: 0)).removing else { return }
        tv.apply(edit, selection: nil)
    }

    /// The link sheet (`LinkPrompt`): Edit Link for the link the selection is in, or the one at `location` in the note's text, which a click on it gives; else Insert Link, for a new link
    /// in place of the selection.
    func editLink(at location: Int? = nil) {
        guard let tv = location == nil ? cell ?? textView : textView, let window = tv.window else { return }
        let sheet = Formatting.LinkSheet(text: tv.string, selection: location.map { NSRange(location: $0, length: 0) } ?? tv.selectedRange(), inCell: tv === cell)
        LinkPrompt.present(sheet, in: window) { [weak tv] edit in
            guard let tv, NSMaxRange(edit.range) <= (tv.string as NSString).length else { return }
            tv.apply(edit, selection: nil)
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
