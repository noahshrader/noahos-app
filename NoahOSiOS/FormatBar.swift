import UIKit

/// The bar above the keyboard, as Apple Notes has it: a capsule of Liquid Glass floating over the keyboard, with a button for each of the
/// Mac's toolbar and Format menu's actions (`FormatAction`) and the rest of what the phone does: the heading levels in the menu on "Aa", then
/// bold, italic, strikethrough, outdent and indent, a checklist, a bulleted and a numbered list, a quote, a link, code, a code block and a table. What the
/// caret is in shows as pressed. The controls are spread evenly where they fit and scroll where they do not. The bar has no button for the keyboard: dragging
/// down on the note puts it away, as does leaving the note.
final class FormatBar: UIView {
    enum Action {
        case format(FormatAction)
        /// A heading level, or nil for body text.
        case heading(Int?)
        case indent(Formatting.IndentDirection)
        case link
        case table
    }

    var perform: (Action) -> Void = { _ in }
    private var toggles: [(FormatAction, UIButton)] = []
    private var headingsButton: UIButton?
    private var tableButton: UIButton?
    private var controls: [UIButton] = []
    private var format = CaretFormat()

    /// The width of a control (more where the row has room to spread them), below which the row scrolls.
    private static let minimumControlWidth: CGFloat = 52

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: KeyboardBar.height))
        autoresizingMask = .flexibleHeight
        backgroundColor = .clear

        let capsule = KeyboardBar.glass(in: self)
        let row = UIStackView(arrangedSubviews: [headingsMenu()] + FormatAction.emphasis.map(toggle) + [
                                                  button("Outdent", "decrease.indent") { [weak self] in self?.perform(.indent(.shallower)) },
                                                  button("Indent", "increase.indent") { [weak self] in self?.perform(.indent(.deeper)) },
                                                  toggle(.checklist), toggle(.bullet), toggle(.numbered), toggle(.quote),
                                                  makeLinkButton(),
                                                  toggle(.code), toggle(.codeBlock),
                                                  makeTableButton()])
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.alignment = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        for control in row.arrangedSubviews { control.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumControlWidth).isActive = true }
        let scroll = UIScrollView()
        scroll.cornerConfiguration = .capsule()      // the row is cut off by the capsule's own curve where it scrolls under an end of it, not by a rectangle inside it
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        capsule.contentView.addSubview(scroll)

        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: KeyboardBar.margin.side),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -KeyboardBar.margin.side),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: KeyboardBar.margin.top),
            capsule.heightAnchor.constraint(equalToConstant: KeyboardBar.capsuleHeight),
            // The scroll view is the whole capsule, so that what it cuts off is cut off by the capsule's shape; the room round the controls is the row's.
            scroll.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: capsule.contentView.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: KeyboardBar.rowInset.side),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -KeyboardBar.rowInset.side),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: KeyboardBar.rowInset.vertical),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -KeyboardBar.rowInset.vertical),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor, constant: -2 * KeyboardBar.rowInset.vertical),
            row.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * KeyboardBar.rowInset.side),      // spread across the capsule where they fit
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: KeyboardBar.height)
    }

    /// Shows what the caret is in, and whether the note can be changed at all.
    func show(_ format: CaretFormat, canEdit: Bool) {
        self.format = format
        for (action, button) in toggles { button.isSelected = action.isOn(format) }
        headingsButton?.isSelected = format.heading != nil
        linkButton?.isSelected = format.link
        linkButton?.accessibilityLabel = format.link ? "Edit Link" : "Insert Link"
        for control in controls { control.isEnabled = canEdit }
    }

    // MARK: Building

    private func toggle(_ action: FormatAction) -> UIButton {
        let button = button(action.title, action.symbol) { [weak self] in self?.perform(.format(action)) }
        toggles.append((action, button))
        return button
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

    /// "Aa": the menu of the heading levels (`HeadingLevels`), made as it is opened, so that the one the caret is in is marked.
    private func headingsMenu() -> UIButton {
        let button = button("Headings", "textformat") {}
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.headingItems() ?? []) }])
        button.showsMenuAsPrimaryAction = true
        headingsButton = button
        return button
    }

    private func headingItems() -> [UIMenuElement] {
        let body = UIAction(title: "Body", image: UIImage(systemName: "text.alignleft"), state: format.heading == nil ? .on : .off) { [weak self] _ in self?.perform(.heading(nil)) }
        let levels = HeadingLevels.offered.map { (level: Int) in
            UIAction(title: HeadingLevels.name(of: level), state: format.heading == level ? .on : .off) { [weak self] _ in self?.perform(.heading(level)) }
        }
        return [body] + levels
    }

    /// The link button makes a link, or, while the caret is in one, opens it to change.
    private var linkButton: UIButton?
    private func makeLinkButton() -> UIButton {
        let button = button("Insert Link", "link") { [weak self] in self?.perform(.link) }
        linkButton = button
        return button
    }

    /// A control of the bar, which is off while the note cannot be changed.
    private func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        let button = KeyboardBar.button(title, symbol, run)
        controls.append(button)
        return button
    }
}
