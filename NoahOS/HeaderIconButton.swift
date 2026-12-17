import SwiftUI

/// The icon of the window's header controls: one size, one look.
struct HeaderIcon: View {
    static let glyphSize: CGFloat = 14
    static let boxSide: CGFloat = 28

    let systemImage: String
    /// Whether what the icon stands for is on (the caret is in bold text): shown on a light fill.
    var isOn = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Self.glyphSize))
            .frame(width: Self.boxSide, height: Self.boxSide)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(isOn ? 0.1 : 0)))
            .contentShape(Rectangle())
            .foregroundStyle(.primary)   // the same as the folder's name in the list header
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
