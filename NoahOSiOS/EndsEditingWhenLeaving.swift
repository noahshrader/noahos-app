import SwiftUI

extension View {
    /// Puts the keyboard away as the screen starts to go (the back button, a swipe back), as Apple Notes does, and not once it is gone.
    func endsEditingWhenLeaving() -> some View { background(LeavingObserver()) }
}

/// A view controller in the screen's own, which hears it start to go: `viewWillDisappear` runs when the transition begins.
private struct LeavingObserver: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            view.window?.endEditing(true)
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}
