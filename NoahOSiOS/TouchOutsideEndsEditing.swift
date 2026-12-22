import SwiftUI
import UIKit

extension View {
    /// While `isEditing`, a touch anywhere in the window except the text being written (the keyboard is another window) only
    /// ends the writing: it does not also do what it was aimed at, so a tap on another day's heading closes the line and a
    /// second tap there opens one. UIKit only moves the keyboard when something takes it, so the list's own space and the bars
    /// left a new reminder open.
    func endsEditingOnTouchOutside(_ isEditing: Bool) -> some View {
        background(TouchShieldHolder(isActive: isEditing))
    }
}

private struct TouchShieldHolder: UIViewRepresentable {
    let isActive: Bool

    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ holder: Holder, context: Context) { holder.isActive = isActive }
    static func dismantleUIView(_ holder: Holder, coordinator: ()) { holder.isActive = false }
}

/// An invisible view that, while active, keeps a `TouchShield` over its window.
private final class Holder: UIView {
    var isActive = false { didSet { update(for: window) } }
    private let shield = TouchShield()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        update(for: newWindow)
    }

    private func update(for window: UIWindow?) {
        guard isActive, let window else { shield.removeFromSuperview(); return }
        guard shield.superview !== window else { return }
        shield.frame = window.bounds
        window.addSubview(shield)
    }
}

/// Covers the window, except where the text being written is: a touch there goes on to the text, any other one ends the writing
/// and goes no further.
private final class TouchShield: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }
    required init?(coder: NSCoder) { fatalError() }

    /// With nothing being written (the keyboard was put away by its own button, or the field went with its row, which a list does not always
    /// tell the view that holds the shield), the shield takes itself away and the touch goes on, so it can never be left over the window.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let editing = window?.firstResponderView else {
            DispatchQueue.main.async { [weak self] in if self?.window?.firstResponderView == nil { self?.removeFromSuperview() } }
            return nil
        }
        return editing.point(inside: convert(point, to: editing), with: event) ? nil : self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        window?.endEditing(true)
    }
}

private extension UIView {
    var firstResponderView: UIView? { isFirstResponder ? self : subviews.lazy.compactMap(\.firstResponderView).first }
}
