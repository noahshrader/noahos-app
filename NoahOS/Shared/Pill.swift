import SwiftUI

/// The app's pill: a box rounded as a card is (`Radius.panel`), in the system's tertiary fill, a shade lighter than a card's grey, so that it stands off whatever it sits on,
/// with the same room inside it on both platforms. The Tasks view's suggestions sit in one (an accordion: its heading alone while they are rolled up), and a button that opens
/// something is one (`PillButtonStyle`: Home's Open today's note).
enum Pill {
    /// The words of a pill (a button's, an accordion's heading): the system's default text size, a weight up from regular.
    static let font = Font.body.weight(.medium)
    #if os(iOS)
    static let fill = Color(uiColor: .tertiarySystemFill)
    #else
    static let fill = Color(nsColor: .tertiarySystemFill)
    #endif
    /// The room between the pill's edge and what is in it, at the sides and at the top and bottom.
    static let horizontalInset: CGFloat = 16
    static let verticalInset: CGFloat = 10
}

extension View {
    /// What the view holds, in a pill: the room inside it, and the pill behind.
    func pill() -> some View {
        padding(.horizontal, Pill.horizontalInset).padding(.vertical, Pill.verticalInset)
            .background(RoundedRectangle(radius: Radius.panel).fill(Pill.fill))
    }
}

/// A button drawn as a pill (`Pill`): its icon and its label (`PillLabelStyle`) in the pill's font (`Pill.font`), dimmed while pressed.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PillLabelStyle())
            .font(Pill.font)
            .pill()
            .contentShape(RoundedRectangle(radius: Radius.panel))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A pill's icon and words, the same in a button and a heading, wherever they are (a list on the phone would otherwise draw a label's icon its own size, in a column of its own).
struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon; configuration.title }
    }
}

/// The heading of a pill that opens and rolls up (an accordion: the Tasks view's suggestions), set as a pill button's label is (`PillButtonStyle`, Home's Open today's note): its
/// icon in the accent colour, its name in the pill's font, how many it holds in grey, and at the far right a chevron, right while it is rolled up and down while it is open.
/// It takes the pill's width; the room around it is the pill's (`pill()`, or, on the phone, where the pill is a list's card, the row's).
struct PillAccordionHeading: View {
    let title: String
    let systemImage: String
    let count: Int
    let isCollapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(Color.accentColor) }.labelStyle(PillLabelStyle())
                Text("\(count)").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                FoldChevron(isFolded: isCollapsed).foregroundStyle(.secondary)
            }
            .font(Pill.font)      // as a pill button's
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityHint(isCollapsed ? "Show" : "Hide")
        .accessibilityAddTraits(.isHeader)
    }
}
