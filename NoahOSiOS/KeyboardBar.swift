import UIKit

/// What the bars over the keyboard are made of, so that every one sits and looks the same: the note's formatting bar (`FormatBar`) and a
/// reminder's (`ReminderKeyboardBar`). Each is a text view's `inputAccessoryView`, so it comes up and goes down with the keyboard, and at
/// its right a bubble of Liquid Glass of its own puts the keyboard away.
enum KeyboardBar {
    /// A capsule's height, and the room above it (the text) and below it (the keyboard), and at the sides.
    static let capsuleHeight: CGFloat = 46
    static let margin = (top: CGFloat(6), bottom: CGFloat(8), side: CGFloat(8))
    /// The room between a capsule's edge and its controls, which also sets how round a pressed control is.
    static let rowInset = (side: CGFloat(4), vertical: CGFloat(3))
    /// A bar's whole height.
    static var height: CGFloat { capsuleHeight + margin.top + margin.bottom }

    /// A capsule of Liquid Glass in `bar`, for controls to sit in.
    static func glass(in bar: UIView) -> UIVisualEffectView {
        let capsule = UIVisualEffectView(effect: UIGlassEffect())
        capsule.cornerConfiguration = .capsule()
        capsule.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(capsule)
        return capsule
    }

    /// A round bubble in `bar` holding one control, at the capsules' height; the caller places it across.
    static func bubble(_ button: UIButton, in bar: UIView) -> UIVisualEffectView {
        let bubble = glass(in: bar)
        button.translatesAutoresizingMaskIntoConstraints = false
        bubble.contentView.addSubview(button)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: bar.topAnchor, constant: margin.top),
            bubble.widthAnchor.constraint(equalToConstant: capsuleHeight),
            bubble.heightAnchor.constraint(equalToConstant: capsuleHeight),
            button.leadingAnchor.constraint(equalTo: bubble.contentView.leadingAnchor, constant: rowInset.side),
            button.trailingAnchor.constraint(equalTo: bubble.contentView.trailingAnchor, constant: -rowInset.side),
            button.topAnchor.constraint(equalTo: bubble.contentView.topAnchor, constant: rowInset.vertical),
            button.bottomAnchor.constraint(equalTo: bubble.contentView.bottomAnchor, constant: -rowInset.vertical),
        ])
        return bubble
    }

    /// The bubble that puts the keyboard away, at the bar's right.
    static func closeBubble(in bar: UIView, _ close: @escaping () -> Void) -> UIVisualEffectView {
        let bubble = bubble(button("Close Keyboard", "keyboard.chevron.compact.down", close), in: bar)
        bubble.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -margin.side).isActive = true
        return bubble
    }

    /// A control: its symbol on a cell of a capsule, and the system's own highlight for what is on.
    static func button(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol)
        configuration.contentInsets = .zero      // so that a row's width is the controls' own, not the system's padding on the widest symbol
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in run() })
        button.accessibilityLabel = title
        button.tintColor = .label
        button.configurationUpdateHandler = { button in
            var configuration = button.configuration
            configuration?.background.backgroundColor = button.isSelected ? .tertiarySystemFill : .clear
            configuration?.background.cornerRadius = (capsuleHeight - 2 * rowInset.vertical) / 2
            button.configuration = configuration
        }
        return button
    }
}
