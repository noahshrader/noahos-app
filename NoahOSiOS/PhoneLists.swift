import SwiftUI

/// What the Tasks list sets its rows on: cards with an outline and no fill, as the sections of Goals and the Feed are (`OutlinedSection`).
private enum PhoneCards {
    /// The room between the screen's edge and a card's outline, the page's own margin; and between the outline and what is inside it.
    static let margin: CGFloat = 16
    static let inset: CGFloat = 16
    static let cornerRadius: CGFloat = 20
    /// The room above and below a line of text in a row, a little less than the system's own row has (UIKit's margins make a line of
    /// text 51pt tall; these make it 45).
    static let rowPadding: CGFloat = 12
}

/// Where a row stands in its card. A list's rows are separate cells, so each draws its own part of the card's outline.
enum CardPosition {
    case only, first, middle, last

    init(index: Int, of count: Int) {
        switch (index == 0, index == count - 1) {
        case (true, true): self = .only
        case (true, false): self = .first
        case (false, true): self = .last
        case (false, false): self = .middle
        }
    }

    fileprivate var hasTop: Bool { self == .only || self == .first }
    fileprivate var hasBottom: Bool { self == .only || self == .last }
}

/// A row's part of its card: the outline's sides, and its top, its bottom or its corners where the card starts and ends, and a line
/// between it and the row below. The outline is the card's whole rounded rectangle, run on past the row where the card goes on, and cut off
/// at the row's edge, so that the corners are those of `OutlinedSection`'s and the rows join.
private struct CardSegment: View {
    let position: CardPosition

    var body: some View {
        Canvas { context, size in
            let line = Color(uiColor: .separator)
            let reach = PhoneCards.cornerRadius * 2
            let top = position.hasTop ? 0.5 : -reach, bottom = position.hasBottom ? size.height - 0.5 : size.height + reach
            let card = CGRect(x: PhoneCards.margin + 0.5, y: top, width: size.width - 2 * PhoneCards.margin - 1, height: bottom - top)
            context.stroke(RoundedRectangle(cornerRadius: PhoneCards.cornerRadius, style: .continuous).path(in: card), with: .color(line), lineWidth: 1)
            if !position.hasBottom {
                var divider = Path()
                divider.move(to: CGPoint(x: PhoneCards.margin + PhoneCards.inset, y: size.height - 0.5))
                divider.addLine(to: CGPoint(x: size.width - PhoneCards.margin - PhoneCards.inset, y: size.height - 0.5))
                context.stroke(divider, with: .color(line), lineWidth: 1)
            }
        }
    }
}

extension View {
    /// A list of cards (`cardRow` sets the rows): the page's own background behind them, and no lines but the cards'.
    func cardList() -> some View {
        listStyle(.plain).scrollContentBackground(.hidden).background(Color(uiColor: .systemBackground))
            .environment(\.defaultMinListRowHeight, 44)      // the classic row height; the card rows' own is a little taller
    }

    /// A row of a `cardList`, at `position` in its card.
    func cardRow(_ position: CardPosition = .only) -> some View {
        listRowInsets(EdgeInsets(top: PhoneCards.rowPadding, leading: PhoneCards.margin + PhoneCards.inset,
                                 bottom: PhoneCards.rowPadding, trailing: PhoneCards.margin + PhoneCards.inset))
            .listRowBackground(CardSegment(position: position))
            .listRowSeparator(.hidden)
    }
}

/// The heading of a section of a phone list: the sidebar's own heading style, flush with the title above, and at the far right a chevron
/// that rolls the section up or opens it. Tapping the heading itself does `tap`.
struct FoldableHeader<Label: View>: View {
    /// Where a heading stands, which says who sets the room around it.
    enum Setting {
        /// A list of cards (`cardList`): the room of the sidebar's own headings, over the card's outline.
        case cardList
        /// A plain list, which sets the room around its headings itself, as the system does.
        case plainList
        /// A page of its own, with no list: the heading sets its room itself.
        case page
    }

    /// What the heading is called, for what is read out.
    let name: String
    let isCollapsed: Bool
    /// Whether there is anything under the heading to roll up (a day with nothing in it has not).
    var canFold = true
    var setting = Setting.cardList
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
        .listRowInsets(setting == .cardList ? .sidebarHeading(inset: PhoneCards.margin) : nil)
        .listRowSeparator(.hidden)
        .padding(setting == .page ? .sidebarHeading : EdgeInsets())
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
            FoldableHeader(name: title, isCollapsed: isCollapsed, setting: .page, tap: toggle, fold: toggle) {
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

extension View {
    /// The question that comes before a folder is made: its name, asked when `parent` (the folder it goes in, "" for the vault) is set.
    func newFolderAlert(in parent: Binding<String?>) -> some View { modifier(NewFolderAlert(parent: parent)) }
}

extension View {
    /// The question that comes before a folder is renamed: its name, asked when `folder` (its path) is set, with the name it has.
    func renameFolderAlert(of folder: Binding<String?>) -> some View { modifier(RenameFolderAlert(folder: folder)) }
}

private struct RenameFolderAlert: ViewModifier {
    @Environment(PhoneVault.self) private var vault
    @Binding var folder: String?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: folder) { _, folder in name = folder.map(FolderPath.name(of:)) ?? "" }
            .alert("Rename Folder", isPresented: Binding(get: { folder != nil }, set: { if !$0 { folder = nil } }), presenting: folder) { folder in
                TextField("Name", text: $name)
                Button("Rename") { vault.renameFolder(folder, to: name) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Links to its notes in other notes are updated to match.")
            }
    }
}

private struct NewFolderAlert: ViewModifier {
    @Environment(PhoneVault.self) private var vault
    @Binding var parent: String?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: parent) { name = "" }
            .alert("New Folder", isPresented: Binding(get: { parent != nil }, set: { if !$0 { parent = nil } }), presenting: parent) { parent in
                TextField("Name", text: $name)
                Button("Create") { vault.newFolder(named: name, inFolder: parent) }
                Button("Cancel", role: .cancel) {}
            } message: { parent in
                Text(parent.isEmpty ? "In the vault." : "In “\(FolderPath.name(of: parent))”.")
            }
    }
}
