import SwiftUI

/// The room around the parts of a `FoldableHeader`.
private enum Metrics {
    /// Between its title and its date, and between the title or date and the line.
    static let gap: CGFloat = 12
    /// The width of the chevron's touch area, and of the chevron itself, which the line stops short of by a `gap`.
    static let chevronArea: CGFloat = 44
    static let chevronSize: CGFloat = 14
    static let chevronWidth = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: chevronSize, weight: .semibold))?.size.width ?? chevronSize
}

/// The heading of a section of a phone list or page: the sidebar's own heading style, flush with the title above, and at the far right a chevron
/// that rolls the section up or opens it. Tapping the heading itself does `tap`. A list sets the room around it itself, as the system does; a
/// page sets it with `EdgeInsets.sectionHeading`, which is the same room.
struct FoldableHeader<Label: View>: View {
    /// What the heading is called, for what is read out.
    let name: String
    let isCollapsed: Bool
    /// Whether there is anything under the heading to roll up (a day with nothing in it has not).
    var canFold = true
    /// A line across the room between the heading and the chevron (or the edge), centred on the heading's text, a heading's own width from each.
    var hasRule = false
    var hint = ""
    let tap: () -> Void
    let fold: () -> Void
    @ViewBuilder let label: Label
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: tap) {
                HStack(alignment: .center, spacing: Metrics.gap) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) { label }.layoutPriority(1)
                    if hasRule {
                        Rectangle().fill(.separator).frame(height: 1 / displayScale)
                            .padding(.trailing, canFold ? Metrics.gap + Metrics.chevronWidth - Metrics.chevronArea : 0)      // on into the chevron's touch area, which is wider than the chevron
                    } else {
                        Spacer(minLength: 8)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(hint)
            if canFold {
                Button(action: fold) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: Metrics.chevronSize, weight: .semibold))     // the size of the sidebar's own chevron (UIKit's outline disclosure)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                        .offset(x: isCollapsed ? 1 : 0)       // where the sidebar's own chevron rests when it points right
                        .frame(width: Metrics.chevronArea, alignment: .trailing)
                        .frame(maxHeight: .infinity)      // as tall as the heading, never taller: the row is the heading's own height
                        .padding(.trailing, -1)       // measured against the sidebar's own: the same size, weight, colour and distance from the edge
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Show \(name)" : "Hide \(name)")
            }
        }
        .textCase(nil)
        .listRowSeparator(.hidden)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Sections of a page

extension PageSectionStyle {
    /// The sections as the phone's lists have theirs: the heading of a list (`FoldableHeader`), rolled up or open, over a card with an outline and no fill.
    static func foldableCards(isFolded: @escaping (String) -> Bool, toggle: @escaping (String) -> Void) -> PageSectionStyle {
        foldingCards(insets: .sectionHeading, isFolded: isFolded, toggle: toggle) { title, accessory, isFolded, toggle in
            FoldableHeader(name: title, isCollapsed: isFolded, tap: toggle, fold: toggle) {
                Text(title).font(.sidebarHeading)
                accessory
            }
        }
    }

    /// The sections as cards with their headings inside them, at the top left, set as `cardHeading` sets them, with a rule under them, and no chevron: nothing rolls up. The cards are `SectionCard.cardGap` apart.
    static let headedCards = PageSectionStyle(inset: SectionCard.inset, sectionGap: SectionCard.cardGap) { title, accessory, content, card in
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).cardHeading().accessibilityAddTraits(.isHeader)
                    accessory
                }
                if card != .plain { SectionCard.Rule() }      // a rule between the heading and what the card says (a section with no card of its own, the areas', has its heading above its cards)
                content
            }
            .sectionCard(card)
        )
    }

    /// The Feed's: what is rolled up is kept on the device by page (`CollapsedSections`), `page` being the topic.
    static func outlinedCards(page: String, collapsed: Binding<CollapsedSections>) -> PageSectionStyle {
        foldableCards(isFolded: { collapsed.wrappedValue.isCollapsed(key: CollapsedSections.key(page: page, heading: $0)) },
                      toggle: { collapsed.wrappedValue.toggle(key: CollapsedSections.key(page: page, heading: $0)) })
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
