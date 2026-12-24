import SwiftUI

/// How a host sets the sections of Goals and of the Feed (each a heading over what it says) where it sets them its own way: a heading that rolls up over
/// an outlined card (`foldingCards`: the Mac's Progress, and the phone's Feed), or, on the phone's Progress sheets, a card with its heading inside it (`headedCards`). Without one (the Mac's Feed) a page sets its sections itself, as
/// headings in a flow.
struct PageSectionStyle {
    /// The room between a section's edge and what it holds, which what stands under the sections lines up with.
    let inset: CGFloat
    /// The room above a section but the first, where its own sections have none (a style that draws its sections' headings inside their cards); none where the headings
    /// carry the room above them.
    var sectionGap: CGFloat = 0
    /// A section: its `title` (as a host reads it out), what stands `accessory` to it on the heading's line, its `content` and the `card` it is in.
    let section: (_ title: String, _ accessory: AnyView, _ content: AnyView, _ card: SectionCard.Look) -> AnyView
}

extension EnvironmentValues {
    @Entry var pageSectionStyle: PageSectionStyle?
}

extension PageSectionStyle {
    /// The sections as headings that roll up over outlined cards, on the Mac and in the phone's Feed: each section's heading (`header`, which a platform sets in its own
    /// style: the phone's `FoldableHeader`, the Mac's `ProgressSectionHeader`) outside its card, with `insets` around it, and a chevron that rolls the card up or
    /// opens it. What is rolled up is the host's (`isFolded`, `toggle`, by section title), which Progress (the Mac's) keeps in the vault so that every device agrees
    /// (`VaultState.toggleProgressSection`) and the Feed on the device (`CollapsedSections`).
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
    /// How a section's card is drawn: an outline and no fill, or a panel tinted with the accent colour, or the grey panel (a card inside a card).
    enum Look { case outlined, tinted, panel }
    /// The tinted panel's fill: the accent colour (the blue) faintly, on both platforms: 10% of it in the light appearance, and 18% in the
    /// dark, where the same 10% is washed out against the near-black page.
    struct Tint: ShapeStyle {
        func resolve(in environment: EnvironmentValues) -> Color { Color.accentColor.opacity(environment.colorScheme == .dark ? 0.18 : 0.10) }
    }
    static let tint = Tint()
    /// The grey panel: the system's own for a panel on a plain background, which the planner's year section and its cards, and the areas'
    /// cards, are drawn on. (The Mac has no such background; its faint fill is the nearest.)
    #if os(iOS)
    static let panel = Color(.secondarySystemBackground)
    #else
    static let panel = Color(nsColor: .quaternarySystemFill)
    #endif
    /// The colour of a card's outline, and of the rules inside a card (`Rule`), which are the same colour.
    static var outline: Color { Color(Palette.separator) }
    static let cornerRadius: CGFloat = 20
    /// The room between the outline and what is inside it.
    static let inset: CGFloat = 16
    /// The room above the heading of a section, from the end of the card before it: what a plain list (Tasks, the notes list) leaves between its sections,
    /// which the phone's pages of cards are made to leave too, and the Mac's Progress.
    static let gap: CGFloat = 24
    /// A row of cards to swipe through (the phone's): the room the next card shows in at the right of the one in view, and between the cards.
    static let peek: CGFloat = 36, cardGap: CGFloat = 12

    /// A rule across a card, between its heading and what it says, or between two things it says: a line as thick as the card's outline, in its colour.
    struct Rule: View {
        var body: some View { outline.frame(height: 1) }
    }
}

extension View {
    /// A section's body in its card, with room inside.
    @ViewBuilder func sectionCard(_ look: SectionCard.Look = .outlined) -> some View {
        let shape = RoundedRectangle(cornerRadius: SectionCard.cornerRadius, style: .continuous)
        let card = padding(SectionCard.inset).frame(maxWidth: .infinity, alignment: .leading)
        switch look {
        case .outlined: card.overlay(shape.strokeBorder(SectionCard.outline))
        case .tinted: card.background(shape.fill(SectionCard.tint))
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
