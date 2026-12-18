import SwiftUI
import AppKit

/// One open note: loads it, tracks edits, saves safely (manual, autosave, on switch, on quit), and detects changes made
/// to the file by anything else. The live text is the text view's own string; this class never keeps a second copy of it.
@MainActor @Observable final class NoteEditor {
    enum Status: Equatable { case loading, ready, readOnly(String), failed }
    enum Conflict: Equatable { case changedOnDisk(Data), deletedOnDisk }

    let noteID: String
    let url: URL
    /// Where the files this note embeds are, for showing them in the text.
    let embeds: EmbedSource?
    /// Counts the times the vault's files changed, so that what shows of them is made again.
    private(set) var embedsVersion = 0

    private(set) var status: Status = .loading
    /// What the menus can do with the note's properties as it is now (`NoteProperties.change(for:)`), kept as it is edited so that a
    /// menu, which is built from it, never offers what was just done.
    private(set) var propertiesChange: PropertiesChange?
    private(set) var text = ""                    // the text of the last load from disk; the view shows it whenever `loadCount` changes. Not the live buffer.
    private(set) var loadCount = 0
    private(set) var keepsPositionOnLoad = false
    private(set) var isDirty = false
    private(set) var changedOnDisk = false        // unsaved edits, and the file was modified underneath them
    private(set) var caretFormat = CaretFormat()    // what the text at the caret is in
    /// Bold, italic, strike or code asked for at an empty caret, which the text does not have yet: they are written round what is typed
    /// there (`typeStyled`), so that no Markdown shows before it.
    private(set) var pending = PendingStyle()
    @ObservationIgnored private var isTypingStyled = false
    /// What the formatting controls show: what the caret is in, and what is asked for at it.
    var format: CaretFormat {
        var f = caretFormat
        f.bold = f.bold || pending.styles.contains(.bold); f.italic = f.italic || pending.styles.contains(.italic)
        f.strike = f.strike || pending.styles.contains(.strike); f.code = f.code || pending.styles.contains(.code)
        return f
    }
    var conflict: Conflict?
    var errorMessage: String?

    @ObservationIgnored weak var textView: NSTextView?
    @ObservationIgnored private var base: DiskState?
    @ObservationIgnored private var autosave: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?     // saves run one at a time, in order
    @ObservationIgnored private var isSaving = false
    @ObservationIgnored private let notify: @MainActor (String) -> Void
    @ObservationIgnored private let followLink: @MainActor (_ target: String, _ heading: String?) -> Void
    @ObservationIgnored private let foldsChanged: @MainActor (Set<String>) -> Void
    /// The headings folded in this note (`FoldableHeading.key`), as they were saved and as the person has changed them since.
    @ObservationIgnored private(set) var folds: Set<String>
    @ObservationIgnored private var pendingHeading: String?
    @ObservationIgnored private var focusOnLoad: Bool
    @ObservationIgnored private var pendingProperties: PropertiesChange?

    private static let autosaveDelay: Duration = .seconds(1.5)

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

    // MARK: Loading

    func load() { Task { await reload(keepingPosition: false) } }

    /// Replaces the buffer with what is on disk. Unless `force` (the user chose to discard their edits), text typed while
    /// the file was being read is never replaced.
    private func reload(keepingPosition: Bool, force: Bool = false) async {
        let url = url
        guard let (data, state) = await Task.detached(priority: .userInitiated) { NoteWriter.read(url) }.value else {
            if status == .loading { status = .failed }
            return
        }
        if !force && isDirty { changedOnDisk = true; return }
        switch NoteContent.decode(data) {
        case .editable(let t): text = t; status = .ready; propertiesChange = NoteProperties.change(for: t)
        case .readOnly(let t, let reason): text = t; status = .readOnly(reason.message); propertiesChange = nil
        }
        base = state
        isDirty = false; changedOnDisk = false; conflict = nil
        keepsPositionOnLoad = keepingPosition
        loadCount += 1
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
            if let edit = TextEdit.diff(from: tv.string, to: cleaned, keeping: tv.selectedRange()) { apply(edit, in: tv) }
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
        isDirty = true
        if let live = textView?.string { propertiesChange = NoteProperties.change(for: live) }
        scheduleAutosave()
    }

    /// Applies one targeted edit as a single undoable replacement, through the text view's own change protocol
    /// (`shouldChangeText`, the change, `didChangeText`) so the delegate, undo and the dirty flag all see it, deletions
    /// included. The selection afterwards is the edit's, unless `selection` says otherwise.
    func apply(_ edit: TextEdit, selection: NSRange? = nil) {
        guard status == .ready, let tv = textView else { return }
        apply(edit, selection: selection, in: tv)
    }

