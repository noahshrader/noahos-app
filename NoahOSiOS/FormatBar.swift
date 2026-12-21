import UIKit

/// The bar above the keyboard, as Apple Notes has it: a capsule of Liquid Glass floating over the keyboard, with a button for each of the
/// Mac's toolbar and Format menu's actions (`FormatAction`) and the rest of what the phone does: the heading levels in the menu on "Aa", then
/// bold, italic, strikethrough, outdent and indent, a checklist, a bulleted and a numbered list, a quote, a link, code, a code block and a table. What the
/// caret is in shows as pressed. The controls are spread evenly where they fit and scroll where they do not. To its right, a bubble of its
/// own puts the keyboard away (dragging down on the note does it too, as does leaving the note).
final class FormatBar: UIView {
    enum Action {
        case format(FormatAction)
        /// A heading level, or nil for body text.
        case heading(Int?)
        case indent(Formatting.IndentDirection)
        case link
        case table
        case closeKeyboard
    }

    var perform: (Action) -> Void = { _ in }
    private var toggles: [(FormatAction, UIButton)] = []
    private var headingsButton: UIButton?
    private var tableButton: UIButton?
    private var controls: [UIButton] = []
    private var format = CaretFormat()

    /// The capsule's height, and the room above it (the text) and below it (the keyboard).
    private static let capsuleHeight: CGFloat = 46
    private static let margin = (top: CGFloat(6), bottom: CGFloat(8), side: CGFloat(8))
    /// The room between the capsule's edge and its controls, which also sets how round a pressed control is.
    private static let rowInset = (side: CGFloat(4), vertical: CGFloat(3))
    /// The width of a control (more where the row has room to spread them), below which the row scrolls.
    private static let minimumControlWidth: CGFloat = 52

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.capsuleHeight + Self.margin.top + Self.margin.bottom))
        autoresizingMask = .flexibleHeight
        backgroundColor = .clear

        let capsule = glass()
        let row = UIStackView(arrangedSubviews: [headingsMenu()] + FormatAction.emphasis.map(toggle) + [
                                                  button("Outdent", "decrease.indent") { [weak self] in self?.perform(.indent(.shallower)) },
                                                  button("Indent", "increase.indent") { [weak self] in self?.perform(.indent(.deeper)) },
                                                  toggle(.checklist), toggle(.bullet), toggle(.numbered), toggle(.quote),
                                                  button("Insert Link", "link") { [weak self] in self?.perform(.link) },
                                                  toggle(.code), toggle(.codeBlock),
                                                  makeTableButton()])
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.alignment = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        for control in row.arrangedSubviews { control.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumControlWidth).isActive = true }
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        capsule.contentView.addSubview(scroll)

        let keyboard = glass()
        let close = makeButton("Close Keyboard", "keyboard.chevron.compact.down") { [weak self] in self?.perform(.closeKeyboard) }
        close.translatesAutoresizingMaskIntoConstraints = false
        keyboard.contentView.addSubview(close)

        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin.side),
            capsule.trailingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: -Self.margin.side),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: Self.margin.top),
            capsule.heightAnchor.constraint(equalToConstant: Self.capsuleHeight),
            keyboard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin.side),
            keyboard.topAnchor.constraint(equalTo: capsule.topAnchor),
            keyboard.widthAnchor.constraint(equalToConstant: Self.capsuleHeight),
            keyboard.heightAnchor.constraint(equalToConstant: Self.capsuleHeight),
            close.leadingAnchor.constraint(equalTo: keyboard.contentView.leadingAnchor, constant: Self.rowInset.side),
            close.trailingAnchor.constraint(equalTo: keyboard.contentView.trailingAnchor, constant: -Self.rowInset.side),
            close.topAnchor.constraint(equalTo: keyboard.contentView.topAnchor, constant: Self.rowInset.vertical),
            close.bottomAnchor.constraint(equalTo: keyboard.contentView.bottomAnchor, constant: -Self.rowInset.vertical),
            scroll.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: Self.rowInset.side),
            scroll.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -Self.rowInset.side),
            scroll.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: Self.rowInset.vertical),
            scroll.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -Self.rowInset.vertical),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            row.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),      // spread across the capsule where they fit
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
        headingsButton?.isSelected = format.heading != nil
        for control in controls { control.isEnabled = canEdit }
    }

    // MARK: Building

    private func toggle(_ action: FormatAction) -> UIButton {
        let button = button(action.title, action.symbol) { [weak self] in self?.perform(.format(action)) }
        toggles.append((action, button))
        return button
    }

    /// A capsule of Liquid Glass, for the bar's controls to sit in.
    private func glass() -> UIVisualEffectView {
        let capsule = UIVisualEffectView(effect: UIGlassEffect())
        capsule.cornerConfiguration = .capsule()
        capsule.translatesAutoresizingMaskIntoConstraints = false
        addSubview(capsule)
        return capsule
    }

    /// What the table button offers while a cell of a table is edited (nil when none is): its row and column, and the table. Without it the button
    /// makes a table.
    var tableMenu: (() -> [UIMenuElement])? {
        didSet {
            guard let button = tableButton else { return }
            let provider = tableMenu
            button.menu = provider.map { provider in UIMenu(children: [UIDeferredMenuElement.uncached { completion in completion(provider()) }]) }
            button.showsMenuAsPrimaryAction = provider != nil
            button.accessibilityLabel = provider == nil ? "Insert Table" : "Table"
        }
    }

    private func makeTableButton() -> UIButton {
        let button = button("Insert Table", "tablecells") { [weak self] in self?.perform(.table) }
        tableButton = button
        return button
    }

    /// "Aa": the menu of the heading levels, made as it is opened, so that the one the caret is in is marked.
    private func headingsMenu() -> UIButton {
        let button = button("Headings", "textformat") {}
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.headingItems() ?? []) }])
        button.showsMenuAsPrimaryAction = true
        headingsButton = button
        return button
    }

    private func headingItems() -> [UIMenuElement] {
        let body = UIAction(title: "Body", image: UIImage(systemName: "text.alignleft"), state: format.heading == nil ? .on : .off) { [weak self] _ in self?.perform(.heading(nil)) }
        let levels = (1...6).map { (level: Int) in
            UIAction(title: "Heading \(level)", state: format.heading == level ? .on : .off) { [weak self] _ in self?.perform(.heading(level)) }
        }
        return [body] + levels
    }

    /// A control of the bar, which is off while the note cannot be changed.
    private func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        let button = makeButton(title, symbol, run)
        controls.append(button)
        return button
    }

    /// A control: its symbol on a cell of the capsule, and the system's own highlight for what is on.
    private func makeButton(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.contentInsets = .zero      // so that the row's width is the controls' own, not the system's padding on the widest symbol
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in run() })
        button.accessibilityLabel = title
        button.tintColor = .label
        button.configurationUpdateHandler = { button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? .tertiarySystemFill : .clear
            configuration?.background.cornerRadius = (Self.capsuleHeight - 2 * Self.rowInset.vertical) / 2
            button.configuration = configuration
        }
        return button
    }
}
