import SwiftUI

/// The Notes tab: the planner's cards, the vault's folders, the planner's first (`PinnedFolder`; the inbox's is the Inbox tab's), and its tags.
struct VaultSplitView: View {
    @Environment(PhoneVault.self) private var vault

    var body: some View {
        @Bindable var vault = vault
        FolderBrowser(roots: vault.sidebarFolders.others, pinned: vault.sidebarFolders.pinned, tags: vault.index.tags, folder: $vault.sidebarSelection, steps: $vault.sidebarSteps, note: $vault.noteSelection, groups: vault.noteGroups)
    }
}

/// The Notes tab's screens: the vault's folders and tags, then the notes of the one chosen, then the note: three columns on an iPad, a stack of
/// three screens on an iPhone. A folder opened from the notes of another is one more screen, slid to as the others are, with the way back to the
/// one it was opened from.
struct FolderBrowser: View {
    @Environment(PhoneVault.self) private var vault
    /// The folders it lists, and the tags.
    let roots: [FolderNode]
    let pinned: [PinnedFolder]
    let tags: [TagCount]
    /// What is chosen: the folder (or tag) whose notes are listed, and the note open.
    @Binding var folder: SidebarItem?
    /// The folders opened from its notes, one inside the other (`PhoneVault.sidebarSteps`).
    @Binding var steps: [String]
    @Binding var note: String?
    /// The chosen folder's notes in their groups.
    let groups: [NoteGroup]
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FolderSidebar(roots: roots, pinned: pinned, tags: tags, open: { folder = $0; column = .content })
        } content: {
            NavigationStack(path: $steps) {
                NoteListScreen(place: folder, groups: groups, childFolders: vault.folderTree.children(of: folder),
                               openFolder: { steps.append($0) }, selection: $note)
                    .navigationDestination(for: String.self) { path in
                        FolderNotes(place: .folder(path), open: { steps.append($0) }, note: $note)
                    }
            }
        } detail: {
            NoteDetail(id: note)
        }
        .showingDetail(of: $note, in: $column, otherwise: .content)
        #if DEBUG
        .task { if LaunchArguments.value(after: "-devFolder") != nil { column = .content } }      // `-devFolder` shows the folder's notes, not the list of folders
        #endif
        .task(id: vault.index.notes.count) {
            // a vault with no folders has no sidebar worth showing: go straight to its notes (not away from a note that is open: that is the detail's)
            if note == nil, vault.folderTree.isEmpty, folder == .allNotes { column = .content }
        }
    }
}

extension View {
    /// Keeps a split view's compact column and its open note together (`ShowingDetail`).
    func showingDetail(of note: Binding<String?>, in column: Binding<NavigationSplitViewColumn>, otherwise list: NavigationSplitViewColumn) -> some View {
        modifier(ShowingDetail(note: note, column: column, list: list))
    }
}

/// A note is open exactly while its screen is shown: `note` (what is open) and `column` (what is on the screen) are kept in step, so that every choice of a note is a change, and
/// no note is on the screen that nobody chose.
/// - A note chosen (a tap, one chosen before the tab was shown, or one opened from elsewhere, a link or a search) shows the detail.
/// - A note that is closed (deleted, moved, or let go of by the list) leaves the screen that held it, which would otherwise stay, and a folder opened from the list would come up
///   as an empty "No note selected": `list` is the column then.
/// - The detail left by the person (the back button, or a swipe) closes the note, in a stack. On an iPad's columns the detail is always there, and the note stays open when a folder is chosen.
private struct ShowingDetail: ViewModifier {
    @Binding var note: String?
    @Binding var column: NavigationSplitViewColumn
    let list: NavigationSplitViewColumn
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .onAppear { if note != nil { column = .detail } }
            .onChange(of: note) { _, id in
                if id != nil { column = .detail } else if column == .detail { column = list }
            }
            .onChange(of: column) { _, shown in
                if shown != .detail, sizeClass == .compact { note = nil }
            }
    }
}

