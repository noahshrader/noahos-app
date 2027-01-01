import SwiftUI
import UIKit

/// The notes of a place (the one the Notes tab's sidebar shows, or a folder opened from its list), in its sort order with the pinned notes first; in the planner, under its days (`PlannerDays`).
struct NoteListScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    let place: SidebarItem?
    /// The place's notes in their groups (`PhoneWorkspace.noteGroups`, `groups(for:)`).
    let groups: [NoteGroup]
    /// The folders in the place, listed under its notes (`ChildFolderSection`) unless the person has hidden them in it, and what opens one; none
    /// where the sidebar lists them (a tag, All Notes).
    var childFolders: [FolderNode] = []
    var openFolder: (_ folder: String) -> Void = { _ in }
    /// The note open from the list.
    @Binding var selection: String?
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    @State private var folderToRename: String?
    @State private var folderToDelete: String?
    @State private var noteToDelete: NoteRecord?
    /// The day without a note that was chosen: the question whether to make it is up.
    @State private var dayToMake: CalendarDay?
    /// The planner's days' height, which the list leaves above its notes for them (`plannerDays`).
    @State private var daysHeight: CGFloat = 0
    /// Where the top of the list's content is, in the list's frame (its offset and insets, `ScrollGeometry`), which the planner's days follow. Not read here: it changes with every
    /// frame of a scroll, and the list is not drawn again for it (`ScrollTop`).
    @State private var contentTop = ScrollTop()

    var body: some View {
        // Choosing a row opens its note (`selection`, which the split view shows), and leaves no row chosen, as in Search: a chosen row hides the rules above and
        // below it, and the note's row stayed chosen while coming back from it, until the split view let go of the note, when the rules came back with a jump.
        // Nothing can be chosen but a note's row (`rows(of:)` says so): every other row, the folders now, and any added later, is not, by the
        // one `selectionDisabled` over all of them. A tap on a row that could be chosen would take the phone to the note screen with no note open.
        List(selection: .opening { selection = $0 }) {
            Group {
                ForEach(shownGroups) { group in
                    if group.title.isEmpty {      // a list with no sections
                        Section { rows(of: group) }
                    } else {
                        Section {
                            if !isCollapsed(group) { rows(of: group) }
                        } header: {
                            FoldableHeader(name: group.title, isCollapsed: isCollapsed(group), tap: { toggle(group) }, fold: { toggle(group) }) {
                                Text(group.title).sidebarHeadingFont().foregroundStyle(Color.primary)
                            }
                        }
                    }
                }
                if showsFolders { foldersSection }      // every folder's list has its folders after its notes
            }
            .selectionDisabled()
        }
        .listStyle(.plain)
        .paperPage()
        .contentMargins(.bottom, PhoneLayout.sectionGap, for: .scrollContent)      // the last row does not butt up against the tab bar
        .safeAreaPadding(.top, isInPlanner ? daysHeight : 0)      // the room the planner's days are in, above the notes, which the headings stick under
        .contentMargins(.top, isInPlanner ? HeadingRowRoom.afterSection : 0, for: .scrollContent)      // and under the days, the room between one section and the next, which scrolls away
        .onScrollGeometryChange(for: ScrollTop.Reading.self) { .init(offset: $0.contentOffset.y, inset: $0.contentInsets.top) } action: { contentTop.update($1) }
        .overlay(alignment: .top) { if isInPlanner { plannerDays } }      // in the list's frame (`ScrollTop` is), not under its safe area
        .fadesHeadingsUnderBar()      // a heading pushed up past where headings stick goes under the days and the bar, not over them
        #if DEBUG
        .devListScroll()
        #endif
        .listSectionSpacing(.custom(HeadingRowRoom.afterSection))      // the room above a heading that every list and page of the phone leaves (`PhoneLayout.sectionGap`)
        .navigationTitle((place ?? .allNotes).title)
        .confirmingNoteDeletion(of: $noteToDelete, in: workspace)
        .confirmingDailyNote(for: $dayToMake, in: workspace)
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {      // the same choices, in the same order, as the Mac's list header (the New menu is beside it)
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                        NoteSortPickers(sort: Binding(get: { workspace.sort(for: place) }, set: { workspace.setSort($0, for: place) }))
                    }
                    if !childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: isHidingFolders), systemImage: ChildFolders.toggleSymbol(hidden: isHidingFolders)) { workspace.hiddenChildFolders.toggle(key: foldersKey) }
                    }
                }
                .barIcon()
            }
            if workspace.state.inbox.allowsAdding(to: folder) {      // nothing is added in the inbox
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("New", systemImage: "plus") {
                        Button("New Note", systemImage: "square.and.pencil") { workspace.newNote(inFolder: folder) }
                        Button("New Folder…", systemImage: "folder.badge.plus") { newFolderParent = folder }
                    }
                    .barIcon()
                }
            }
        }
        #if DEBUG
        .opensDebugNewNote { workspace.newNote(inFolder: folder) }
        #endif
        .newFolderAlert(in: $newFolderParent)
        .renameFolderAlert(of: $folderToRename)
        .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { workspace.trashFolder($0) }
        .overlay {
            if groups.isEmpty && !showsFolders && !workspace.isIndexing { NoNotesView() }
        }
    }

    private var foldersSection: some View {
        ChildFolderSection(childFolders: childFolders, open: openFolder, isCollapsed: isCollapsed(key: foldersKey), toggle: { toggle(key: foldersKey) }, newFolderParent: $newFolderParent, folderToRename: $folderToRename, folderToDelete: $folderToDelete)
    }

    private var isInPlanner: Bool { workspace.state.isInPlanner(place) }

    /// The planner's days, over the planner's lists (the Planner tab's), in the room the list leaves above its notes: they go with the notes (down, as the list is pulled, and
    /// back), and stay at the top, under the bar, once the notes are scrolled up past them, as a list's section heading does. Drawn over the list, not in it, so that they are
    /// one view whose row of days keeps where it is scrolled to; the list's top margin is their height, so its headings stick under them.
    private var plannerDays: some View {
        PlannerDays(index: workspace.index, planner: workspace.state.goals.plannerFolder, openNoteID: workspace.plannerTab.note, open: { workspace.open(noteID: $0, inPlace: true) }, chooseMissing: { dayToMake = $0 },
                    insets: .init(edge: EdgeInsets.listRowSides.leading), todayChoosesIt: false, boxPadding: 10)      // in line with the rows; Today only brings today back; a day with none asks whether to make it, as on the Mac
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { daysHeight = $0 }
            .modifier(KeptInRoomAtTop(contentTop: contentTop, height: daysHeight))
            .ignoresSafeArea(edges: .top)
    }

    /// The group's notes as rows.
    private func rows(of group: NoteGroup) -> some View {
        let notes = group.notes
        let isCard = group.isPinnedSection      // the pinned notes are one card, as Apple Notes draws its groups
        return ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
            PhoneNoteRow(model: workspace.rowModel(of: note, detail: workspace.sort(for: place).shownDate(of: note, inPlanner: isInPlanner).formatted(Date.FormatStyle.noteDay)),
                         requestDelete: { noteToDelete = note }).equatable().tag(note.id)
                .selectionDisabled(false)      // the only rows that may be chosen
                .cardRow(index, of: notes.count, when: isCard)
                .ruledRow(endsSection: index == notes.count - 1)
                .modifier(PaperRowUnlessCard(isCard: isCard))
        }
    }

    private func key(_ group: NoteGroup) -> String { CollapsedSections.key(place: place, heading: group.title) }
    /// The notes' groups, with a heading for the notes where the folders under them have a heading too.
    private var shownGroups: [NoteGroup] { showsFolders ? groups.underSections() : groups }
    private var showsFolders: Bool { !childFolders.isEmpty && !isHidingFolders }

    private var foldersKey: String { ChildFolders.key(in: place) }
    private var isHidingFolders: Bool { workspace.hiddenChildFolders.isCollapsed(key: foldersKey) }
    private func isCollapsed(_ group: NoteGroup) -> Bool { isCollapsed(key: key(group)) }
    private func toggle(_ group: NoteGroup) { toggle(key: key(group)) }
    private func isCollapsed(key: String) -> Bool { workspace.collapsedHeadings.isCollapsed(key: key) }
    private func toggle(key: String) { withAnimation { workspace.collapsedHeadings.toggle(key: key) } }

    /// Where a note or folder made from the list goes.
    private var folder: String { place?.folderPath ?? "" }
}

