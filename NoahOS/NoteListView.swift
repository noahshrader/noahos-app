import AppKit
import SwiftUI

/// The second column: the notes of the open folder, tag or search. Its header is `ListHeader`, in the window's top strip.
struct NoteListView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    @Environment(\.openWindow) private var openWindow
    @State private var noteToDelete: NoteRecord?
    /// The Folders headings rolled up, one for each folder, which stay so the next time (`CollapsedSections`).
    @State private var collapsed = CollapsedSections.load(.notes)
    /// Whether the open note's selection is shown in the accent: while the note's text has no keyboard (`NoteSelectionWatch`). Once the person clicks into the text it is the list's gray.
    @State private var selectionIsAccented = true
    /// How tall the planner's days are (`PlannerDays`), which the first note starts below.
    @State private var daysHeight: CGFloat = 0
    /// How far the list is scrolled from its top, up to the planner's first title's room above it (`SectionBadge.daysRoom`), which that much of is taken up: the title goes up
    /// with the notes until it is where every pinned title is.
    @State private var scrolledIntoDaysRoom: CGFloat = 0

    /// The folders in the open folder, unless the person has hidden them in it.
    private var childFolders: [FolderNode] { store.childFoldersHidden ? [] : store.childFolders }

    /// The notes' groups, with a heading for the notes where the folders have one.
    private var noteGroups: [NoteGroup] { childFolders.isEmpty ? store.noteGroups : store.noteGroups.underSections() }

    /// Whether the open folder's Folders heading is rolled up: its own, not the other folders'.
    private var foldersCollapsed: Binding<Bool> {
        let key = ChildFolders.key(in: store.sidebarSelection)
        return Binding(get: { collapsed.isCollapsed(key: key) }, set: { if $0 != collapsed.isCollapsed(key: key) { collapsed.toggle(key: key) } })
    }

    @ViewBuilder private var foldersSection: some View {
        if !childFolders.isEmpty {
            Section {
                if !foldersCollapsed.wrappedValue { ForEach(childFolders) { ChildFolderRow(folder: $0, startsSection: $0.id == childFolders.first?.id) } }
            } header: { SectionBadge(title: ChildFolders.heading, isFirst: noteGroups.isEmpty, roomAbove: noteGroups.isEmpty ? daysRoom : 0, lift: scrolledIntoDaysRoom, isCollapsed: foldersCollapsed) }
        }
    }

    /// The room above the planner's first title (`SectionBadge.daysRoom`); none outside the planner.
    private var daysRoom: CGFloat { store.isInPlanner ? SectionBadge.daysRoom : 0 }

    /// What the list selects: the open note.
    private var selectedID: String? { store.noteSelection }

    /// `selectedID`, as the list binds to it: choosing a row first takes the keyboard out of the note's text (`NoteKeyboard.leave`).
    private var selection: Binding<String?> {
        Binding(get: { selectedID }, set: { NoteKeyboard.leave(); store.noteSelection = $0 })
    }

    var body: some View {
        // The list's selection is the open note. Nothing in it can be chosen but those rows (`rows(of:)` says so): every other row, the folders now and any
        // added later, is not, by the one `selectionDisabled` over all of them. A folder's row would otherwise be chosen by its id, a folder's path, and open as a note.
        List(selection: selection) {
            Group {
                ForEach(Array(noteGroups.enumerated()), id: \.element.id) { index, group in
                    if group.title.isEmpty {
                        rows(of: group)
                    } else {
                        Section { rows(of: group) } header: { SectionBadge(title: group.title, isFirst: index == 0, roomAbove: index == 0 ? daysRoom : 0, lift: scrolledIntoDaysRoom) }
                    }
                }
                foldersSection      // every folder's list has its folders after its notes
            }
            .selectionDisabled()
        }
        .listSectionSeparator(.hidden)
        .environment(\.defaultMinListRowHeight, SectionBadge.minRowHeight)   // a section's title row is as tall as its bubble (see `SectionBadge`)
        .environment(\.defaultMinListHeaderHeight, SectionBadge.minRowHeight)
        .scrollContentBackground(.hidden)
        .background(PinnedTitleChrome())
        .background(NoteSelectionWatch(isAccented: $selectionIsAccented))
        .background(RowDoubleClick {      // the first click of it selected the note
            if let id = store.noteSelection { openInWindow(id) }
        })
        .background(ScrollsToTop(place: store.sidebarSelection))
        .onScrollGeometryChange(for: CGFloat.self) { store.isInPlanner ? min(max($0.contentOffset.y + $0.contentInsets.top, 0), SectionBadge.daysRoom) : 0 } action: { scrolledIntoDaysRoom = $1 }      // only the planner's first title follows it
        .safeAreaPadding(.top, WindowLayout.topStripHeight + (store.isInPlanner ? daysHeight + SectionBadge.belowDays : 0) + SectionBadge.firstDrop)   // the first note and the pinned titles start below the header (and, in the planner, its days); the notes scroll up behind it
        .overlay(alignment: .top) {
            if store.isInPlanner {
                MacPlannerDays()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { daysHeight = $0 }
                    .padding(.top, WindowLayout.topStripHeight)
                    .padding(.bottom, SectionBadge.belowDays + SectionBadge.firstDrop)      // down to where the notes start
                    .background { TopStripFade(height: nil) }      // the strip's fade, as tall as the strip, the days and the room under them, as the right sidebar's heading has: what scrolls up passes under the days, blurred and faded more the higher it goes
            }
        }
        .onDeleteCommand { if let id = store.noteSelection { store.trash(id) } }
        .confirmingDeletion(of: $noteToDelete, kind: .note, named: \.title) { store.trash($0.id) }
        .onChange(of: collapsed) { collapsed.save() }
        .overlay {
            if store.isIndexing && store.index.notes.isEmpty {
                ProgressView("Reading Vault…")
            } else if store.noteCount == 0 && childFolders.isEmpty {
                NoNotesView()
            }
        }
        .navigationTitle(store.place.title)        // the window's title (Mission Control, the Window menu); `ListHeader` is what is seen
    }

    private func openInWindow(_ id: String) {
        store.openWindow(for: id, using: openWindow)
    }

    /// What the row shows, read here, so that the row itself reads nothing from the store (`NoteRow`).
    private func rowModel(of note: NoteRecord) -> NoteRowModel {
        NoteRowModel(content: store.rowContent(of: note), date: store.sort.date(of: note), showsFolder: !store.isFolderView && !note.folder.isEmpty, typography: typography,
                     onAccent: isAccented(note.id), isSelected: selectedID == note.id)
    }

    private func rows(of group: NoteGroup) -> some View {
        let notes = group.notes
        return ForEach(notes) { note in
            NoteRow.trimmed(row(note), startsTitledSection: note.id == notes.first?.id && !group.title.isEmpty, endsSection: note.id == notes.last?.id)
            .listRowInsets(NoteRow.insets)
            .tag(note.id)
            .selectionDisabled(false)      // the only rows that may be chosen
            .listRowSeparator(.hidden, edges: note.id == notes.first?.id ? .top : [])   // no line under a section's title,
            .listRowSeparator(.hidden, edges: note.id == notes.last?.id ? .bottom : [])  // or at its end; the lines between rows stay
        }
    }

    /// Whether the row `id` is shown selected in the accent: it is the selected row, and the note's text has no keyboard.
    private func isAccented(_ id: String) -> Bool { selectionIsAccented && selectedID == id }

    private func row(_ note: NoteRecord) -> some View {
        NoteRow(model: rowModel(of: note)).equatable()
            .noteRowSwipeActions(isPinned: store.isPinned(note.id), togglePin: { store.togglePin(note.id) }, requestDelete: { noteToDelete = note })
            .contextMenu {
                Button("Open in New Window", systemImage: "macwindow") { openInWindow(note.id) }
                PinButton(isPinned: store.isPinned(note.id)) { store.togglePin(note.id) }
                Button("Rename…", systemImage: "pencil") { store.beginRename(note.id) }
                NoteMenuItems(propertiesChange: store.propertiesChange(for: note.id),
                              destinations: store.folderTree.destinations(forMovingNoteIn: note.folder, inbox: store.state.inbox),
                              move: { store.moveNote(note.id, into: $0) }, cleanUp: { store.cleanUpFormatting(note.id) },
                              changeProperties: { _ in store.changeProperties(of: note.id) }, exportPDF: { store.exportPDF(of: note.id) })
                Divider()
                DeleteButton { noteToDelete = note }
            }
    }
}

