import SwiftUI
import UIKit

/// A reminder's title being written, a new one's or one written in place: the text, wrapped as the row shows it, with the keyboard up as soon as
/// it is shown and, over the keyboard, the bar every text on the phone has (`ReminderKeyboardBar`, made like the note's `FormatBar`). A title is
/// one line: Return, or a line break pasted in, ends it, and so does leaving it, by the bar or by a touch anywhere else, which does nothing more
/// (`endsEditingOnTouchOutside`). `end` may be called more than once.
struct ReminderTitleField: View {
    @Binding var text: String
    var placeholder = ""
    /// Brings the details up, from a bubble on the bar beside the one that puts the keyboard away; nil for a reminder that has none yet.
    var details: (() -> Void)?
    let end: () -> Void

    var body: some View {
        TitleTextView(text: $text, details: details, end: end)
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text(placeholder).foregroundStyle(.tertiary).allowsHitTesting(false) }
            }
            .alignmentGuide(.firstTextBaseline) { _ in UIFont.preferredFont(forTextStyle: .body).ascender }      // the row's circle sits on its first line
            .endsEditingOnTouchOutside(true)
    }
}

private struct TitleTextView: UIViewRepresentable {
    @Binding var text: String
    let details: (() -> Void)?
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .preferredFont(forTextStyle: .body)      // the row's own text
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .done
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = ReminderKeyboardBar { [weak view] in view?.resignFirstResponder() }
        view.inputAccessoryView = bar
        context.coordinator.bar = bar
        DispatchQueue.main.async { view.becomeFirstResponder() }      // once it is in the window
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.field = self
        context.coordinator.bar?.details = details
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var field: TitleTextView
        var bar: ReminderKeyboardBar?

        init(_ field: TitleTextView) { self.field = field }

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

/// The bar over the keyboard while a reminder's title is written: at the right, as on a note, the bubble that puts the keyboard away, and beside
/// it, for a reminder that exists, one that brings its details up.
final class ReminderKeyboardBar: UIView {
    var details: (() -> Void)? { didSet { detailsBubble?.isHidden = details == nil } }
    private var detailsBubble: UIVisualEffectView?

    init(close: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: KeyboardBar.height))
        autoresizingMask = .flexibleHeight
        backgroundColor = .clear
        let closeBubble = KeyboardBar.closeBubble(in: self, close)
        let detailsBubble = KeyboardBar.bubble(KeyboardBar.button("Details", "info.circle") { [weak self] in self?.details?() }, in: self)
        detailsBubble.trailingAnchor.constraint(equalTo: closeBubble.leadingAnchor, constant: -KeyboardBar.margin.side).isActive = true
        detailsBubble.isHidden = true
        self.detailsBubble = detailsBubble
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: KeyboardBar.height) }
}
