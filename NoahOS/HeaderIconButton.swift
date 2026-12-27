import SwiftUI

/// The icon of the window's header controls: one size, one look.
struct HeaderIcon: View {
    static let glyphSize = Glyph.toolbar
    static let boxSide: CGFloat = 28
    /// The room between icons in a row of the headers (the sidebar's, the list's, the formatting bar's, the right sidebar's tabs).
    static let spacing: CGFloat = 2

    /// The rounded container behind an icon that is on or being pressed.
    static var highlight: some View { RoundedRectangle(radius: Radius.small).fill(Color.primary.opacity(Palette.Fill.strong)) }

    let systemImage: String
    /// Whether what the icon stands for is on (the caret is in bold text): shown on a light fill.
    var isOn = false
    /// A count over the icon's top right corner, none when it is zero (`CountBadge`).
    var badge = 0

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Self.glyphSize))
            .frame(width: Self.boxSide, height: Self.boxSide)
            .background { if isOn { Self.highlight } }
            .contentShape(Rectangle())
            .foregroundStyle(.primary)   // the same as the folder's name in the list header
            .overlay(alignment: .topTrailing) { CountBadge(count: badge).offset(x: 4, y: -2) }
    }
}

/// How every icon button of the headers answers a click: the rounded container shows while it is pressed.
struct HeaderIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background { if configuration.isPressed { HeaderIcon.highlight } }
    }
}

/// An icon of the window's headers that opens a menu.
struct HeaderIconMenu<Content: View>: View {
    let title: String
    let systemImage: String
    var isOn = false
    @ViewBuilder let content: Content

    var body: some View {
        Menu { content } label: { HeaderIcon(systemImage: systemImage, isOn: isOn) }
            .menuStyle(.button).buttonStyle(HeaderIconButtonStyle()).menuIndicator(.hidden).fixedSize()
            .help(title)
            .accessibilityLabel(title)
    }
}

/// An icon button of the window's headers (sidebar, search, new folder).
struct HeaderIconButton: View {
    let title: String
    let systemImage: String
    var help: String?
    /// Whether what the button stands for is on (the timeline is shown).
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { HeaderIcon(systemImage: systemImage, isOn: isOn) }
            .buttonStyle(HeaderIconButtonStyle())
            .help(help ?? title)
            .accessibilityLabel(title)
    }
}
