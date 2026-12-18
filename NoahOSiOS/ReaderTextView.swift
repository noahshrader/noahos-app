import SwiftUI
import UIKit

/// A note's text, styled by the same `LivePreviewStyler` and drawn by the same `PreviewFragment` as the Mac editor, in a text view that
/// cannot be edited. The text view holds the note's exact Markdown; headings, lists, quotes and the rest are attributes on it, and
/// tables, the properties box and embedded pictures and files are drawn in the room their lines leave. The note's title is above
/// its text, as on the Mac, and scrolls with it.
struct ReaderTextView: UIViewRepresentable {
    let title: String
    let text: String
    /// Where the note's embedded files are; without it they are shown as written.
    let embeds: EmbedSource?
    let openLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = ReaderUITextView(usingTextLayoutManager: true)
        view.onColumnWidthChange = { [weak coordinator = context.coordinator, weak view] width in
            if let view { coordinator?.columnWidthChanged(width, in: view) }
        }
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 8, left: PreviewFragment.gutter, bottom: 32, right: PreviewFragment.gutter)
        view.noteTitleLabel.font = context.coordinator.typography.platformFont(.noteTitle)
        view.textLayoutManager?.delegate = context.coordinator
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        (view as? ReaderUITextView)?.noteTitleLabel.text = title
        context.coordinator.openLink = openLink
        context.coordinator.embeds = embeds
        context.coordinator.show(text, in: view)
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate, NSTextLayoutManagerDelegate {
        var openLink: (URL) -> Void = { _ in }
        /// The size of the text follows the reader's chosen text size (as at the time the note is shown).
        private let styler = LivePreviewStyler(typography: Typography(base: UIFontMetrics.default.scaledValue(for: 17)))
        var typography: Typography { styler.typography }
        private var shown: String?
        var embeds: EmbedSource?

        func show(_ text: String, in view: UITextView) {
            guard text != shown else { return }
            shown = text
            styler.embeds = embeds
            styler.displayScale = view.traitCollection.displayScale
            styler.redraw = { [weak view] in
                guard let manager = view?.textLayoutManager else { return }
                manager.invalidateLayout(for: manager.documentRange)       // a picture has been decoded: it is drawn again
            }
            let storage = view.textStorage
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
            styler.restyleAll(storage, selection: NSRange(location: 0, length: 0))
        }

        /// Tables and the properties box are made again for the new width, once the layout pass that found it is over.
        func columnWidthChanged(_ width: CGFloat, in view: UITextView) {
            styler.columnWidth = width
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                styler.restyleObjects(in: view.textStorage)
            }
        }

        func textLayoutManager(_ manager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
            PreviewFragment(textElement: textElement, range: textElement.elementRange)
        }

        /// A link to a note in the vault is followed here; web and mail links are left to the system.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content, url.scheme == "noahos-link" else { return defaultAction }
            return UIAction { [weak self] _ in self?.openLink(url) }
        }
    }
}

/// Says how wide the text is (the room tables and the properties box fit) whenever that changes: at the first layout, and on rotation.
/// Holds the note's title in the room above the text, which the top inset leaves for it.
private final class ReaderUITextView: UITextView {
    var onColumnWidthChange: ((CGFloat) -> Void)?
    private var columnWidth: CGFloat = 0
    /// The room above the text, once the title and its spacing are over.
    private static let textTop: CGFloat = 8

    /// Lazy, because `UITextView(usingTextLayoutManager:)` does not run this class's own initializers.
    lazy var noteTitleLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        label.textColor = Palette.label
        label.accessibilityTraits = .header
        addSubview(label)
        return label
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        let left = textContainerInset.left + textContainer.lineFragmentPadding
        let width = (bounds.width - textContainerInset.left - textContainerInset.right - 2 * textContainer.lineFragmentPadding).rounded(.down)
        if width > 0 {
            let height = noteTitleLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
            noteTitleLabel.frame = CGRect(x: left, y: NoteTitleSpacing.top, width: width, height: height)
            let top = NoteTitleSpacing.top + height + NoteTitleSpacing.bottom + Self.textTop
            if textContainerInset.top != top { textContainerInset.top = top }
        }
        if width > 0, width != columnWidth { columnWidth = width; onColumnWidthChange?(width) }
    }
}
