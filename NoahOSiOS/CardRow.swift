import SwiftUI

extension View {
    /// The heading of a card, at its top left: the same size on every card (subheadline, semibold, the size the Planner's cards say things in and under the body's, which the
    /// Progress sheets' cards do), in the standard text colour.
    func cardHeading() -> some View { font(.subheadline.weight(.semibold)) }
}

extension View {
    /// The content in a card of `fill` (`SectionCard.panel` or `SectionCard.tint`), with room inside, as wide as it is given.
    func cardPanel<Fill: ShapeStyle>(_ fill: Fill) -> some View {
        padding(SectionCard.inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: SectionCard.cornerRadius, style: .continuous).fill(fill))
    }

    /// The last row of a section has no rule under it, as the sections of every list have none: the section ends there.
    func endsSection(_ isLast: Bool) -> some View { listRowSeparator(.hidden, edges: isLast ? .bottom : []) }

    /// A row of a list section that is drawn as one card, as Apple Notes draws its groups (the planner's year section: the development plan, Progress and the
    /// day's note), where `isCard`, and as it is otherwise. The rows share a panel (`SectionCard.panel`,
    /// rounded at `SectionCard.cornerRadius`, as the cards of the Progress page are), with its rule between the rows and none above its first or under its last.
    /// `index` is the row's place in the section of `count` rows.
    func cardRow(_ index: Int, of count: Int, when isCard: Bool) -> some View { cardRow(index, of: count, when: isCard, fill: SectionCard.panel) }

    /// `cardRow` in `fill`: the grey panel, or the accent's tint (`SectionCard.tint`, the Week's Focus card's).
    @ViewBuilder func cardRow<Fill: ShapeStyle>(_ index: Int, of count: Int, when isCard: Bool, fill: Fill) -> some View {
        if isCard {
            let radius = SectionCard.cornerRadius
            let top = index == 0 ? radius : 0, bottom = index == count - 1 ? radius : 0
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
            alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }      // the rule stops where the content does, not at the card's edge
                .padding(.horizontal, SectionCard.inset)      // from the card's edge to the row's content
                .listRowBackground(shape.fill(fill).padding(.horizontal, SectionCard.inset))      // the card stands in from the list's edges as far as its headings do
                .listRowSeparator(.hidden, edges: index == 0 ? .top : [])
                .endsSection(index == count - 1)
        } else {
            self
        }
    }
}

extension Binding where Value == String? {
    /// The selection of a list whose rows open something when chosen (a note), and stay unchosen: a chosen row hides the rules above and below it.
    static func opening(_ open: @escaping (String) -> Void) -> Binding<String?> {
        Binding(get: { nil }, set: { if let id = $0 { open(id) } })
    }
}
