import SwiftUI

/// What a person is asked to delete, which says what becomes of it.
enum DeletionKind {
    case note, folder, picture

    /// A picture is taken out of a note; its file is not touched.
    private static let pictureConsequence = "It is taken out of the note. The picture’s file stays in the workspace."

    /// What the question says will happen: on the Mac the Trash, on the phone the workspace's own deletion (the system's Recently Deleted for a file
    /// in iCloud Drive).
    fileprivate var consequence: String {
        #if os(macOS)
        switch self {
        case .note: "It goes to the Trash, and can be put back from there."
        case .folder: "The folder and everything in it goes to the Trash, and can be put back from there."
        case .picture: Self.pictureConsequence
        }
        #else
        switch self {
        case .note: "It is deleted from the workspace, on every device."
        case .folder: "The folder and everything in it is deleted from the workspace, on every device."
        case .picture: Self.pictureConsequence
        }
        #endif
    }
}

extension View {
    /// The question that comes before a note, a folder or a picture in a note is deleted, the same wherever it is asked (a swipe, a menu): it is asked when `item`
    /// is set, and `delete` is called with it only if it is answered yes. `name` is what the item is called in the question. It is an alert, a modal
    /// in the middle of the screen with Delete and Cancel, and not a confirmation dialog, which the phone draws as a popover pointing at the row the swipe was on.
    func confirmingDeletion<Item>(of item: Binding<Item?>, kind: DeletionKind, named name: @escaping (Item) -> String,
                                  delete: @escaping (Item) -> Void) -> some View {
        alert(
            item.wrappedValue.map { "Delete “\(name($0))”?" } ?? "",
            isPresented: .isPresent(item),
            presenting: item.wrappedValue
        ) { item in
            Button("Delete", role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(kind.consequence)
        }
    }
}

extension View {
    /// `confirmingDeletion` for a note, with the files only it uses (`WorkspaceIndex.attachmentsOnlyUsed`) offered: when there are any, the question has a box, checked, to delete them
    /// with the note, and is a sheet, since neither platform's alert can hold one; with none it is the alert, as it is for a folder.
    func confirmingNoteDeletion(of note: Binding<NoteRecord?>, in workspace: WorkspaceCore) -> some View {
        modifier(NoteDeletion(note: note, workspace: workspace))
    }
}

private struct NoteDeletion: ViewModifier {
    @Binding var note: NoteRecord?
    let workspace: WorkspaceCore
    /// How many files go with the note asked about, counted once as it is asked (the index loses the note as soon as it is deleted, and every file with it, while
    /// the question is still being put away); nil until it is counted.
    @State private var counted: (note: String, files: Int)?

    func body(content: Content) -> some View {
        let files = counted.flatMap { $0.note == note?.id ? $0.files : nil }
        content
            .onChange(of: note?.id) { _, id in counted = id.map { ($0, workspace.index.attachmentsOnlyUsed(by: $0).count) } }
            .confirmingDeletion(of: shown(files == 0), kind: .note, named: \.title) { workspace.trash($0.id) }
            .sheet(item: shown((files ?? 0) > 0)) { note in
                NoteDeletionSheet(title: note.title, files: files ?? 0) { removingFiles in workspace.trash(note.id, removingAttachments: removingFiles) }
            }
    }

    /// The note asked about, when this is the question that asks.
    private func shown(_ asks: Bool) -> Binding<NoteRecord?> {
        Binding(get: { asks ? note : nil }, set: { note = $0 })
    }
}

private struct NoteDeletionSheet: View {
    let title: String
    let files: Int
    let delete: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removesFiles = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Delete “\(title)”?").themedFont(.headline)
            Text(DeletionKind.note.consequence).fixedSize(horizontal: false, vertical: true)
            Toggle(files == 1 ? "Also delete the file only this note uses" : "Also delete the \(files) files only this note uses", isOn: $removesFiles)
                #if os(macOS)
                .toggleStyle(.checkbox)
                #endif
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) { delete(removesFiles); dismiss() }.keyboardShortcut(.defaultAction).destructiveTint()
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 380)
        #else
        .presentationDetents([.medium])
        .presentationSizing(.fitted)
        #endif
    }
}
