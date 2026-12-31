import SwiftUI
import UIKit

/// One note, edited: styled as the Mac shows it, saved as it is typed, and kept safe the way the Mac keeps it (`NoteFileSession`: nothing
/// is overwritten that the person has not seen, and edits that cannot go in the note go to a copy beside it). Opening a note that is only
/// in iCloud downloads it first and says so. When the note changes on disk (another device, or iCloud) and has no unsaved edits it is read
/// again; with unsaved edits it is left, and the person is told.
struct NoteEditorScreen: View {
    @Environment(PhoneWorkspace.self) private var workspace
    let note: NoteRecord
    /// The screen's own title, as large as the other screens' and scrolling with the text, in place of the note's name, which is not shown or edited, with the text in
    /// line with it (the Scratchpad's); nil shows the note with its name above its text.
    var screenTitle: String?

    var body: some View {
        // the screen is the same one through a rename or a move of the note: its text, caret, undo and session stay (`OpenReaders`)
        let key = workspace.readers.key(of: note.id)
        NoteReader(note: note, screenTitle: screenTitle, key: key).id(key)
    }
}

private struct NoteReader: View {
    @Environment(PhoneWorkspace.self) private var workspace
    @Environment(PhoneNavigation.self) private var navigation
    @Environment(\.scenePhase) private var scenePhase
    let note: NoteRecord
    let screenTitle: String?
    let key: UUID
    @State private var session: NoteFileSession?
    @State private var formatting = FormattingSession()
    @State private var downloading = false
    @State private var failure: String?
    /// A picture whose Delete was chosen, until it is answered (`confirmingDeletion`).
    @State private var pictureToDelete: PictureDeletion?
    /// The note was just made: the caret goes in it once it is shown.
    @State private var focusOnLoad = false
    /// …in the title, not the text, where the note has no name yet (`WorkspaceCore.blankNotes`).
    @State private var focusTitleOnLoad = false

