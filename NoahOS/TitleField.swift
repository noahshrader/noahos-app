import SwiftUI
import AppKit

/// The note's title (a `TitleTextView`, as a reminder's is), which is its file's name, shown as the first line of the note and behaving as one: click anywhere along
/// it to edit; Return makes a new line at the top of the text and goes onto it; Down from its last line, and Right at the end, go to the text;
/// Escape puts the old name back and goes to the text. The text's first line goes back up to it with Up, Left and Backspace
/// (see `NoteEditor.focusTitle`). Leaving the field renames the note if the name was changed; the name is checked as any
/// rename is, and links in other notes follow it. A note that has no name yet (`WorkspaceCore.blankNotes`) shows the placeholder.
struct TitleField: NSViewRepresentable {
    let editor: NoteEditor
    let name: String
    let typography: Typography
    let commit: (String) -> Void

    func makeNSView(context: Context) -> TitleTextView {
        let view = TitleTextView()
        view.prepareAsTitle()
        view.string = name
        view.delegate = context.coordinator
        view.focusChanged = { [weak coordinator = context.coordinator] focused in coordinator?.parent.editor.formatting.inTitle = focused }
        editor.titleField = view
        return view
    }

    func updateNSView(_ view: TitleTextView, context: Context) {
        context.coordinator.parent = self
        view.show(name, hint: WorkspaceCore.untitled, layout: typography.titleAttributes(.noteTitle), color: .textColor)      // a rename elsewhere, or a change of type
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TitleTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: view.fittingHeight(width: width))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TitleField
        init(_ parent: TitleField) { self.parent = parent }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let atEnd = textView.selectedRange.length == 0 && textView.selectedRange.location == (textView.string as NSString).length
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                parent.editor.newLineBelowTitle()
            case #selector(NSResponder.moveDown(_:)) where (textView as? TitleTextView)?.caretIsOnLastLine ?? true, #selector(NSResponder.insertTab(_:)): parent.editor.moveIntoText()
            case #selector(NSResponder.moveRight(_:)) where atEnd: parent.editor.moveIntoText()
            case #selector(NSResponder.cancelOperation(_:)):
                (textView as? TitleTextView)?.setText(parent.name)
                parent.editor.focusText()
            default: return false
            }
            return true
        }

        /// A title is one line: a line break that is pasted in is a space.
        func textDidChange(_ notification: Notification) { (notification.object as? TitleTextView)?.joinLines() }

        /// Renames the note if the title was changed. An empty one is not a name, so the old one comes back.
        func textDidEndEditing(_ notification: Notification) {
            guard let view = notification.object as? TitleTextView else { return }
            let title = view.string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty, title != parent.name { parent.commit(title) }
            view.setText(parent.name)
        }
    }
}
