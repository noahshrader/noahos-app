import SwiftUI

/// The icon of the window's header controls: one size, one look.
struct HeaderIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .foregroundStyle(.secondary)
    }
}

/// An icon button of the window's headers (sidebar, search, new folder).
struct HeaderIconButton: View {
    let title: String
    let systemImage: String
    var help: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { HeaderIcon(systemImage: systemImage) }
            .buttonStyle(.plain)
            .help(help ?? title)
            .accessibilityLabel(title)
    }
}
