import SwiftUI

/// How a host sets the sections of the Feed (each a heading over what it says) where it sets them its own way: a heading that rolls up over
/// an outlined card (`foldingCards`: the phone's Feed). Without one (the Mac's Feed) a page sets its sections itself, as headings in a flow.
struct PageSectionStyle {
    /// The room between a section's edge and what it holds, which what stands under the sections lines up with.
    let inset: CGFloat
    /// A section: its `title` (as a host reads it out), what stands `accessory` to it on the heading's line, its `content` and the `card` it is in.
    let section: (_ title: String, _ accessory: AnyView, _ content: AnyView, _ card: SectionCard.Look) -> AnyView
}

extension EnvironmentValues {
    @Entry var pageSectionStyle: PageSectionStyle?
}

extension PageSectionStyle {
    /// The sections as headings that roll up over outlined cards, in the phone's Feed: each section's heading (`header`, the phone's `FoldableHeader`) outside its card, with
    /// `insets` around it, and a chevron that rolls the card up or opens it. What is rolled up is the host's (`isFolded`, `toggle`, by section title), which the Feed keeps
    /// on the device (`CollapsedSections`).
    static func foldingCards<Header: View>(
        insets: EdgeInsets, isFolded: @escaping (String) -> Bool, toggle: @escaping (String) -> Void,
        @ViewBuilder header: @escaping (_ title: String, _ accessory: AnyView, _ isFolded: Bool, _ toggle: @escaping () -> Void) -> Header
    ) -> PageSectionStyle {
        PageSectionStyle(inset: SectionCard.inset) { title, accessory, content, card in
            AnyView(FoldingSection(title: title, insets: insets, isFolded: isFolded, toggle: toggle, header: header, accessory: accessory, content: content, card: card))
        }
    }
}

enum SectionCard {
    /// How a section's card is drawn: an outline and no fill, or the grey panel (a card inside a card).
    enum Look { case outlined, panel }
    /// A fill of the accent colour (the blue) faintly, on both platforms: `light` of it in the light appearance, and `dark` in the dark, where the same share is washed out against the near-black page.
    struct Tint: ShapeStyle {
        var light: Double
        var dark: Double
        func resolve(in environment: EnvironmentValues) -> Color { Color.accentColor.opacity(environment.colorScheme == .dark ? dark : light) }
    }
    /// The tint (the phone's Tasks' card of pinned notes): 10% of the accent, and 18% in the dark.
    static let tint = Tint(light: 0.10, dark: 0.18)
    /// The tint on the Noah Shrader theme's paper (`PaperCard`): stronger, since the paper's wash is over it and lifts it (the blue would be washed out at the tint's own share).
    static let paperTint = Color.accentColor.opacity(0.15)
    /// The grey panel: the system's own for a panel on a plain background, which Home's cards are drawn on. (The Mac has no such background; its faint fill is the nearest.)
    #if os(iOS)
    static let panel = Color(.secondarySystemBackground)
    #else
    static let panel = Color(nsColor: .quaternarySystemFill)
    #endif
    /// The colour of a card's outline, and of the rules inside a card (`Rule`), which are the same colour.
    static var outline: Color { Color(Palette.separator) }
    /// The room between the outline and what is inside it.
    static let inset: CGFloat = 16
    /// What a card of the Noah Shrader theme's paper (`PaperCard`) has more room inside than that, all round: the site's cards are roomier.
    static let paperExtraInset: CGFloat = 6
    /// The room above the heading of a section, from the end of the card before it: what a plain list (Tasks, the notes list) leaves between its sections,
    /// which the phone's pages of cards are made to leave too.
    static let gap: CGFloat = 24
    /// The room between the cards of Home's columns (`ColumnGrid`), across and down.
    static let cardGap: CGFloat = 12

    /// A rule across a card, between its heading and what it says, or between two things it says: a line as thick as the card's outline, in its colour.
    struct Rule: View {
        var body: some View { outline.frame(height: 1) }
    }
}

extension View {
    /// A section's body in its card, with room inside.
    func sectionCard(_ look: SectionCard.Look = .outlined) -> some View { modifier(SectionCardStyle(look: look)) }
}

/// A card, drawn as the look says: an outline, or the grey panel; and, in the Noah Shrader theme (`Typography.showsPaper`), square: the grey panel a card of the site's paper (`PaperCard`), the outlined card its outline without the corners.
private struct SectionCardStyle: ViewModifier {
    let look: SectionCard.Look
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let paper = typography.showsPaper(in: colorScheme)
        let card = content.padding(SectionCard.inset + (paper ? SectionCard.paperExtraInset : 0)).frame(maxWidth: .infinity, alignment: .leading)
        if paper {      // the site's cards are square: the outlined card too
            switch look {
            case .panel: card.background(PaperCard())
            case .outlined: card.overlay(Rectangle().strokeBorder(SectionCard.outline))
            }
        } else {
            plain(card, RoundedRectangle(radius: Radius.panel))
        }
    }

    @ViewBuilder private func plain(_ card: some View, _ shape: RoundedRectangle) -> some View {
        switch look {
        case .outlined: card.overlay(shape.strokeBorder(SectionCard.outline))
        case .panel: card.background(shape.fill(SectionCard.panel))
        }
    }
}

/// A section that rolls up: its heading, which is set apart from the section above by `insets`, over its card.
private struct FoldingSection<Header: View>: View {
    let title: String
    let insets: EdgeInsets
    let isFolded: (String) -> Bool
    let toggle: (String) -> Void
    let header: (String, AnyView, Bool, @escaping () -> Void) -> Header
    let accessory: AnyView
    let content: AnyView
    let card: SectionCard.Look

    var body: some View {
        let isCollapsed = isFolded(title)
        VStack(alignment: .leading, spacing: 0) {
            header(title, accessory, isCollapsed) { withAnimation { toggle(title) } }
                .padding(insets)
            if !isCollapsed { content.sectionCard(card) }
        }
    }
}
