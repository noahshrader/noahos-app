import SwiftUI

/// How a host sets the sections of Goals and of the Feed (each a heading over what it says) where it sets them its own way: a heading that rolls up over
/// an outlined card (`foldingCards`: Progress on both platforms, and the phone's Feed). Without one (the Mac's Feed) a page sets its sections itself, as
/// headings in a flow.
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
    /// The sections as headings that roll up over outlined cards, on both platforms: each section's heading (`header`, which a platform sets in its own
    /// style: the phone's `FoldableHeader`, the Mac's `ProgressSectionHeader`) outside its card, with `insets` around it, and a chevron that rolls the card up or
    /// opens it. What is rolled up is the host's (`isFolded`, `toggle`, by section title), which Progress keeps in the vault so that every device agrees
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
    /// How a section's card is drawn: an outline and no fill, or a faint panel (a tint of the text's own
    /// colour, so it is the lightest grey in light mode and the dark mode's equivalent, on both platforms), or none, for a section whose body is made
    /// of cards of its own.
    enum Look { case outlined, filled, plain }
    static let fill = Color.primary.opacity(0.05)
    static let cornerRadius: CGFloat = 20
    /// The room between the outline and what is inside it.
    static let inset: CGFloat = 16
    /// The room above the heading of a section, from the end of the card before it: what a plain list (Tasks, the notes list) leaves between its sections,
    /// which the phone's pages of cards are made to leave too, and the Mac's Progress.
    static let gap: CGFloat = 32
}

extension View {
    /// A section's body in its card, with room inside.
    @ViewBuilder func sectionCard(_ look: SectionCard.Look = .outlined) -> some View {
        let shape = RoundedRectangle(cornerRadius: SectionCard.cornerRadius, style: .continuous)
        let card = padding(SectionCard.inset).frame(maxWidth: .infinity, alignment: .leading)
        switch look {
        case .plain: self
        case .outlined: card.overlay(shape.strokeBorder(Color(Palette.separator)))
        case .filled: card.background(shape.fill(SectionCard.fill))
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
