import SwiftUI
import UIKit

/// A reminder's title, wrapped as the row shows it. It is one text view whether the title is being written or only shown, so that it is the same height and on the same
/// baseline in both: the row's `Text` and a text view lay a line out differently (by the font's leading), and a row that changed one for the other moved, and the ones
/// under it with it. Shown, it is read-only and takes no touch (a tap on the row starts the writing); being written, the keyboard is up as soon as it is, with nothing over
/// it. A title is one line: Return, or a line break pasted in, ends it, and so does the keyboard going away (swiped down) or another text taking it, as a tap on another
/// reminder's title does. `end` may be called more than once.
struct ReminderTitleField: View {
    @Environment(\.typography) private var typography
    @Binding var text: String
    var placeholder = ""
    /// Whether the title is being written; a new reminder's always is.
    var isEditing = true
    /// A done reminder is grey and struck through, as a checked item is in a note, until it is written.
    var isCompleted = false
    let end: () -> Void

    var body: some View {
        TitleTextView(text: $text, isEditing: isEditing, isCompleted: isCompleted, end: end)
            .overlay(alignment: .topLeading) {
                if text.isEmpty, isEditing { Text(placeholder).foregroundStyle(.tertiary).allowsHitTesting(false) }
            }
            .alignmentGuide(.firstTextBaseline) { [font = typography.reminderTitleFont] _ in font.ascender }      // the row's circle sits on its first line
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }      // the row's rule starts where the title does, as it did when the title was a `Text` (a list takes it from one)
    }
}

extension Typography {
    /// A reminder's title: the body font, the row's own text, which the row is laid out by (its baseline) as well as the text view drawn in.
    var reminderTitleFont: UIFont { themedPlatformFont(.body) }
}

extension View {
    /// Sets a row's circle on its title's first line (`ReminderTitleField`, which gives the row its baseline): its centre on the centre of the line's text, the middle of the font's ascent
    /// and descent above the baseline, and not its bottom on the baseline, which leaves the text low.
    func centredOnTitleLine() -> some View { modifier(CentredOnTitleLine()) }
}

private struct CentredOnTitleLine: ViewModifier {
    @Environment(\.typography) private var typography

    func body(content: Content) -> some View {
        content.alignmentGuide(.firstTextBaseline) { [font = typography.reminderTitleFont] dimensions in
            dimensions[VerticalAlignment.center] + (font.ascender + font.descender) / 2
        }
    }
}

private struct TitleTextView: UIViewRepresentable {
    @Binding var text: String
    let isEditing: Bool
    let isCompleted: Bool
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .done
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.field = self
        let font = context.environment.typography.reminderTitleFont
        if view.font != font { view.font = font }
        if view.text != text { view.text = text }
        coordinator.show(in: view, isEditing: isEditing, isCompleted: isCompleted)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: TitleTextView
        private var wasEditing = false

        init(_ field: TitleTextView) { self.field = field }

        /// The title as it is now: written (editable, with the keyboard once it is in the window) or shown (read-only, taking no touch, grey and struck through if done).
        func show(in view: UITextView, isEditing: Bool, isCompleted: Bool) {
            let done = isCompleted && !isEditing
            view.isEditable = isEditing
            view.isSelectable = isEditing
            view.isUserInteractionEnabled = isEditing
            view.textColor = done ? Palette.secondaryLabel : Palette.label
            let all = NSRange(location: 0, length: view.textStorage.length)
            if done { view.textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: all) }
            else { view.textStorage.removeAttribute(.strikethroughStyle, range: all) }
            defer { wasEditing = isEditing }
            if isEditing, !wasEditing {
                DispatchQueue.main.async { [weak view] in view?.becomeFirstResponder() }      // once it is in the window, and not while the list is being made again
            } else if !isEditing, view.isFirstResponder {
                view.resignFirstResponder()
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text.contains(where: \.isNewline) else { return true }
            if text != "\n" {      // pasted: kept on the one line
                textView.textStorage.replaceCharacters(in: range, with: text.split(whereSeparator: \.isNewline).joined(separator: " "))
                field.text = textView.text
            }
            field.end()
            return false
        }

        func textViewDidChange(_ textView: UITextView) { field.text = textView.text }

        func textViewDidEndEditing(_ textView: UITextView) { field.end() }
    }
}

/// Keeps the keyboard up while the writing moves from one title to another. A title that is let go of (its row is made again as the one tapped is
/// opened) has the keyboard taken from it a moment before the new one's text view is in the window and has it, and the keyboard slid away and back
/// at each tap. Before the move (`hold`), an invisible text view of the list's takes the keyboard, so that it never has no one; the
/// title that is opened takes it from there, and if none does the keyboard is put away.
@MainActor enum KeyboardHolder {
    fileprivate static weak var view: UITextView?
    #if DEBUG
    static var isHolding: Bool { view?.isFirstResponder == true }      // for `-devTaskTitle`
    #endif

    /// Called before the writing moves: if a title has the keyboard, the holder takes it.
    static func hold() {
        guard let holder = view, let window = holder.window, !holder.isFirstResponder, isWriting(in: window, except: holder) else { return }
        holder.becomeFirstResponder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if holder.isFirstResponder { holder.resignFirstResponder() } }
    }

    private static func isWriting(in view: UIView, except holder: UIView) -> Bool {
        if view is UITextView, view !== holder, view.isFirstResponder { return true }
        for subview in view.subviews where isWriting(in: subview, except: holder) { return true }      // a loop: not a lazy search, which asks each view twice
        return false
    }
}

/// The holder, in the list's background: not seen, not touched, and not in the way of the layout.
struct KeyboardHolderView: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.alpha = 0      // not hidden: a hidden view cannot take the keyboard
        view.isUserInteractionEnabled = false
        view.returnKeyType = .done
        KeyboardHolder.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}
    static func dismantleUIView(_ view: UITextView, coordinator: ()) { if KeyboardHolder.view === view { KeyboardHolder.view = nil } }
}