    var body: some View {
        Group {
            if let failure {
                UnreadableNoteView(reason: failure, systemImage: "exclamationmark.icloud")
            } else if let session, session.status != .loading {
                if session.status == .failed {
                    UnreadableNoteView()
                } else {
                    NoteTextView(title: screenTitle.map { .screen($0) } ?? .note(workspace.displayedTitle(of: note.id)), session: session, formatting: formatting,
                                 embeds: workspace.embedSource(forNoteIn: note.folder),
                                 focusOnLoad: focusOnLoad, focusTitleOnLoad: focusTitleOnLoad, folds: workspace.state.foldedHeadings(in: note.id), foldsChanged: { workspace.setFolds($0, in: note.id) },
                                 openLink: { if let id = workspace.follow($0, from: note) { navigation.show(id, in: workspace) } },
                                 askToDeletePicture: { pictureToDelete = $0 }, notice: { workspace.addNotice($0) }, rename: { workspace.rename(note.id, to: $0) })
                        .ignoresSafeArea([.container, .keyboard])   // the text scrolls under the bars, the home indicator and the keyboard with its bar, as in Apple Notes
                        .safeAreaInset(edge: .bottom, spacing: 0) { status(of: session) }
                        .noteSessionAlerts(session)
                }
            } else {
                ProgressView(downloading ? "Downloading from iCloud…" : "Opening…")
            }
        }
        .paperPage()      // the text view paints nothing of its own: the paper is under it
        .navigationBarTitleDisplayMode(.inline)
        .confirmingDeletion(of: $pictureToDelete, kind: .picture, named: \.name) { $0.remove() }
        .toolbar {
            SearchToolbarItem()
            if let session, session.status == .ready { ToolbarItem(placement: .topBarTrailing) { noteMenu.barIcon() } }
        }
        .endsEditingWhenLeaving()
        .task { await open() }
        .task(id: Version(note)) { await session?.diskMayHaveChanged(indexHolds: note.stamp) }   // the index saw the file change
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveNow() } }
        .onDisappear {
            session?.close()
            workspace.discardIfBlank(workspace.readers.id(of: key) ?? note.id)      // a note made and left with no name and nothing in it
            workspace.readers.closed(key: key)
            session = nil      // the text view, and the session it is bound to, are made again if the screen comes back (`.task`)
        }
    }

    /// The note's menu (`NoteMenuItems`, which the notes in a list have too), made on the text as it is typed. (Adding and removing a single
    /// property are done in the properties box, which the phone does not edit.)
    private var noteMenu: some View {
        Menu("Note", systemImage: "ellipsis") {
            NoteMenuItems(propertiesChange: formatting.propertiesChange,
                          destinations: workspace.folderTree.destinations(forMovingNoteIn: note.folder, inbox: workspace.state.inbox), move: { workspace.moveNote(note.id, into: $0) },
                          cleanUp: { if let message = formatting.cleanUpFormatting(noteID: note.id) { workspace.addNotice(message) } }, changeProperties: formatting.perform,
                          exportPDF: { workspace.exportPDF(of: workspace.readers.id(of: key) ?? note.id) })
        }
    }

    /// Why the note cannot be typed in, or that it changed under the person's edits.
    @ViewBuilder private func status(of session: NoteFileSession) -> some View {
        if case .readOnly(let why) = session.status {
            Label(why, systemImage: "lock").themedFont(.footnote).foregroundStyle(.secondary).padding(8)
        } else if session.changedOnDisk {
            Label("This note changed on disk. Saving will ask which version to keep.", systemImage: "exclamationmark.triangle")
                .themedFont(.footnote).foregroundStyle(.secondary).padding(8)
        }
    }

    /// What identifies the note's bytes: a different one means the note may have been changed by something else.
    private struct Version: Hashable {
        let id: String, modified: Date, byteCount: Int, isAway: Bool
        init(_ note: NoteRecord) { id = note.id; modified = note.modified; byteCount = note.byteCount; isAway = note.contentSkipped }
    }

    private func open() async {
        guard let root = workspace.workspaceURL else { return }
        do {
            // a note being made has no file until it is made, and one being renamed is not yet where it is shown: where it is now is read once they are done
            let id = workspace.readers.id(of: key) ?? note.id
            await workspace.noteOperations.settled(id)
            let first = root.appendingPathComponent(workspace.readers.id(of: key) ?? id)
            if ICloudFile.availability(of: first) != .local {
                downloading = true
                try await ICloudFile.download(first)
                workspace.reload()      // it is on the device now: the list stops marking it
            }
            try Task.checkCancellation()      // the note was left while it was made, renamed or downloaded: no session is opened on a screen that has gone
            let file = root.appendingPathComponent(workspace.readers.id(of: key) ?? id)
            let opened = NoteFileSession(url: file, permissionMessage:
                "NoahOS does not have permission to change files in this folder. Choose the workspace folder again from the menu on the folders screen.") { workspace.addNotice($0) }
            #if DEBUG
            opened.useLaunchVersions()
            #endif
            session = opened
            let current = workspace.readers.id(of: key) ?? note.id
            opened.didEdit = { workspace.noteWasEdited(workspace.readers.id(of: key) ?? current) }
            opened.didSave = { workspace.reconcile([workspace.readers.id(of: key) ?? current]) }      // the index takes up what was written, without a scan, as the Mac's does
            focusTitleOnLoad = workspace.blankNotes.contains(current)
            workspace.readers.opened(opened, key: key, of: current)
            if workspace.noteToFocus == current { workspace.noteToFocus = nil; focusOnLoad = true }
            opened.load(seededWith: workspace.index.texts[current])      // what the index holds is shown at once, and the file read to confirm it
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    /// The app is leaving the front: what was typed is saved before it can be suspended.
    private func saveNow() {
        guard let session else { return }
        BackgroundWork.keepRunning("save note") { await session.save() }
    }
}
