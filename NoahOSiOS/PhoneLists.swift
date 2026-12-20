import SwiftUI

/// The heading of a section of a phone list: the sidebar's own heading style, flush with the title above, and at the far right a chevron
/// that rolls the section up or opens it. Tapping the heading itself does `tap`.
struct FoldableHeader<Label: View>: View {
    /// Where a heading stands, which says who sets the room around it.
    enum Setting {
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
    var setting = Setting.plainList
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
