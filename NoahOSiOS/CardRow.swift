import SwiftUI

extension View {
    /// A row of a list section that is drawn as one card, as Apple Notes draws its groups (the planner's year section: the development plan, Progress and the
    /// day's note), where `isCard`, and as it is otherwise. The rows share a panel (the system's own grey for a panel on a plain background, `secondarySystemBackground`,
    /// rounded at `SectionCard.cornerRadius`, as the cards of the Progress page are), with its rule between the rows and none above its first or under its last.
    /// `index` is the row's place in the section of `count` rows.
    @ViewBuilder func cardRow(_ index: Int, of count: Int, when isCard: Bool) -> some View {
        if isCard {
            let radius = SectionCard.cornerRadius
            let top = index == 0 ? radius : 0, bottom = index == count - 1 ? radius : 0
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
            alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }      // the rule stops where the content does, not at the card's edge
                .padding(.horizontal, SectionCard.inset)      // from the card's edge to the row's content
                .listRowBackground(shape.fill(Color(.secondarySystemBackground)).padding(.horizontal, SectionCard.inset))      // the card stands in from the list's edges as far as its headings do
                .listRowSeparator(.hidden, edges: index == 0 ? .top : [])
                .listRowSeparator(.hidden, edges: index == count - 1 ? .bottom : [])
        } else {
            self
        }
    }
}
