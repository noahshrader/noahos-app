import SwiftUI
import AppKit

/// The note's title, which is its file's name, shown as the first line of the note and behaving as one: click anywhere along
/// it to edit; Return makes a new line at the top of the text and goes onto it; Down, and Right at the end, go to the text;
/// Escape puts the old name back and goes to the text. The text's first line goes back up to it with Up, Left and Backspace
/// (see `NoteEditor.focusTitle`). Leaving the field renames the note if the name was changed; the name is checked as any
/// rename is, and links in other notes follow it. A note that has no name yet (`VaultCore.blankNotes`) shows the placeholder.
struct TitleField: NSViewRepresentable {
    let editor: NoteEditor
    let name: String
    let typography: Typography
    let commit: (String) -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = VaultCore.untitled
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 3
        field.stringValue = name
        field.delegate = context.coordinator
        editor.titleField = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.font = typography.platformFont(.noteTitle)
        field.textColor = .labelColor
        if field.currentEditor() == nil, field.stringValue != name { field.stringValue = name }   // renamed elsewhere
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        field.preferredMaxLayoutWidth = width
        let height = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 30
        return CGSize(width: width, height: height.rounded(.up))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TitleField
        init(_ parent: TitleField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let atEnd = textView.selectedRange.length == 0 && textView.selectedRange.location == (textView.string as NSString).length
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.editor.newLineBelowTitle()
            case #selector(NSResponder.moveDown(_:)): parent.editor.moveIntoText()
            case #selector(NSResponder.moveRight(_:)) where atEnd: parent.editor.moveIntoText()
            case #selector(NSResponder.cancelOperation(_:)):
                (control as? NSTextField)?.stringValue = parent.name
                parent.editor.focusText()
            default: return false
            }
            return true
        }

        /// The title's caret is the text's colour, as the note's (`configureForMarkdown`): the field's editor is the window's own text view.
        func controlTextDidBeginEditing(_ notification: Notification) {
            (notification.userInfo?["NSFieldEditor"] as? NSTextView)?.insertionPointColor = .labelColor
        }

        /// Renames the note if the title was changed. An empty one is not a name, so the old one comes back.
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            if !title.isEmpty, title != parent.name { parent.commit(title) }
            field.stringValue = parent.name
        }
    }
}