/// The note open in a tab's reader, or a prompt to choose one.
struct NoteDetail: View {
    @Environment(PhoneVault.self) private var vault
    let id: String?

    var body: some View {
        if let id, let note = vault.index.notesByID[id] {
            NoteEditorScreen(note: note)
        } else {
            NoNoteSelectedView()
        }
    }
}

/// The planner's cards, then the Notes tab's folders, the planner's first and then the others in the order the vault keeps them, and the tags. (There is no list of every note, as on the Mac.)
private struct FolderSidebar: View {
    @Environment(PhoneVault.self) private var vault
    let roots: [FolderNode]
    let pinned: [PinnedFolder]
    let tags: [TagCount]
    /// Chooses what was tapped and shows its notes.
    let open: (SidebarItem) -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The note of the card tapped, on a phone: slid to from the Notes list itself, so that Back comes straight back to it, and not by way of its folder's notes.
    @State private var cardNote: String?
    /// The part of Progress shown in a sheet (`PlannerProgressCards`).
    @State private var progressPart: GoalsPage.Part?
    /// The folder a new folder is being named in.
    @State private var newFolderParent: String?
    /// The folder being renamed.
    @State private var folderToRename: String?
    /// The folder the person has asked to delete, and has not yet answered the question about.
    @State private var folderToDelete: String?

    /// The planner's cards, above the folders, where there is a planner (`VaultState.plannerFolder`).
    private var cards: AnyView? {
        guard vault.state.plannerFolder != nil else { return nil }
        return AnyView(PlannerProgressCards(day: vault.plannerCardsDay, content: vault.goalsContent, openNote: openCard, open: { progressPart = $0 }))
    }

    /// Opens the note of a card: on a phone over the Notes list (`cardNote`); on an iPad's columns in the note's column, as any note is opened.
    private func openCard(_ id: String) {
        if sizeClass == .compact { cardNote = id } else { vault.open(noteID: id) }
    }

    var body: some View {
        GeometryReader { proxy in
            SidebarList(cards: cards, pinned: pinned, folders: roots, tags: tags, open: open,
                        refresh: { vault.reload() }, bottomInset: proxy.safeAreaInsets.bottom,
                        expanded: vault.savedSidebarExpansion, expansionChanged: vault.saveSidebarExpansion,
                        folderActions: FolderActions(inbox: vault.state.inbox, newNote: { vault.newNote(inFolder: $0) }, newFolder: { newFolderParent = $0 }, rename: { folderToRename = $0 }, move: { vault.moveFolder($0, into: $1) },
                                                     sortFolders: vault.sortFolders, requestDelete: { folderToDelete = $0 }))
                .newFolderAlert(in: $newFolderParent)
                .renameFolderAlert(of: $folderToRename)
                .sheet(item: $progressPart) { PlannerProgressScreen(part: $0) }
                .navigationDestination(item: $cardNote) { NoteDetail(id: $0) }
                .confirmingDeletion(of: $folderToDelete, kind: .folder, named: { FolderPath.name(of: $0) }) { vault.trashFolder($0) }
                .ignoresSafeArea()   // the list runs under the navigation bar (which is how its large title follows it) and the tab bar below
        }
        .navigationTitle("Notes")
        #if DEBUG
        .opensDebugCards(progress: $progressPart) {
            for _ in 0..<50 where vault.plannerCardsDay == nil { try? await Task.sleep(for: .milliseconds(100)) }      // the vault is read first
            if let day = vault.plannerCardsDay { openCard(day.id) }
        }
        #endif
        .toolbar {
            SearchToolbarItem()
            ToolbarItem(placement: .topBarTrailing) {      // right of search
                Button("New Folder", systemImage: VaultMenuAction.newFolder.symbol ?? "folder.badge.plus") { newFolderParent = "" }      // at the top of the vault
            }
        }
    }
}
