import AppKit
import SwiftUI

/// The second column: the notes of the open folder, tag or search. Its header is `ListHeader`, in the window's top strip.
struct NoteListView: View {
    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var store = store
        List(selection: $store.noteSelection) {
            ForEach(store.noteGroups) { group in
                if group.title.isEmpty {
                    rows(group.notes)
                } else {
                    Section { rows(group.notes) } header: { SectionBadge(title: group.title) }
                }
            }
        }
        .listSectionSeparator(.hidden)
        .scrollContentBackground(.hidden)
        .background(PinnedTitleChrome())
        .safeAreaPadding(.top, WindowLayout.topStripHeight)   // the first note and the pinned titles start below the header; the notes scroll up behind it
        .onDeleteCommand { if let id = store.noteSelection { store.trash(id) } }
        .overlay {
            if store.isIndexing && store.index.notes.isEmpty {
                ProgressView("Reading Vault…")
            } else if store.noteCount == 0 {
                ContentUnavailableView("No Notes", systemImage: "note.text")
            }
        }
        .navigationTitle(store.sidebarTitle)        // the window's title (Mission Control, the Window menu); `ListHeader` is what is seen
    }

    private func openInWindow(_ id: String) {
        if let token = store.windowToken(for: id) { openWindow(id: NoteWindow.id, value: token) }
    }

    private func rows(_ notes: [NoteRecord]) -> some View {
        ForEach(notes) { note in
            NoteRow(note: note)
            .listRowInsets(NoteRow.insets)
            .tag(note.id)
            .listRowSeparator(.hidden, edges: note.id == notes.first?.id ? .top : [])   // no line under a section's title,
            .listRowSeparator(.hidden, edges: note.id == notes.last?.id ? .bottom : [])  // or at its end; the lines between notes stay
            .simultaneousGesture(TapGesture(count: 2).onEnded { openInWindow(note.id) })   // the click's own selection still happens
            .contextMenu {
                Button("Open in New Window", systemImage: "macwindow") { openInWindow(note.id) }
                Button(store.isPinned(note.id) ? "Unpin" : "Pin", systemImage: store.isPinned(note.id) ? "pin.slash" : "pin") { store.togglePin(note.id) }
                Button("Rename…", systemImage: "pencil") { store.beginRename(note.id) }
                if let change = store.propertiesChange(for: note.id) {
                    Button(change.title, systemImage: change == .add ? "list.bullet.rectangle" : "rectangle.badge.minus") {
                        store.changeProperties(of: note.id)
                    }
                }
                Divider()
                Button("Move to Trash", systemImage: "trash", role: .destructive) { store.trash(note.id) }
            }
        }
    }
}

/// One note in the list: its title and, under it, its date (and folder), and its first picture if it has one. Every row is
/// as tall as the picture is, with or without one. The picture is held in from the selection's top, bottom and trailing
/// edges by `inset`, and the text from its leading edge by `textInset`: the room the text has above and below it.
private struct NoteRow: View {
    /// The selection is drawn this far inside the row's own edges at the sides, so the insets are measured from it.
    private static let selectionMargin: CGFloat = 6.5
    private static let inset: CGFloat = 4
    private static let textInset: CGFloat = 11.5
    static let insets = EdgeInsets(top: inset, leading: textInset - selectionMargin, bottom: inset, trailing: inset - selectionMargin)

    @Environment(VaultStore.self) private var store
    @Environment(\.typography) private var typography
    let note: NoteRecord

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Label { Text(note.title).lineLimit(1) } icon: { if store.isPinned(note.id) { Image(systemName: "pin.fill") } }
                    .labelStyle(.titleAndIcon)
                    .font(typography.font(.listTitle))
                HStack(spacing: 6) {
                    Text(store.sort.date(of: note), format: .dateTime.month(.abbreviated).day().year())
                    if !store.isFolderView && !note.folder.isEmpty { Text(note.folder).lineLimit(1) }
                }
                .font(typography.font(.listDetail))
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let picture = store.index.thumbnailAttachment(for: note.id) { NoteThumbnail(attachment: picture) }
        }
        .frame(height: NoteThumbnail.side)
    }
}

/// What the list shows, as a menu: new note and folder here, and how the notes are sorted.
struct ListHeader: View {
    /// Whether the window's sidebar is shown. When it is not, its button and the traffic lights are in this header's corner, and
    /// the folder's name keeps to their right.
    let sidebarVisible: Bool

    @Environment(VaultStore.self) private var store
    @State private var isHovered = false

    /// From the header's edge to the folder's name: a little, or, with the sidebar hidden, past its button.
    private var leadingInset: CGFloat { sidebarVisible ? 10 : WindowLayout.trafficLightsEnd + HeaderIcon.boxSide + 8 }

    var body: some View {
        @Bindable var store = store
        HStack {
            Menu {
                Button("New Note", systemImage: "square.and.pencil") { store.newNote() }
                Button("New Folder", systemImage: "folder.badge.plus") { store.beginNewFolder(in: store.currentFolder) }
                Divider()
                Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort By", selection: $store.sort) {
                        ForEach(NoteSort.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: store.sidebarSymbol).fontWeight(.regular)   // the name is semibold, its icon is not
                    Text(store.sidebarTitle).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                .font(WindowLayout.headerTitleFont)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(isHovered ? 0.08 : 0)))
            }
            .onHover { isHovered = $0 }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.leading, leadingInset).padding(.trailing, 12)
        .frame(height: WindowLayout.topStripHeight)
    }
}

/// A section's title ("Today", "Previous 7 Days"): a small translucent bubble, which stays at the top as that section scrolls.
private struct SectionBadge: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.thinMaterial, in: Capsule())
            .frame(maxWidth: .infinity, alignment: .leading)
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
        private var observer: NSObjectProtocol?
        private weak var scrollView: NSScrollView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.attach() }   // the list is a sibling, and is not there yet
        }

        deinit { observer.map(NotificationCenter.default.removeObserver) }

        private func attach() {
            guard window != nil, scrollView == nil, let found = coveredList else { return }
            scrollView = found
            found.contentView.postsBoundsChangedNotifications = true
            // titles are pinned as the list scrolls, so what draws behind them is made then
            observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: found.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            }
            hide()
            // the pinned title is made once the list has laid out, with nothing scrolled to announce it
            for delay in [0.2, 0.6, 1.5] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.hide() } }
        }

        func hide() {
            if scrollView == nil { attach() }
            guard let scrollView else { return }
            Self.hideChrome(in: scrollView)
        }

        private static func hideChrome(in view: NSView) {
            for child in view.subviews {
                let name = String(describing: type(of: child))
                if name.contains("Banner") || name.contains("Pocket") {
                    child.isHidden = true
                } else if name.contains("RowSeparator"), view is NSTableRowView, view.superview?.className.contains("Floating") == true {
                    child.isHidden = true   // under the pinned title's row
                } else {
                    hideChrome(in: child)
                }
            }
        }
    }
}
