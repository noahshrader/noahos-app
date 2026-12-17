import SwiftUI
import AppKit

/// The note as editable Markdown *source*: the text view's string is exactly the file's text, styled with attributes only.
/// TextKit 2 (never touch `.layoutManager`: it silently downgrades the view to TextKit 1).
/// One text view serves every note: switching notes rebinds it to the new editor and replaces its text, rather than
/// rebuilding the view.
struct EditorTextView: NSViewRepresentable {
    let editor: NoteEditor

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.isRichText = false              // plain text in, plain text out
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.usesFindBar = true
        tv.textContainerInset = NSSize(width: 20, height: 16)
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
        editor.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        let c = context.coordinator
        if c.editor !== editor { c.editor = editor; c.appliedLoad = -1; editor.textView = tv }
        if c.appliedLoad != editor.loadCount { c.show(editor.text, in: scroll, keepingPosition: editor.keepsPositionOnLoad); c.appliedLoad = editor.loadCount }
        tv.isEditable = editor.status == .ready
        scroll.window?.isDocumentEdited = editor.isDirty
    }

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var editor: NoteEditor
        var appliedLoad = -1
        private var isLoading = false
        init(_ editor: NoteEditor) { self.editor = editor }

        /// Replaces the whole buffer (open, or reload after an external change). Clears undo: it must not undo into another file's text.
        func show(_ text: String, in scroll: NSScrollView, keepingPosition: Bool) {
            let tv = scroll.documentView as! NSTextView
            let origin = scroll.contentView.bounds.origin, selected = tv.selectedRange()
            isLoading = true
            tv.string = text
            if let storage = tv.textStorage { SourceStyle.apply(to: storage) }
            tv.undoManager?.removeAllActions()
            isLoading = false
            defer { editor.didShowText() }
            if keepingPosition {
                tv.setSelectedRange(NSRange(location: min(selected.location, (text as NSString).length), length: 0))
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            } else {
                tv.scrollToBeginningOfDocument(nil)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading, let tv = notification.object as? NSTextView else { return }
            if !tv.hasMarkedText(), let storage = tv.textStorage { SourceStyle.apply(to: storage) }   // never restyle mid-IME composition
            tv.window?.isDocumentEdited = true
            editor.textDidChange()
        }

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

        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), tv.selectedRange().length == 0,
                  let edit = Formatting.returnKey(in: tv.string, caret: tv.selectedRange().location) else { return false }
            editor.apply(edit)
            return true
        }
    }
}
