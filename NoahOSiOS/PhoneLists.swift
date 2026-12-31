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

extension EnvironmentValues {
    /// Where a list's headings stick: its top inset (the bars, and any room kept over the rows), in the list's own frame (`View.fadesHeadingsUnderBar`); nil where the list does not say, and its headings are drawn as they are.
    @Entry var headingPinTop: CGFloat?
}

extension View {
    /// Has the headings of this list go under the bars over it (the navigation bar, the planner's days) as the next heading pushes one up out of the list: a heading that sticks is the list's own,
    /// which the system draws over its bars and their blur, so it would cross them whole and crisp; here it is faded and blurred as it passes the place it sticks at, so it goes under them.
    /// Applied to the list itself: the place is the list's top inset, where the system sticks them, read from its scroll geometry (it changes only as a large title folds).
    func fadesHeadingsUnderBar() -> some View {
        modifier(HeadingPinReader())
    }
}

private struct HeadingPinReader: ViewModifier {
    @State private var pinTop: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.headingPinTop, pinTop)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { pinTop = $1 }
    }
}

/// Fades and blurs a heading as it is pushed above `pinTop`, the more the further, until it is gone when it is wholly above. A heading resting at or below it is untouched.
private struct GoesUnderBar: ViewModifier {
    @Environment(\.headingPinTop) private var pinTop
    @State private var covered: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .opacity(1 - covered)
            .blur(radius: covered * 6)
            .onGeometryChange(for: CGFloat.self) { proxy in
                guard let pinTop else { return 0 }
                let frame = proxy.frame(in: .scrollView)      // in the list's frame, where its top inset is measured
                return frame.height > 0 ? min(max((pinTop - frame.minY) / frame.height, 0), 1) : 0
            } action: { covered = $0 }
    }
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
    /// A dotted line (`HeadingRule`) across the room between the heading and the chevron (or the edge), centred on the heading's text, a heading's own width from each.
    var hasRule = false
    var hint = ""
    let tap: () -> Void
    let fold: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        row.modifier(GoesUnderBar())
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 0) {
            Button(action: tap) {
                HStack(alignment: .center, spacing: Metrics.gap) {
                    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) { label }.layoutPriority(1)
                    if hasRule {
                        HeadingRule()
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
                    FoldChevron(isFolded: isCollapsed, size: Metrics.chevronSize)     // the size of the sidebar's own chevron (UIKit's outline disclosure)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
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
                Text(title).sidebarHeadingFont()
                accessory
            }
        }
    }

    /// The Feed's: what is rolled up is kept on the device by page (`CollapsedSections`), `page` being the topic.
    static func outlinedCards(page: String, collapsed: Binding<CollapsedSections>) -> PageSectionStyle {
        foldableCards(isFolded: { collapsed.wrappedValue.isCollapsed(key: CollapsedSections.key(page: page, heading: $0)) },
                      toggle: { collapsed.wrappedValue.toggle(key: CollapsedSections.key(page: page, heading: $0)) })
    }
}

extension View {
    /// The question that comes before a folder is made: its name, asked when `parent` (the folder it goes in, "" for the workspace) is set.
    func newFolderAlert(in parent: Binding<String?>) -> some View { modifier(NewFolderAlert(parent: parent)) }
}

extension View {
    /// The question that comes before a folder is renamed: its name, asked when `folder` (its path) is set, with the name it has.
    func renameFolderAlert(of folder: Binding<String?>) -> some View { modifier(RenameFolderAlert(folder: folder)) }
}

private struct RenameFolderAlert: ViewModifier {
    @Environment(PhoneWorkspace.self) private var workspace
    @Binding var folder: String?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: folder) { _, folder in name = folder.map(FolderPath.name(of:)) ?? "" }
            .alert("Rename Folder", isPresented: .isPresent($folder), presenting: folder) { folder in
                TextField("Name", text: $name)
                Button("Rename") { workspace.renameFolder(folder, to: name) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Links to its notes in other notes are updated to match.")
            }
    }
}

private struct NewFolderAlert: ViewModifier {
    @Environment(PhoneWorkspace.self) private var workspace
    @Binding var parent: String?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: parent) { name = "" }
            .alert("New Folder", isPresented: .isPresent($parent), presenting: parent) { parent in
                TextField("Name", text: $name)
                Button("Create") { workspace.newFolder(named: name, inFolder: parent) }
                Button("Cancel", role: .cancel) {}
            } message: { parent in
                Text(parent.isEmpty ? "In the workspace" : "In “\(FolderPath.name(of: parent))”")
            }
    }
}
