import SwiftUI

/// What the phone's lists (Tasks, the notes of a folder) set their rows on: the grey of a card, on the page's own background (the
/// notes' background), where the grouped list's own is white on grey.
private enum PhoneCards {
    static let fill = Color(uiColor: .secondarySystemBackground)
    /// The card of the row that is open beside the list (an iPad), as a list marks its selection.
    static let marked = Color(uiColor: .systemFill)
}

extension View {
    /// A list of cards: the page's own background behind them (`cardRow` sets the rows).
    func cardList() -> some View {
        scrollContentBackground(.hidden).background(Color(uiColor: .systemBackground))
    }

    /// A row of a `cardList`, set on a card; `isMarked` for the row that is open beside the list.
    func cardRow(isMarked: Bool = false) -> some View {
        listRowBackground(isMarked ? PhoneCards.marked : PhoneCards.fill)
    }
}

/// The heading of a section of a phone list: the sidebar's own heading style, flush with the title above, and at the far right a chevron
/// that rolls the section up or opens it. Tapping the heading itself does `tap`. In a list the list sets its room (`listRowInsets`); `inList:
/// false` is the heading in a page of its own, which sets that room itself.
struct FoldableHeader<Label: View>: View {
    /// What the heading is called, for what is read out.
    let name: String
    let isCollapsed: Bool
    /// Whether there is anything under the heading to roll up (a day with nothing in it has not).
    var canFold = true
    var inList = true
    var hint = ""
    let tap: () -> Void
    let fold: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: tap) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    label
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(hint)
            if canFold {
                Button(action: fold) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))     // the size of the sidebar's own chevron (UIKit's outline disclosure)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .offset(x: isCollapsed ? 1 : 0)       // where the sidebar's own chevron rests when it points right
                        .frame(width: 44, alignment: .trailing)
                        .frame(maxHeight: .infinity)      // as tall as the heading, never taller: the row is the heading's own height
                        .padding(.trailing, -1)       // measured against the sidebar's own: the same size, weight, colour and distance from the edge
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Show \(name)" : "Hide \(name)")
            }
        }
        .textCase(nil)
        .listRowInsets(.sidebarHeading)
        .padding(inList ? EdgeInsets() : .sidebarHeading)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Sections of a page

extension PageSectionStyle {
    /// The sections of Goals and of the Feed as the phone's lists have theirs: the heading of a list (`FoldableHeader`), rolled up or open, over
    /// a card with an outline and no fill. `page` is what the page's sections are remembered under (`CollapsedSections`).
    static func outlinedCards(page: String, collapsed: Binding<CollapsedSections>) -> PageSectionStyle {
        PageSectionStyle(inset: OutlinedSection.inset) { title, accessory, content in
            AnyView(OutlinedSection(title: title, key: CollapsedSections.key(page: page, heading: title), collapsed: collapsed, accessory: accessory, content: content))
        }
    }
}

private struct OutlinedSection: View {
    /// The room between the outline and what is inside it.
    static let inset: CGFloat = 16

    let title: String
    let key: String
    @Binding var collapsed: CollapsedSections
    let accessory: AnyView
    let content: AnyView

    private var isCollapsed: Bool { collapsed.isCollapsed(key: key) }
    private func toggle() { withAnimation { collapsed.toggle(key: key) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            FoldableHeader(name: title, isCollapsed: isCollapsed, inList: false, tap: toggle, fold: toggle) {
                Text(title).font(.sidebarHeading)
                accessory
            }
            if !isCollapsed {
                content
                    .padding(Self.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color(uiColor: .separator)))
            }
        }
    }
}
