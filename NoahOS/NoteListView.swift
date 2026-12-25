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
                if !foldersCollapsed.wrappedValue { ForEach(childFolders) { ChildFolderRow(folder: $0) } }
            } header: { SectionBadge(title: ChildFolders.heading, isFirst: noteGroups.isEmpty, isCollapsed: foldersCollapsed) }
        }
    }

    /// What the list selects: the open note, or the Progress row while that view is shown.
    private var selectedID: String? { store.isProgressShown ? Planner.progressID : store.noteSelection }

    /// `selectedID`, as the list binds to it: choosing a row first takes the keyboard out of the note's text (`NoteKeyboard.leave`).
    private var selection: Binding<String?> {
        Binding(get: { selectedID },
                set: { NoteKeyboard.leave(); if $0 == Planner.progressID { store.showProgress() } else { store.noteSelection = $0 } })
    }

    var body: some View {
        // The list's selection is the open note (or Progress). Nothing in it can be chosen but those rows (`rows(of:)` says so): every other row, the folders now and any
        // added later, is not, by the one `selectionDisabled` over all of them. A folder's row would otherwise be chosen by its id, a folder's path, and open as a note.
        List(selection: selection) {
            Group {
                ForEach(Array(noteGroups.enumerated()), id: \.element.id) { index, group in
                    if group.title.isEmpty {
                        rows(of: group)
                    } else {
                        Section { rows(of: group) } header: { SectionBadge(title: group.title, isFirst: index == 0) }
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
        .background(RowDoubleClick {      // the first click of it selected the note; Progress is a view, not a note
            if !store.isProgressShown, let id = store.noteSelection { openInWindow(id) }
        })
        .background(ScrollsToTop(place: store.sidebarSelection))
        .safeAreaPadding(.top, WindowLayout.topStripHeight + SectionBadge.firstDrop)   // the first note and the pinned titles start below the header; the notes scroll up behind it
        .onDeleteCommand { if let id = store.noteSelection { store.trash(id) } }
        .confirmingDeletion(of: $noteToDelete, kind: .note, named: \.title) { store.trash($0.id) }
        .onChange(of: collapsed) { collapsed.save() }
        .overlay {
            if store.isIndexing && store.index.notes.isEmpty {
                ProgressView("Reading Vault…")
            } else if store.noteCount == 0 && !store.listsProgress && childFolders.isEmpty {
                ContentUnavailableView("No Notes", systemImage: "note.text")
            }
        }
        .navigationTitle(store.place.title)        // the window's title (Mission Control, the Window menu); `ListHeader` is what is seen
    }

    private func openInWindow(_ id: String) {
        if let token = store.windowToken(for: id) { openWindow(id: NoteWindow.id, value: token) }
    }

    /// What the row shows, read here, so that the row itself reads nothing from the store (`NoteRow`).
    private func rowModel(of note: NoteRecord, symbol: String?) -> NoteRowModel {
        NoteRowModel(note: note, date: store.sort.date(of: note), showsFolder: !store.isFolderView && !note.folder.isEmpty, typography: typography,
                     thumbnail: store.vaultURL.flatMap { root in store.index.thumbnailAttachment(for: note.id).map { root.appendingPathComponent($0) } }, symbol: symbol, onAccent: isAccented(note.id), isSelected: selectedID == note.id)
    }

    private func rows(of group: NoteGroup) -> some View {
        let entries = group.entries
        return ForEach(entries) { entry in
            row(entry, canPin: !group.isPlannerSection)
            .listRowInsets(NoteRow.insets)
            .listRowBackground(progressBackground(of: entry))
            .tag(entry.id)
            .selectionDisabled(false)      // the only rows that may be chosen
            .listRowSeparator(.hidden, edges: entry.id == entries.first?.id ? .top : [])   // no line under a section's title,
            .listRowSeparator(.hidden, edges: entry.id == entries.last?.id ? .bottom : [])  // or at its end; the lines between rows stay
        }
    }

    /// Whether the row `id` is shown selected in the accent: it is the selected row, and the note's text has no keyboard (Progress, a page, has none).
    private func isAccented(_ id: String) -> Bool { selectionIsAccented && selectedID == id }

    /// The Progress row's highlight: the accent while the note's text has no keyboard, gray once it has. The list's own selection is not drawn (`NoteSelectionWatch`), so that a note's
    /// row can draw its highlight itself, in its own content, where a swipe moves it with the row (`NoteRow`); Progress cannot be swiped, so its is the row's background.
    @ViewBuilder private func progressBackground(of entry: NoteGroup.Entry) -> some View {
        if case .progress = entry, selectedID == entry.id {
            NoteRow.highlightShape(accented: isAccented(entry.id)).padding(.horizontal, NoteRow.highlightInset)
        }
    }

    @ViewBuilder private func row(_ entry: NoteGroup.Entry, canPin: Bool) -> some View {
        switch entry {
        case .progress:
            let colors = RowTextColors(onAccent: isAccented(entry.id))
            PlannerProgressRow(updated: store.goalsContent.updated, titleFont: typography.font(.listTitle), detailFont: typography.font(.listDetail), height: NoteThumbnail.side,
                               textColors: colors)
        case .note(let note, let symbol):
            NoteRow(model: rowModel(of: note, symbol: symbol)).equatable()
            .noteRowSwipeActions(canPin: canPin, isPinned: store.isPinned(note.id), togglePin: { store.togglePin(note.id) }, requestDelete: { noteToDelete = note })
            .contextMenu {
                Button("Open in New Window", systemImage: "macwindow") { openInWindow(note.id) }
                if canPin { Button(store.isPinned(note.id) ? "Unpin" : "Pin", systemImage: store.isPinned(note.id) ? "pin.slash" : "pin") { store.togglePin(note.id) } }
                Button("Rename…", systemImage: "pencil") { store.beginRename(note.id) }
                NoteMenuItems(propertiesChange: store.propertiesChange(for: note.id),
                              destinations: store.folderTree.destinations(forMovingNoteIn: note.folder, inbox: store.state.inbox),
                              move: { store.moveNote(note.id, into: $0) }, cleanUp: { store.cleanUpFormatting(note.id) },
                              changeProperties: { _ in store.changeProperties(of: note.id) })
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { noteToDelete = note }
            }
        }
    }
}

/// A folder in the open folder, listed under its notes: clicking it opens it, as in the sidebar (which has the folder's menu).
private struct ChildFolderRow: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    let folder: FolderNode

    var body: some View {
        Button { NoteKeyboard.leave(); store.openChildFolder(folder.id) } label: {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(folder.name).lineLimit(1).font(typography.font(.listTitle))
                Spacer(minLength: 8)
                Text(folder.count.formatted()).font(typography.font(.listDetail)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(NoteRow.insets)
        .listRowSeparator(.hidden)
    }
}

/// One note in the list: its title and, under it, its date (and folder), and its first picture if it has one. Every row is
/// as tall as the picture is, with or without one. The picture is held in from the selection's top, bottom and trailing
/// edges by `inset`, and the text from its leading edge by `textInset`: the room the text has above and below it.
/// Everything a row shows, as values: a row is drawn again when these change, not whenever the index or the settings do (a scan that changes one note
/// draws that note's row again, and the other rows are as they were).
struct NoteRowModel: Equatable {
    let note: NoteRecord
    /// The date shown under the title: the one the list is sorted by.
    let date: Date
    /// Whether the folder is shown beside it (in a list that is not one folder's own).
    let showsFolder: Bool
    let typography: Typography
    /// The picture of the note's thumbnail, if it has one.
    let thumbnail: URL?
    /// The icon before the row, for the planner's own notes (`NoteGroup.symbols`).
    let symbol: String?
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
    /// The selection has the corners the list's own had and sits this far in from the row's edges.
    static let highlightRadius: CGFloat = 10, highlightInset: CGFloat = 9.5
    /// The selection's shape: the accent, or, when the note's text has the keyboard, the gray the list's own selection has in a window that is not the one typed in.
    static func highlightShape(accented: Bool) -> some View {
        RoundedRectangle(cornerRadius: highlightRadius).fill(accented ? Color.accentColor : Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
    }

    let model: NoteRowModel
    private var note: NoteRecord { model.note }
    private var typography: Typography { model.typography }
    private var colors: RowTextColors { RowTextColors(onAccent: model.onAccent) }

    var body: some View {
        #if DEBUG
        let _ = DebugRows.drawn += 1
        #endif
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: PlannerIcon.spacing) {
                if let symbol = model.symbol { PlannerIcon(symbol: symbol, color: colors.icon) }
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
            if let thumbnail = model.thumbnail { NoteThumbnail(url: thumbnail) }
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

/// What the list shows: the folder's icon and name, and at the far right two menus, as the phone's bar has: More (the planner's Timeline, and how the notes are sorted)
/// and New (a note, a folder).
struct ListHeader: View {
    /// Whether the window's sidebar is shown. When it is not, its button and the traffic lights are in this header's corner, and
    /// the folder's name keeps to their right.
    let sidebarVisible: Bool

    @Environment(VaultStore.self) private var store

    /// From the header's edge to the folder's name: a little, or, with the sidebar hidden, past its button.
    private var leadingInset: CGFloat { sidebarVisible ? 10 : WindowLayout.trafficLightsEnd + HeaderIcon.boxSide + 8 }

    var body: some View {
        @Bindable var store = store
        HStack {
            if let previous = store.folderBackTarget {
                HeaderIconButton(title: "Back", systemImage: "chevron.backward", help: "Back to \(previous.title)") { store.goBackInFolders() }
            }
            HStack(spacing: 8) {
                Image(systemName: store.place.symbol).fontWeight(.regular)   // the name is semibold, its icon is not
                Text(store.place.title).lineLimit(1)
            }
            .font(WindowLayout.headerTitleFont)
            .padding(.horizontal, 12).padding(.vertical, 7)
            Spacer(minLength: 0)
            HStack(spacing: HeaderIcon.spacing) {
                HeaderIconMenu(title: "More", systemImage: "ellipsis") {
                    if store.hasTimeline {
                        Toggle("Timeline", systemImage: TimelinePage.symbol, isOn: Binding(get: { store.isTimelineShown }, set: { _ in store.toggleTimeline() }))
                        Divider()
                    }
                    Menu("Sort By", systemImage: "arrow.up.arrow.down") { NoteSortPickers(sort: $store.sort) }
                    if !store.childFolders.isEmpty {
                        Button(ChildFolders.toggleTitle(hidden: store.childFoldersHidden), systemImage: ChildFolders.toggleSymbol(hidden: store.childFoldersHidden)) { store.toggleChildFolders() }
                    }
                }
                HeaderIconMenu(title: "New", systemImage: "plus") {
                    Button("New Note", systemImage: "square.and.pencil") { store.newNote() }.disabled(!store.canAddHere)
                    Button("New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder() }.disabled(!store.canAddFolder)      // at the top of the vault, as the sidebar's button
                }
            }
        }
        .padding(.leading, leadingInset).padding(.trailing, 12)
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

    /// How far under the header the first title is put, over what the shorter row leaves: the first title is a little closer to the
    /// header than the others are to the notes above them.
    static let firstDrop: CGFloat = 3

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            if let isCollapsed {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(isCollapsed.wrappedValue ? 0 : 90))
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
            .padding(.bottom, isFirst ? 0 : Self.noteGap)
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
