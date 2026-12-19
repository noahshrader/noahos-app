import UIKit

/// The bar above the keyboard, as Apple Notes has it: a capsule of Liquid Glass floating over the keyboard, its controls spread evenly
/// across it. The common ones are a button each (a checklist, a bulleted and a numbered list, a quote, a link); the rest of what the Mac's
/// toolbar and Format menu have (`FormatAction`) is in the menu on "Aa": the heading levels, bold, italic, strikethrough, code, a code
/// block, indent and outdent, each marked when the caret is in it. What the caret is in shows as pressed on the buttons.
///
/// There is no button to put the keyboard away: dragging down on the note does it (`keyboardDismissMode`), and so does leaving the note.
final class FormatBar: UIView {
    enum Action {
        case format(FormatAction)
        /// A heading level, or nil for body text.
        case heading(Int?)
        case indent(Formatting.IndentDirection)
        case link
    }

    var perform: (Action) -> Void = { _ in }
    private var toggles: [(FormatAction, UIButton)] = []
    private var stylesButton: UIButton?
    private var controls: [UIButton] = []
    private var format = CaretFormat()

    /// The capsule's height, and the room above it (the text) and below it (the keyboard).
    private static let capsuleHeight: CGFloat = 46
    private static let margin = (top: CGFloat(6), bottom: CGFloat(8), side: CGFloat(8))
    /// The room between the capsule's edge and its controls, which also sets how round a pressed control is.
    private static let rowInset = (side: CGFloat(4), vertical: CGFloat(3))

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.capsuleHeight + Self.margin.top + Self.margin.bottom))
        autoresizingMask = .flexibleHeight
        backgroundColor = .clear

        let capsule = UIVisualEffectView(effect: UIGlassEffect())
        capsule.cornerConfiguration = .capsule()
        capsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)

        let row = UIStackView(arrangedSubviews: [stylesMenu(), toggle(.checklist), toggle(.bullet), toggle(.numbered), toggle(.quote),
                                                 button("Insert Link", "link") { [weak self] in self?.perform(.link) }])
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.alignment = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        capsule.contentView.addSubview(row)

        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin.side),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin.side),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: Self.margin.top),
            capsule.heightAnchor.constraint(equalToConstant: Self.capsuleHeight),
            row.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: Self.rowInset.side),
            row.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -Self.rowInset.side),
            row.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: Self.rowInset.vertical),
            row.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -Self.rowInset.vertical),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.capsuleHeight + Self.margin.top + Self.margin.bottom)
    }

    /// Shows what the caret is in, and whether the note can be changed at all.
    func show(_ format: CaretFormat, canEdit: Bool) {
        self.format = format
        for (action, button) in toggles { button.isSelected = action.isOn(format) }
        stylesButton?.isSelected = Self.isStyled(format)
        for control in controls { control.isEnabled = canEdit }
    }

    /// Whether the caret is in anything the "Aa" menu sets.
    private static func isStyled(_ format: CaretFormat) -> Bool {
        format.heading != nil || [FormatAction.bold, .italic, .strike, .code, .codeBlock].contains { $0.isOn(format) }
    }

    // MARK: Building

    private func toggle(_ action: FormatAction) -> UIButton {
        let button = button(action.title, action.symbol) { [weak self] in self?.perform(.format(action)) }
        toggles.append((action, button))
        return button
    }

    /// "Aa": the menu of the text's styles, made as it is opened, so that what the caret is in is marked.
    private func stylesMenu() -> UIButton {
        let button = button("Text Styles", "textformat") {}
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.styleItems() ?? []) }])
        button.showsMenuAsPrimaryAction = true
        stylesButton = button
        return button
    }

    private func styleItems() -> [UIMenuElement] {
        func item(_ action: FormatAction) -> UIAction {
            UIAction(title: action.title, image: UIImage(systemName: action.symbol), state: action.isOn(format) ? .on : .off) { [weak self] _ in self?.perform(.format(action)) }
        }
        let body = UIAction(title: "Body", image: UIImage(systemName: "text.alignleft"), state: format.heading == nil ? .on : .off) { [weak self] _ in self?.perform(.heading(nil)) }
        let levels = (1...6).map { level in
            UIAction(title: "Heading \(level)", state: format.heading == level ? .on : .off) { [weak self] _ in self?.perform(.heading(level)) }
        }
        return [
            UIMenu(title: "Heading", image: UIImage(systemName: "textformat.size"), children: [body] + levels),
            UIMenu(options: .displayInline, children: FormatAction.inline.map(item)),
            UIMenu(options: .displayInline, children: [item(.codeBlock)]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Indent", image: UIImage(systemName: "increase.indent")) { [weak self] _ in self?.perform(.indent(.deeper)) },
                UIAction(title: "Outdent", image: UIImage(systemName: "decrease.indent")) { [weak self] _ in self?.perform(.indent(.shallower)) },
            ]),
        ]
    }

    /// A control of the bar: its symbol on a cell of the capsule, and the system's own highlight for what is on.
    private func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in run() })
        button.accessibilityLabel = title
        button.tintColor = .label
        button.configurationUpdateHandler = { button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? .tertiarySystemFill : .clear
            configuration?.background.cornerRadius = (Self.capsuleHeight - 2 * Self.rowInset.vertical) / 2
            button.configuration = configuration
        }
        controls.append(button)
        return button
    }
}
