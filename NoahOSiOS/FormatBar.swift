import UIKit

/// The bar above the keyboard: the formatting actions that the Mac's toolbar and Format menu have (`FormatAction`), a menu of the
/// heading levels, indent and outdent, a link, and a button that puts the keyboard away. What the caret is in shows as pressed.
/// It scrolls sideways when the screen is narrower than its buttons.
final class FormatBar: UIInputView {
    enum Action {
        case format(FormatAction)
        /// A heading level, or nil for body text.
        case heading(Int?)
        case indent(Formatting.IndentDirection)
        case link
        case dismiss
    }

    var perform: (Action) -> Void = { _ in }
    private var toggles: [(FormatAction, UIButton)] = []
    private var headingButton: UIButton?
    private var controls: [UIButton] = []

    private static let height: CGFloat = 44

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.height), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        for action in FormatAction.inline { row.addArrangedSubview(toggle(action)) }
        row.addArrangedSubview(headingMenu())
        for action in FormatAction.blocks { row.addArrangedSubview(toggle(action)) }
        row.addArrangedSubview(button("Outdent", "decrease.indent") { [unowned self] in perform(.indent(.shallower)) })
        row.addArrangedSubview(button("Indent", "increase.indent") { [unowned self] in perform(.indent(.deeper)) })
        row.addArrangedSubview(button("Insert Link", "link") { [unowned self] in perform(.link) })

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        let done = button("Hide Keyboard", "keyboard.chevron.compact.down") { [unowned self] in perform(.dismiss) }
        done.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        addSubview(done)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: done.leadingAnchor),
            done.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4), done.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    /// Shows what the caret is in, and whether the note can be changed at all.
    func show(_ format: CaretFormat, canEdit: Bool) {
        for (action, button) in toggles { button.isSelected = action.isOn(format) }
        headingButton?.isSelected = format.heading != nil
        for control in controls { control.isEnabled = canEdit }
    }

    // MARK: Building

    private func toggle(_ action: FormatAction) -> UIButton {
        let button = button(action.title, action.symbol) { [unowned self] in perform(.format(action)) }
        toggles.append((action, button))
        return button
    }

    /// The heading levels and body text, as a menu on one button, as on the Mac.
    private func headingMenu() -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "textformat.size")
        configuration.baseForegroundColor = .label
        let button = UIButton(configuration: configuration)
        let body = UIAction(title: "Body", image: UIImage(systemName: "text.alignleft")) { [unowned self] _ in perform(.heading(nil)) }
        let levels = (1...6).map { level in UIAction(title: "Heading \(level)") { [unowned self] _ in perform(.heading(level)) } }
        button.menu = UIMenu(children: [body] + levels)
        button.showsMenuAsPrimaryAction = true
        style(button, title: "Heading")
        headingButton = button
        controls.append(button)
        return button
    }

    private func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in run() })
        style(button, title: title)
        controls.append(button)
        return button
    }

    /// A control of the bar: 44 points square, and the system's own highlight for what is on.
    private func style(_ button: UIButton, title: String) {
        button.accessibilityLabel = title
        button.tintColor = .label
        button.configurationUpdateHandler = { button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? .tertiarySystemFill : .clear
            configuration?.background.cornerRadius = 8
            button.configuration = configuration
        }
        button.changesSelectionAsPrimaryAction = false
        button.widthAnchor.constraint(equalToConstant: 40).isActive = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
    }
}