/// A folder in the open folder, listed under its notes: clicking it opens it, as in the sidebar (which has the folder's menu).
private struct ChildFolderRow: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    let folder: FolderNode
    /// Whether it is the first under the section's title (`NoteRow.trimmed`).
    let startsSection: Bool

    var body: some View {
        NoteRow.trimmed(button, startsTitledSection: startsSection, endsSection: false)
            .listRowInsets(NoteRow.insets)
            .listRowSeparator(.hidden)
    }

    private var button: some View {
        Button { NoteKeyboard.leave(); store.openChildFolder(folder.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                Text(folder.name).lineLimit(1).font(typography.font(.listTitle))
                Spacer(minLength: 8)
                Text(folder.count.formatted()).font(typography.font(.listDetail)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One note in the list: its title and, under it, its date (and folder), and its first picture if it has one. Every row is
/// as tall as the picture is, with or without one. The picture is held in from the selection's top, bottom and trailing
/// edges by `inset`, and the text from its leading edge by `textInset`: the room the text has above and below it.
/// Everything a row shows, as values: a row is drawn again when these change, not whenever the index or the settings do (a scan that changes one note
/// draws that note's row again, and the other rows are as they were).
struct NoteRowModel: Equatable {
    let content: NoteRowContent
    /// The date shown under the title: the one the list is sorted by.
    let date: Date
    /// Whether the folder is shown beside it (in a list that is not one folder's own).
    let showsFolder: Bool
    let typography: Typography
    /// Whether the row is selected in the accent, which its text is white on.
    let onAccent: Bool
    /// Whether the row is the selected one, in the accent or in gray (the row draws its own highlight).
    let isSelected: Bool
}

private struct NoteRow: View, Equatable {
    /// The selection is drawn this far inside the row's own edges at the sides, so the insets are measured from it.
    private static let selectionMargin: CGFloat = 6.5
    private static let inset: CGFloat = 4
    private static let textInset: CGFloat = 11.5
    static let insets = EdgeInsets(top: inset, leading: textInset - selectionMargin, bottom: inset, trailing: inset - selectionMargin)
    /// How much nearer to its title a section's first row is than the list's own room puts it, and how much nearer to the next section a section's last row is. The row's content is
    /// moved by padding it negatively (the row's height follows, and its separator stays under its content; a negative row inset or header padding is cut off or crosses the content), and
    /// the selection, drawn past the content by `inset`, has room for it.
    private static let titleGapTrim: CGFloat = 12
    private static let sectionGapTrim: CGFloat = 6

    /// The row `row` of a section, nearer its title if it is the first of a titled section and nearer the next section if it is the last.
    static func trimmed<Row: View>(_ row: Row, startsTitledSection: Bool, endsSection: Bool) -> some View {
        row.padding(.top, startsTitledSection ? -titleGapTrim : 0).padding(.bottom, endsSection ? -sectionGapTrim : 0)
    }
    /// The selection has the corners the list's own had.
    static let highlightRadius = Radius.row
    /// The selection's shape: the accent, or, when the note's text has the keyboard, the gray the list's own selection has in a window that is not the one typed in.
    private static func highlightShape(accented: Bool) -> some View {
        RoundedRectangle(radius: highlightRadius).fill(accented ? Color.accentColor : Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
    }

    let model: NoteRowModel
    private var note: NoteRecord { model.content.note }
    private var typography: Typography { model.typography }
    private var colors: RowTextColors { RowTextColors(onAccent: model.onAccent) }

    var body: some View {
        #if DEBUG
        let _ = DebugRows.drawn += 1
        #endif
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(note.title).lineLimit(1).font(typography.font(.listTitle)).foregroundStyle(colors.title)
                        if note.hasConflictingVersions { ConflictingVersionsBadge() }
                    }
                    HStack(spacing: 6) {
                        Text(model.date, format: Date.FormatStyle.noteDay)
                        if model.showsFolder { Text(note.folder).lineLimit(1) }
                    }
                    .font(typography.font(.listDetail))
                    .foregroundStyle(colors.detail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let thumbnail = model.content.thumbnail { NoteThumbnail(url: thumbnail) }
        }
        .frame(height: NoteThumbnail.side)
        .background { if model.isSelected { highlight } }
    }

    /// The selection, drawn here, in the row's own content, and not as the list's selection or its row background (which stay where they are when the row is swiped): a swipe to the left
    /// moves it with the row, and the Delete button shows beside it, as in Apple Notes. The row is held in from the selection's edges (see above): the text by `textInset` from its
    /// leading edge, the picture and the rows' top and bottom by `inset` from the others, so the selection reaches out past the content by those (the content is not clipped there).
    private var highlight: some View {
        Self.highlightShape(accented: model.onAccent)
            .padding(.leading, -Self.textInset)
            .padding(.trailing, -Self.inset)
            .padding(.vertical, -Self.inset)
    }
}

/// What the list shows: the folder's name, and at the far right two menus, as the phone's bar has: More (how the notes are sorted)
/// and New (a note, a folder), with the planner folder's Timeline, a button, between them.
struct ListHeader: View {
    /// Whether the window's sidebar is shown. When it is not, its button and the traffic lights are in this header's corner, and
    /// the folder's name keeps to their right.
    let sidebarVisible: Bool

    @Environment(VaultStore.self) private var store

    /// From the header's edges to what is first in it, at the left (with the sidebar shown) and at the right.
    static let leadingEdgeInset: CGFloat = 10
    static let trailingEdgeInset: CGFloat = 12
    /// The room round the folder's name at the sides.
    static let titleInset: CGFloat = 12
    /// Where the folder's name starts and where the last icon's glyph ends, measured from the column's edges (with the sidebar shown): what the planner's days line up with.
    static let nameLeading = leadingEdgeInset + titleInset
    static let glyphTrailing = trailingEdgeInset + (HeaderIcon.boxSide - HeaderIcon.glyphSize) / 2

    /// From the header's edge to the folder's name: a little, or, with the sidebar hidden, past its button.
    private var leadingInset: CGFloat { sidebarVisible ? Self.leadingEdgeInset : WindowLayout.trafficLightsEnd + HeaderIcon.boxSide + 8 }

    var body: some View {
        @Bindable var store = store
        HStack {
            if let previous = store.folderBackTarget {
                HeaderIconButton(title: "Back", systemImage: "chevron.backward", help: "Back to \(previous.title)") { store.goBackInFolders() }
            }
            Text(store.place.title)
                .lineLimit(1)
                .font(WindowLayout.headerTitleFont)
                .padding(.horizontal, Self.titleInset).padding(.vertical, 7)
            Spacer(minLength: 0)
            HStack(spacing: HeaderIcon.spacing) {
                HeaderIconMenu(title: "More", systemImage: "ellipsis") {
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") { NoteSortPickers(sort: $store.sort) }
                    if !store.childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: store.childFoldersHidden), systemImage: ChildFolders.toggleSymbol(hidden: store.childFoldersHidden)) { store.toggleChildFolders() }
                    }
                }
                if store.isPlannerOpen {      // the planner folder's: on while it is shown
                    HeaderIconButton(title: "Timeline", systemImage: TimelinePage.symbol, isOn: store.isTimelineShown) { store.toggleTimeline() }
                }
                HeaderIconMenu(title: "New", systemImage: "plus") {
                    Button("New Note", systemImage: "square.and.pencil") { store.newNote() }.disabled(!store.canAddHere)
                    Button("New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder() }.disabled(!store.canAddFolder)      // at the top of the vault, as the sidebar's button
                }
            }
        }
        .padding(.leading, leadingInset).padding(.trailing, Self.trailingEdgeInset)
        .frame(height: WindowLayout.topStripHeight)
    }
}

/// A section's title ("Today", "Previous 7 Days"): a small translucent bubble, which stays at the top as that section scrolls, in the
/// size of the dates under the notes' names.
///
/// The list gives a title's row at least 28 points, with 4 points of its own above and below what it is given, and 20 points of space
/// above it, which left the bubble far from the notes it names. The list's minimum heights are lowered, and the bubble is given
/// negative padding by what the list adds, so that the row is exactly as tall as the bubble, whatever size it is (it spills over the
/// content's own bounds, into the list's padding, and is not cut off: the row is as tall as it is).
private struct SectionBadge: View {
    let title: String
    var isFirst = false
    /// Room above the bubble, inside the title's row: the planner's first title's, under the days (`NoteListView.daysRoom`), the bubble being drawn up into it as the list scrolls
    /// (`lift`, up to all of it), so that it goes up with the notes and then stays, pinned, where every pinned title is. The row keeps its height, so the notes scroll as they would.
    var roomAbove: CGFloat = 0
    var lift: CGFloat = 0
    /// For a title that rolls its section up: whether it is rolled up, which a click on the title flips, and which its chevron shows.
    var isCollapsed: Binding<Bool>?
    @Environment(\.typography) private var typography

    /// What the list's minimum row and title heights are set to: under what a title's row comes to, so that they do not apply.
    static let minRowHeight: CGFloat = 8
    /// The room between a title's text and the bubble's edge at the sides.
    private static let bubblePadding: CGFloat = 10
    /// The list's own room above and below a title's content.
    private static let listPadding: CGFloat = 4
    /// The room between a title and the first note under it. The first title has it from the list's own room above its first row (the
    /// title, pinned at the very top, is drawn that far above its row), so the others are given as much, to be as far from their notes.
    private static let noteGap: CGFloat = 10
    /// How much closer than that the titles after the first are to their notes: a little, so that a title reads as the heading of what is under it.
    private static let tighter: CGFloat = 2

    /// How far under the header the first title is put, over what the shorter row leaves: the first title is a little closer to the
    /// header than the others are to the notes above them.
    static let firstDrop: CGFloat = 3

    /// The room between the planner's days and a title pinned under them, besides `firstDrop`: where the list's top is, under the days. (At rest the first title is further
    /// down, by `daysRoom`.)
    static let belowDays: CGFloat = 4

    /// The room the planner's first title has above it at rest, under the days, more than a pinned title's: so that it is as far under the days as a title is under the
    /// section before it. It is scrolled away before the title pins.
    static let daysRoom: CGFloat = 25

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            if let isCollapsed {
                FoldChevron(isFolded: isCollapsed.wrappedValue, size: 9, weight: .bold)
            }
        }
            .font(typography.font(.listDetail).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Self.bubblePadding).padding(.vertical, 4)
            .background(.thinMaterial, in: Capsule())
            .contentShape(Capsule())
            .onTapGesture { if let isCollapsed { withAnimation { isCollapsed.wrappedValue.toggle() } } }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, NoteRow.insets.leading - Self.bubblePadding)   // the title's text, not its bubble, starts where the notes' titles do
            .padding(.vertical, -Self.listPadding)
            .padding(.top, roomAbove)
            .offset(y: -min(lift, roomAbove))
            .padding(.bottom, isFirst ? 0 : Self.noteGap - Self.tighter)      // never below nothing: the row is as tall as the bubble, and a negative padding would cut its bottom off
    }
}

