import SwiftUI

// The empty and failed states both apps show, said once: the same words, the same icon, Title Case for the title (and a description in sentence case).

/// `ContentUnavailableView`, its title in the theme's heading typeface where the theme sets one (the system draws the title in its own font, which the text around it, in the
/// environment's, does not reach).
struct EmptyState<Description: View, Actions: View>: View {
    @Environment(\.typography) private var typography
    let title: String
    let systemImage: String
    @ViewBuilder var description: Description
    @ViewBuilder var actions: Actions

    var body: some View {
        if let face = typography.theme.face(for: .heading) {
            ContentUnavailableView {
                Label { Text(title).font(Font(face.font(size: PlatformFont.preferredFont(forTextStyle: .title2).pointSize, weight: .bold) as CTFont)) } icon: { Image(systemName: systemImage) }
            } description: { description } actions: { actions }
        } else {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: { description } actions: { actions }
        }
    }
}

extension EmptyState where Actions == EmptyView {
    init(_ title: String, systemImage: String, @ViewBuilder description: () -> Description) {
        self.init(title: title, systemImage: systemImage, description: description, actions: { EmptyView() })
    }
}

extension EmptyState where Description == EmptyView, Actions == EmptyView {
    init(_ title: String, systemImage: String) {
        self.init(title: title, systemImage: systemImage, description: { EmptyView() }, actions: { EmptyView() })
    }
}

struct NoNotesView: View {
    var body: some View { EmptyState("No Notes", systemImage: Notes.symbol) }
}

struct NoNoteSelectedView: View {
    var body: some View { EmptyState("No Note Selected", systemImage: Notes.symbol) }
}

/// A note that could not be opened: `reason` says why when it is known (a download that failed), otherwise it is that the file could not be read.
struct UnreadableNoteView: View {
    var reason: String?
    var systemImage = "exclamationmark.triangle"

    var body: some View {
        EmptyState("Can’t Read This Note", systemImage: systemImage) {
            Text(reason ?? "The file could not be read. If it is stored in iCloud it may not have downloaded yet.")
        }
    }
}