/// Everything a row shows, as values (see `PhoneWorkspace.rowModel`).
struct PhoneNoteRowModel: Equatable {
    let content: NoteRowContent
    /// Under the title: the date the list is sorted by, or the snippet of a search.
    let detail: String
    let isPinned: Bool
}

struct PhoneNoteRow: View, Equatable {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(\.typography) private var typography
    let model: PhoneNoteRowModel
    let requestDelete: () -> Void
    private var note: NoteRecord { model.content.note }
    private var detail: String { model.detail }

    /// A row is the same when what it shows is: what a tap does is the same too (`requestDelete` names the same note).
    static func == (a: PhoneNoteRow, b: PhoneNoteRow) -> Bool { a.model == b.model }

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading) {
                HStack {
                    Text(note.title).themedFont(.headline).lineLimit(1)
                    if note.hasConflictingVersions { ConflictingVersionsBadge() }
                    if note.contentSkipped { Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary).accessibilityLabel("Not downloaded") }
                }
                if !detail.isEmpty { Text(detail).rowDetailStyle(typography).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let thumbnail = model.content.thumbnail { NoteThumbnail(url: thumbnail) }
        }
        .noteRowSwipeActions(isPinned: model.isPinned, togglePin: { workspace.togglePin(note.id) }, requestDelete: requestDelete)
        .contextMenu {
            NoteMenuItems(canEdit: !note.contentSkipped, propertiesChange: workspace.propertiesChange(for: note.id),
                          destinations: workspace.folderTree.destinations(forMovingNoteIn: note.folder, inbox: workspace.state.inbox), move: { workspace.moveNote(note.id, into: $0) },
                          cleanUp: { workspace.cleanUpFormatting(note.id) }, changeProperties: { workspace.changeProperties(of: note.id, $0) },
                          exportPDF: { workspace.exportPDF(of: note.id) })
            Divider()
            DeleteButton(action: requestDelete)
        }
    }
}

