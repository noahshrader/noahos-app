import SwiftUI

extension View {
    /// A row of a list of the phone: its rule is a card's outline (`Palette.Line.border`), so that a rule and an outline are one line in both appearances (a list's rules are the system's, and too
    /// light on the light page), and the last row of a section has no rule under it, as the sections of every list have none: the section ends there.
    func ruledRow(endsSection isLast: Bool) -> some View {
        listRowSeparatorTint(Color(Palette.Line.border)).listRowSeparator(.hidden, edges: isLast ? .bottom : [])
    }

    /// A row of a list section that is drawn as one card, as Apple Notes draws its groups (the pinned notes), where `isCard`, and as it is otherwise. The rows share a panel (`SectionCard.panel`,
    /// rounded at `Radius.panel`, as Home's cards are), with its rule between the rows and none above its first or under its last.
    /// `index` is the row's place in the section of `count` rows.
    func cardRow(_ index: Int, of count: Int, when isCard: Bool) -> some View { modifier(PanelCardRow(index: index, count: count, isCard: isCard)) }

    /// `cardRow` in the accent's tint (`SectionCard.tint`): as the grey panel's, a card of the theme's paper (with the tint on it) in the Noah Shrader theme.
    func cardRow(_ index: Int, of count: Int, when isCard: Bool, tint: SectionCard.Tint) -> some View { modifier(PanelCardRow(index: index, count: count, isCard: isCard, tint: tint)) }

    /// `cardRow` in `fill`: the grey panel, or a tint.
    @ViewBuilder func cardRow<Fill: ShapeStyle>(_ index: Int, of count: Int, when isCard: Bool, fill: Fill) -> some View {
        if isCard {
            let radius = Radius.panel
            let top = index == 0 ? radius : 0, bottom = index == count - 1 ? radius : 0
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
            alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }      // the rule stops where the content does, not at the card's edge
                .padding(.horizontal, SectionCard.inset)      // from the card's edge to the row's content
                .listRowBackground(shape.fill(fill).padding(.horizontal, SectionCard.inset))      // the card stands in from the list's edges as far as its headings do
                .listRowSeparator(.hidden, edges: index == 0 ? .top : [])
                .ruledRow(endsSection: index == count - 1)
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

/// A row of a card in the grey panel (`cardRow`): the panel's grey, and, in the Noah Shrader theme (`Typography.showsPaper`), the paper card of Home's cards (`PaperCard`), square, which the
/// rows make up between them.
private struct PanelCardRow: ViewModifier {
    let index: Int
    let count: Int
    let isCard: Bool
    var tint: SectionCard.Tint?
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.self) private var environment

    @ViewBuilder func body(content: Content) -> some View {
        if isCard, typography.showsPaper(in: colorScheme) {
            content
                .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
                .padding(.horizontal, SectionCard.inset + SectionCard.paperExtraInset)
                .padding(.top, index == 0 ? SectionCard.paperExtraInset : 0)      // the paper card's roomier inside, at its top and bottom as at its sides
                .padding(.bottom, index == count - 1 ? SectionCard.paperExtraInset : 0)
                .listRowBackground(PaperCard(isTop: index == 0, isBottom: index == count - 1, tint: tint == nil ? nil : SectionCard.paperTint.resolve(in: environment)).padding(.horizontal, SectionCard.inset))
                .listRowSeparator(.hidden, edges: index == 0 ? .top : [])
                .ruledRow(endsSection: index == count - 1)
        } else {
            if let tint { content.cardRow(index, of: count, when: isCard, fill: tint) } else { content.cardRow(index, of: count, when: isCard, fill: SectionCard.panel) }
        }
    }
}