    private func apply(_ edit: TextEdit, selection: NSRange? = nil, in tv: NSTextView) {
        guard tv.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        tv.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        tv.didChangeText()
        tv.setSelectedRange(selection ?? edit.selection)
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

    func toggle(_ inline: Formatting.Inline) {
        guard let tv = cell ?? textView else { return }
        let selection = tv.selectedRange()
        if cell == nil {
            let here = pending.location == selection.location ? pending.styles : []
            if here.contains(inline) {   // asked for again: taken back (what was typed in it is a span now, which is left as it is)
                setPending(PendingStyle(styles: here.subtracting([inline]), location: selection.location))
                return
            }
            // at an empty caret there is no text to style yet: the style waits for the first thing typed
            if Formatting.startsStyle(inline, in: tv.string, selection: selection) {
                setPending(PendingStyle(styles: here.union([inline]), location: selection.location))
                return
            }
        }
        apply(Formatting.toggle(inline, in: tv.string, selection: selection), selection: nil, in: tv)
    }

    private func setPending(_ new: PendingStyle) {
        pending = new
        let code = new.styles.contains(.code)
        (textView as? EditorNSTextView)?.inlineCodeCaret.state = !code ? .idle : new.closing == 0 ? .waiting(at: new.location) : .typing
    }

    /// The caret moved off where styles were asked for, or something was selected: they are forgotten.
    func selectionMoved(to selection: NSRange) {
        if !isTypingStyled, !pending.styles.isEmpty, selection.length > 0 || selection.location != pending.location { setPending(PendingStyle()) }
    }

    /// What is typed where styles are pending is written with them (`Formatting.typing`). False if it is not for this: it is typed as
    /// it is, and the styles are forgotten.
    func typeStyled(_ typed: String, at range: NSRange, in tv: NSTextView) -> Bool {
        guard !pending.styles.isEmpty, !isTypingStyled else { return false }
        guard range.length == 0, range.location == pending.location, !tv.hasMarkedText(),
              let result = Formatting.typing(typed, under: pending, in: tv.string) else { setPending(PendingStyle()); return false }
        isTypingStyled = true; defer { isTypingStyled = false }
        setPending(result.pending)
        apply(result.edit, in: tv)
        return true
    }

    func toggle(_ prefix: Formatting.Prefix) {
        guard cell == nil, let tv = textView, let edit = Formatting.toggle(prefix, in: tv.string, selection: tv.selectedRange()) else { return }
        apply(edit)
    }

    func toggleChecked() {
        guard cell == nil, let tv = textView, let edit = Formatting.toggleChecked(in: tv.string, selection: tv.selectedRange()) else { return }
        apply(edit)
    }

    /// A click on a task's checkbox: toggles that task and leaves the caret where it was.
    func toggleChecked(atLineStart lineStart: Int) {
        guard let tv = textView, let edit = Formatting.toggleChecked(in: tv.string, selection: NSRange(location: lineStart, length: 0)) else { return }
        apply(edit, selection: tv.selectedRange())
    }

    func toggleCodeBlock() {
        guard cell == nil, let tv = textView, let edit = Formatting.toggleCodeBlock(in: tv.string, selection: tv.selectedRange()) else { return }
        apply(edit)
    }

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
            apply(Formatting.link(text: text, address: address, replacing: range), in: tv)
        }
    }

    func setFormat(_ new: CaretFormat) { if new != caretFormat { caretFormat = new } }

    // MARK: Saving

    private func scheduleAutosave() {
        autosave?.cancel()
        guard conflict == nil else { return }
        autosave = Task {
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else { return }
            await save()
        }
    }

    func save() async {
        autosave?.cancel()
        let previous = saveChain
        let task = Task { await previous?.value; await performSave() }
        saveChain = task
        await task.value
    }

    private func performSave() async {
        guard status == .ready, isDirty, conflict == nil, let base, let tv = textView else { return }
        let snapshot = tv.string, data = Data(snapshot.utf8), url = url, expected = base.sha256
        isSaving = true
        let result = await Task.detached(priority: .userInitiated) { Result { try NoteWriter.save(data, to: url, expecting: expected) } }.value
        isSaving = false
        switch result {
        case .success(.saved(let state)), .success(.unchanged(let state)):
            self.base = state
            changedOnDisk = false
            if textView?.string == snapshot { isDirty = false } else { scheduleAutosave() }   // typed more while saving
        case .failure(SaveError.conflict(let onDisk)): conflict = .changedOnDisk(onDisk)
        case .failure(SaveError.missing): conflict = .deletedOnDisk
        case .failure(SaveError.verifyFailed): errorMessage = "The note could not be saved safely, so it was left as it was."
        case .failure(let error as CocoaError) where error.code == .fileWriteNoPermission:
            errorMessage = "NoahOS does not have permission to change files in this folder. Choose the vault folder again (File > Open Vault Folder) to allow it."
        case .failure(let error): errorMessage = "The note could not be saved: \(error.localizedDescription)"
        }
    }

    // MARK: Changes made by something else

    /// Call when the index reports the file changed, and when the app becomes active.
    func diskMayHaveChanged() async {
        guard status == .ready, !isSaving, conflict == nil, let base else { return }
        let url = url
        guard let (_, state) = await Task.detached(priority: .userInitiated) { NoteWriter.read(url) }.value else {
            if isDirty { conflict = .deletedOnDisk }
            return
        }
        if state.sha256 == base.sha256 { self.base = state; return }      // our own save, or a touch: nothing to do
        if isDirty { changedOnDisk = true }                                // never replace text the user has not saved
        else { await reload(keepingPosition: true) }
    }

    // MARK: Resolving a conflict (each is the user's explicit choice)

    func keepMine(overwriting onDisk: Data) async {
        base = DiskState(data: onDisk)   // the user has now seen the disk version and chose to replace it
        conflict = nil
        await save()
    }

    func useDiskVersion() async {
        conflict = nil
        await reload(keepingPosition: true, force: true)
    }

    func saveMineAsCopy() async {
        guard let snapshot = textView?.string else { return }
        let data = Data(snapshot.utf8), url = url
        do {
            let copy = try await Task.detached { try NoteWriter.saveCopy(data, besideNoteAt: url) }.value
            notify("Your edits were saved as “\(copy.lastPathComponent)”.")
            conflict = nil
            if textView?.string == snapshot { await useDiskVersion() }   // anything typed meanwhile stays as unsaved edits
        } catch { errorMessage = "Your edits could not be saved as a copy: \(error.localizedDescription)" }
    }

    // MARK: Leaving
    //
    // Unsaved edits are never dropped. If the note changed, vanished or could not be written, they go to a new
    // "(my edits)" note instead, and the person is told.

    /// Writes unsaved edits now, before returning. For quitting and for switching vaults, when nothing else can run.
    func flush() {
        guard let (data, expected) = takePendingEdits() else { return }
        if let message = Self.writeOrKeepCopy(data, to: url, expecting: expected) { notify(message) }
    }

    /// Saves unsaved edits and lets go of the text view, which the next note's editor takes over. The save waits for one
    /// already in flight, so that is not mistaken for someone else's change. After this the editor can no longer read or
    /// write the buffer, so a late save can never pick up another note's text.
    func close() {
        let pending = saveChain
        let edits = takePendingEdits()
        textView = nil
        guard let (data, _) = edits else { return }
        let url = url, notify = notify
        Task {
            await pending?.value
            guard let expected = base?.sha256 else { return }   // the in-flight save may have moved the baseline
            if let message = await Task.detached(operation: { Self.writeOrKeepCopy(data, to: url, expecting: expected) }).value { notify(message) }
        }
    }

    /// The buffer and the baseline it must still match on disk, if there is anything to save. Marks the editor clean.
    private func takePendingEdits() -> (data: Data, expected: String)? {
        autosave?.cancel()
        guard status == .ready, isDirty, let base, let tv = textView else { return nil }
        isDirty = false
        return (Data(tv.string.utf8), base.sha256)
    }

    /// Nil when the note was written; otherwise what happened to the edits.
    nonisolated private static func writeOrKeepCopy(_ data: Data, to url: URL, expecting expected: String) -> String? {
        let name = url.lastPathComponent
        let reason: String
        do { _ = try NoteWriter.save(data, to: url, expecting: expected); return nil }
        catch SaveError.conflict, SaveError.missing { reason = "“\(name)” changed on disk" }
        catch { reason = "“\(name)” could not be saved (\(error.localizedDescription))" }
        do {
            let copy = try NoteWriter.saveCopy(data, besideNoteAt: url)
            return "\(reason), so your edits were saved as “\(copy.lastPathComponent)”."
        } catch {
            return "\(reason), and your latest edits could not be saved as a copy either: \(error.localizedDescription)"
        }
    }
}