/// Where a view kept in the room at the top of a list (its top safe area, past the bars) goes, from the list's scroll geometry: with the content, as it is pulled down and
/// as it scrolls up under a large title that is folding away (while the list's top inset is still the large title's, which it keeps until the title has folded), and
/// under the bar once the title has folded (the inset is then less than the most it has been), where it stays as the content scrolls on.
/// Observed, and read only by `KeptInRoomAtTop`: the reading changes with every frame of a scroll, and as state of the list it drew every row again for each.
@MainActor @Observable private final class ScrollTop {
    /// The list's offset and top inset, as its scroll geometry has them.
    struct Reading: Equatable {
        let offset: CGFloat
        let inset: CGFloat
    }

    /// The reading now, and the most the inset has been (the large title's, open).
    private var now = Reading(offset: 0, inset: 0)
    private var openInset: CGFloat = 0

    func update(_ reading: Reading) {
        now = reading
        if reading.inset > openInset { openInset = reading.inset }      // only a change is written: every write tells what observes it
    }

    /// The top, in the list's frame, of what is kept in that room, which is `height` tall.
    func top(ofRoom height: CGFloat) -> CGFloat {
        let withContent = -now.offset - height      // the content's top, less the room
        let isFolded = now.inset < openInset
        return isFolded ? max(withContent, now.inset - height) : withContent
    }
}

/// Puts a view where `ScrollTop` says. Its own modifier, so that the scroll moves it without the view it holds being drawn again (the planner's days work out which days have notes).
private struct KeptInRoomAtTop: ViewModifier {
    let contentTop: ScrollTop
    let height: CGFloat

    func body(content: Content) -> some View { content.offset(y: contentTop.top(ofRoom: height)) }
}

#if DEBUG
extension View {
    /// `-devListScroll <points>`: the lists and pages on screen scrolled that far from their top once they are up (negative: pulled down), for a screenshot of one mid-scroll (Debug builds only).
    func devListScroll() -> some View {
        task {
            guard let points = LaunchArguments.value(after: "-devListScroll").flatMap(Double.init) else { return }
            try? await Task.sleep(for: .seconds(2))
            let lists = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).flatMap { $0.allSubviews.compactMap { $0 as? UIScrollView } }
            for list in lists where list.window != nil { list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top + points), animated: false) }
        }
    }
}

private extension UIView {
    var allSubviews: [UIView] { subviews + subviews.flatMap(\.allSubviews) }
}
#endif

/// A note's row has the paper behind it (`paperRow`), unless it is one of a card's, which has the card's fill.
private struct PaperRowUnlessCard: ViewModifier {
    let isCard: Bool
    @ViewBuilder func body(content: Content) -> some View { if isCard { content } else { content.paperRow() } }
}
