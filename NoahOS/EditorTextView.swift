import SwiftUI
import AppKit

/// The text view. Its additions: a click on a task's checkbox toggles the task instead of moving the caret, and a header (the
/// note's title) that is part of the document, so that it scrolls away with the text.
final class EditorNSTextView: NSTextView {
    var onToggleTask: ((_ lineStart: Int) -> Void)?

    private let headerHost = NSHostingController(rootView: AnyView(EmptyView()))
    /// The room between the header and the first line of text.
    private let headerGap: CGFloat = 8

    var header: AnyView {
        get { headerHost.rootView }
        set { headerHost.rootView = newValue; needsLayout = true }
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        headerHost.view.autoresizingMask = [.width]
        addSubview(headerHost.view)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The header sits at the top of the document and the text starts below it.
    override func layout() {
        super.layout()
        let height = headerHost.sizeThatFits(in: NSSize(width: bounds.width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        headerHost.view.frame = NSRect(x: 0, y: 0, width: bounds.width, height: height)
        let inset = NSSize(width: textContainerInset.width, height: height + headerGap)
        if textContainerInset != inset { textContainerInset = inset }
    }

    override func mouseDown(with event: NSEvent) {
        if let lineStart = taskLineStart(at: event) { onToggleTask?(lineStart); return }
        super.mouseDown(with: event)
    }

    private func taskLineStart(at event: NSEvent) -> Int? {
        guard let layout = textLayoutManager, let content = textContentStorage else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: point) as? PreviewFragment, let box = fragment.checkboxRect else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard box.offsetBy(dx: frame.minX, dy: frame.minY).insetBy(dx: -3, dy: -3).contains(point) else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }
}

/// The note as editable Markdown with a live preview: the text view's string is exactly the file's text, and what
/// shows is attributes only (`LivePreviewStyler`): headings, emphasis, lists, quotes and links look rendered, and the
/// Markdown characters appear while the caret is in the element being edited. There is no separate source mode.
/// TextKit 2 (never touch `.layoutManager`: it silently downgrades the view to TextKit 1).
/// One text view serves every note: switching notes rebinds it to the new editor and replaces its text, rather than
/// rebuilding the view.
struct EditorTextView: NSViewRepresentable {
    let editor: NoteEditor
    let header: AnyView   // above the first line, and scrolls with it
    @Environment(\.typography) private var typography

    func makeNSView(context: Context) -> NSScrollView {
        let tv = Self.makeTextView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = tv
        tv.delegate = context.coordinator
        tv.textLayoutManager?.delegate = context.coordinator
        tv.onToggleTask = { [weak coordinator = context.coordinator] lineStart in coordinator?.toggleTask(atLineStart: lineStart) }
        context.coordinator.observeEdits(of: tv)
        tv.isRichText = false              // plain text in, plain text out
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: 20, height: 8)   // the height is the header's, see `EditorNSTextView.layout`
        // Every automatic substitution rewrites what the user typed. Markdown source must stay exactly as typed.
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.inlinePredictionType = .no
        tv.setAccessibilityLabel("Note text")
        scroll.drawsBackground = false
        // the note runs up under the window's top strip (its gradient and blur), and starts below it
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: WindowLayout.topStripHeight, left: 0, bottom: 0, right: 0)
        scroll.scrollerInsets = NSEdgeInsets(top: WindowLayout.topStripHeight, left: 0, bottom: 0, right: 0)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -WindowLayout.topStripHeight))
        editor.textView = tv
        return scroll
    }

    /// A TextKit 2 text view in the usual scroll-view arrangement: it grows with its text and follows the scroll view's width.
    private static func makeTextView() -> EditorNSTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.textContainer = container
        contentStorage.addTextLayoutManager(layoutManager)
        let tv = EditorNSTextView(frame: .zero, textContainer: container)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        return tv
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        let c = context.coordinator
        if c.editor !== editor { c.editor = editor; c.appliedLoad = -1; editor.textView = tv }
        c.use(typography, in: tv)
        (tv as? EditorNSTextView)?.header = header
        if c.appliedLoad != editor.loadCount { c.show(editor.text, in: scroll, keepingPosition: editor.keepsPositionOnLoad); c.appliedLoad = editor.loadCount }
        tv.isEditable = editor.status == .ready
        scroll.window?.isDocumentEdited = editor.isDirty
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate, NSTextLayoutManagerDelegate {
        var editor: NoteEditor
        var appliedLoad = -1
        private var isLoading = false
        private let styler = LivePreviewStyler()
        /// Where the text changed since it was last styled.
        private enum PendingEdit: Equatable {
            case none, one(NSRange), several
            mutating func record(_ range: NSRange) { self = self == .none ? .one(range) : .several }
            var range: NSRange? { if case .one(let r) = self { r } else { nil } }
        }
        private var pending = PendingEdit.none
        private var modelIsStale: Bool { pending != .none }   // the styler's model does not describe the text yet
        private var changeVersion = 0, handledVersion = 0
        private var editObserver: NSObjectProtocol?
        init(_ editor: NoteEditor) { self.editor = editor }
        deinit { if let editObserver { NotificationCenter.default.removeObserver(editObserver) } }

        /// AppKit sends no "text changed" notification when the undo manager undoes or redoes an edit, so the text view's
        /// delegate would never hear of it. Every change to the characters passes through the text storage, which does
        /// announce it: a change that `textDidChange` has not already handled is handled right after.
        func observeEdits(of tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            editObserver = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main) { [weak self, weak tv] _ in
                MainActor.assumeIsolated {
                    guard let self, let tv, !self.isLoading, storage.editedMask.contains(.editedCharacters) else { return }
                    self.pending.record(storage.editedRange)
                    self.changeVersion += 1
                    let version = self.changeVersion
                    DispatchQueue.main.async { if self.handledVersion < version { self.textChanged(tv) } }
                }
            }
        }

        func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
            PreviewFragment(textElement: textElement, range: textElement.elementRange)
        }

        /// Restyles the note in a new type scale (the reading size was changed).
        func use(_ typography: Typography, in tv: NSTextView) {
            guard styler.typography != typography else { return }
            styler.typography = typography
            guard let storage = tv.textStorage else { return }
            styler.restyleAll(storage, selection: tv.selectedRange())
            refreshTypingAttributes(of: tv)
        }

        /// Replaces the whole buffer (open, or reload after an external change). Clears undo: it must not undo into another file's text.
        func show(_ text: String, in scroll: NSScrollView, keepingPosition: Bool) {
            let tv = scroll.documentView as! NSTextView
            let origin = scroll.contentView.bounds.origin, selected = tv.selectedRange()
            isLoading = true
            tv.string = text
            let caret = keepingPosition ? NSRange(location: min(selected.location, (text as NSString).length), length: 0) : NSRange(location: 0, length: 0)
            tv.setSelectedRange(caret)
            if let storage = tv.textStorage { styler.restyleAll(storage, selection: tv.selectedRange()) }
            pending = .none; handledVersion = changeVersion
            refreshTypingAttributes(of: tv)
            tv.undoManager?.removeAllActions()
            isLoading = false
            defer { editor.didShowText() }
            if keepingPosition {
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            } else {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            selectionDidChange(tv)
        }

        /// Styles what changed. Never mid-IME composition: the marked text must stay as the input method has it.
        private func restyle(_ tv: NSTextView) {
            guard !tv.hasMarkedText(), let storage = tv.textStorage else { return }
            styler.textChanged(storage, selection: tv.selectedRange(), edited: pending.range)
            pending = .none
            refreshTypingAttributes(of: tv)
        }

        /// What typed text looks like at the caret: the surrounding text's style, never a hidden marker's.
        private func refreshTypingAttributes(of tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            tv.typingAttributes = styler.typingAttributes(in: storage, caret: tv.selectedRange().location)
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading, let tv = notification.object as? NSTextView else { return }
            textChanged(tv)
        }

        private func textChanged(_ tv: NSTextView) {
            handledVersion = changeVersion
            restyle(tv)
            tv.window?.isDocumentEdited = true
            editor.textDidChange()
            selectionDidChange(tv)
        }

        // MARK: Caret

        /// A caret never rests inside a marker that is not shown.
        func textView(_ tv: NSTextView, willChangeSelectionFromCharacterRanges old: [NSValue], toCharacterRanges new: [NSValue]) -> [NSValue] {
            guard !isLoading, !modelIsStale, new.count == 1, let target = new.first?.rangeValue, target.length == 0 else { return new }
            let from = old.first?.rangeValue.location ?? 0
            return [NSValue(range: NSRange(location: styler.model.restingCaret(target.location, from: from), length: 0))]
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isLoading, let tv = notification.object as? NSTextView else { return }
            selectionDidChange(tv)
        }

        /// Shows the address of a link the caret is in, and tells the formatting controls where the caret is.
        private func selectionDidChange(_ tv: NSTextView) {
            let selection = tv.selectedRange()
            guard !modelIsStale, let storage = tv.textStorage else { return }
            if !tv.hasMarkedText() {
                styler.selectionChanged(storage, to: selection)
                refreshTypingAttributes(of: tv)
            }
            editor.setFormat(styler.model.format(at: selection))
        }

        func toggleTask(atLineStart lineStart: Int) { editor.toggleChecked(atLineStart: lineStart) }

        /// Files are LF-only (CR files open read-only), so pasted CR/CRLF is converted rather than letting it mix line endings in.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let s = replacementString, s.contains("\r") else { return true }
            let normalized = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            tv.insertText(normalized, replacementRange: range)
            return false
        }

        func textView(_ tv: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            return editor.follow(url)
        }

        /// Return continues lists, Backspace and Delete remove what the user sees (a line's hidden marker, a styled span's
        /// character) and never half a marker, Tab and Shift-Tab indent list items.
        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            let sel = tv.selectedRange()
            let edit: TextEdit?
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                edit = sel.length == 0 ? Formatting.returnKey(in: tv.string, caret: sel.location) : nil
            case #selector(NSResponder.deleteBackward(_:)):
                edit = sel.length == 0 && !modelIsStale ? styler.model.backspace(at: sel.location, in: tv.string) : nil
            case #selector(NSResponder.deleteForward(_:)):
                edit = sel.length == 0 && !modelIsStale ? styler.model.deleteForward(at: sel.location, in: tv.string) : nil
            case #selector(NSResponder.insertTab(_:)):
                edit = Formatting.indent(.deeper, in: tv.string, selection: sel)
            case #selector(NSResponder.insertBacktab(_:)):
                edit = Formatting.indent(.shallower, in: tv.string, selection: sel)
            default:
                edit = nil
            }
            guard let edit else { return false }
            editor.apply(edit)
            return true
        }
    }
}