/// Puts the list it is behind (`coveredList`) at its top, under the header, whenever the place it shows changes. The list keeps the offset it was scrolled to when its rows
/// are replaced, so a folder opened from the bottom of another's list, if it is the taller, would open scrolled down. It is scrolled as the place changes, before
/// the list has the new rows: scrolled after, the section title pinned at the old offset stays drawn over the new list's first one until the person scrolls.
private struct ScrollsToTop: NSViewRepresentable {
    /// The place the list shows.
    let place: SidebarItem?

    func makeNSView(context: Context) -> Anchor { Anchor(place: place) }
    func updateNSView(_ view: Anchor, context: Context) { view.show(place) }

    final class Anchor: NSView {
        private var place: SidebarItem?

        init(place: SidebarItem?) {
            self.place = place
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func show(_ new: SidebarItem?) {
            guard new != place else { return }
            place = new
            guard let scroll = coveredList else { return }
            scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.origin.x, y: -scroll.contentInsets.top))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}

/// Removes what AppKit draws at the top of the list: the edge effect where the notes go under the header, and the banner behind a
/// section title while it is pinned. Both have a hard edge, which leaves a line under the title, and the header has its own fade.
/// They are private AppKit views, found by name; if a later macOS renames them the line comes back, and nothing else changes.
/// There is no public setting for this (`scrollEdgeEffectHidden` leaves the banner).
private struct PinnedTitleChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.hide() }

    final class Anchor: NSView {
        private var windowObserver: NSObjectProtocol?
        private var scrollObserver: NSObjectProtocol?
        private weak var scrollView: NSScrollView?
        /// One watch for each view taken away, for AppKit showing it again.
        private let watches = NSMapTable<NSView, NSKeyValueObservation>(keyOptions: .weakMemory, valueOptions: .strongMemory)

        /// The pinned title's row is made anew whenever the list lays out (as when another folder's notes replace these) and when
        /// another section's title takes over as it scrolls, with its banner and separator showing, and nothing announces it. So the
        /// chrome is taken away at every update of the window and every scroll of the list, and each view is watched, so that AppKit
        /// showing it again (as the edge effect when scrolling begins) is undone as it happens, or its hard edge would be a line.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowObserver.map(NotificationCenter.default.removeObserver)
            windowObserver = nil
            guard let window else { return }
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }

        deinit {
            windowObserver.map(NotificationCenter.default.removeObserver)
            scrollObserver.map(NotificationCenter.default.removeObserver)
        }

        func hide() {
            if scrollView == nil, let found = coveredList { scrollView = found; observeScrolling(of: found) }   // the list is a sibling, and is not in the window at first
            guard let scrollView else { return }
            for view in PinnedTitleChrome.chrome(in: scrollView) {
                view.isHidden = true
                watch(view)
            }
            // AppKit reuses row views: the one that was the pinned title's, with its separator taken away, is a note's row when the
            // title moves on, and its separator must show again, or the note has no line under it.
            for view in watches.keyEnumerator().allObjects as? [NSView] ?? [] where !PinnedTitleChrome.isChrome(view) {
                view.isHidden = false
                watches.removeObject(forKey: view)
            }
        }

        private func observeScrolling(of scrollView: NSScrollView) {
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
        }

        private func watch(_ view: NSView) {
            guard watches.object(forKey: view) == nil else { return }
            watches.setObject(view.observe(\.isHidden, options: .new) { view, change in
                if change.newValue == false, PinnedTitleChrome.isChrome(view) { view.isHidden = true }
            }, forKey: view)
        }
    }

    /// Whether this view is one to take away: the banner and the edge effect, and the separator under a pinned title's row (not
    /// that of a note's row, which is what the same row view is when the title is not pinned).
    static func isChrome(_ view: NSView) -> Bool {
        let name = String(describing: type(of: view))
        if name.contains("Banner") || name.contains("Pocket") { return true }
        return name.contains("RowSeparator") && view.superview is NSTableRowView && view.superview?.superview?.className.contains("Floating") == true
    }

    /// The views to take away, in this view.
    static func chrome(in view: NSView) -> [NSView] {
        view.subviews.flatMap { child in isChrome(child) ? [child] : chrome(in: child) }
    }
}
