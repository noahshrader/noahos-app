import UIKit

/// The note's title field, which shows the placeholder `WorkspaceCore.untitled`, greyed, while it is empty: a note that has no name yet.
final class NoteTitleTextView: UITextView {
    private let placeholder = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.text = WorkspaceCore.untitled
        placeholder.textColor = .placeholderText
        placeholder.isUserInteractionEnabled = false
        addSubview(placeholder)
        NotificationCenter.default.addObserver(self, selector: #selector(showPlaceholderIfEmpty), name: UITextView.textDidChangeNotification, object: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var text: String! { didSet { showPlaceholderIfEmpty() } }
    override var font: UIFont? { didSet { placeholder.font = font } }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholder.frame = CGRect(origin: CGPoint(x: textContainerInset.left + textContainer.lineFragmentPadding, y: textContainerInset.top), size: placeholder.intrinsicContentSize)
    }

    @objc private func showPlaceholderIfEmpty() { placeholder.isHidden = !(text ?? "").isEmpty }
}

/// The title field's delegate: Return goes on into the text, and leaving the field hands what is in it over.
final class TitleDelegate: NSObject, UITextViewDelegate {
    private let commit: (String) -> Void
    private let returned: () -> Void
    private let focused: (Bool) -> Void

    init(commit: @escaping (String) -> Void, returned: @escaping () -> Void, focused: @escaping (Bool) -> Void) {
        self.commit = commit
        self.returned = returned
        self.focused = focused
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        (textView.superview as? NoteUITextView)?.titleBeforeEditing = textView.text
        focused(true)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        returned()
        return false
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        focused(false)
        commit(textView.text)
    }
}

extension NoteTextView {
    enum Title: Equatable {
        /// The note's name, edited there.
        case note(String)
        /// The screen's own title (the Scratchpad's), in the look of a large title: not the note's name, and not edited.
        case screen(String)

        var text: String {
            switch self { case .note(let text), .screen(let text): text }
        }
        var isNote: Bool { if case .note = self { true } else { false } }
        /// Where the text starts, from the view's edge (the room at its right is the same): in line with the title, which for the screen's is at the margin of the other
        /// screens' titles.
        var textLeading: CGFloat { isNote ? PreviewFragment.textLeading : SectionCard.inset }
    }
}
