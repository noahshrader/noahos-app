import SwiftUI

/// A note in a window of its own: the note's column of the main window and nothing else, with the formatting controls in the top
/// strip, beside the traffic lights. Its editor is the store's (`WorkspaceStore+Windows`), found by the window's token; the window
/// closes when its note is trashed or the workspace changes, and goes on showing it when it is renamed or moved. A window left open when the app quit comes back with it
/// (`WorkspaceStore.reopenWindows`; one macOS brings back itself keeps its token, and `restoreWindow` gives it its note again; a second window for a token closes, `claimWindow`).
struct NoteWindow: View {
    static let id = "note"
    /// The narrowest the window goes, and the width a new one opens at.
    static let minWidth: CGFloat = 520

    let token: UUID

    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// This window, as the store tells it from another showing the same token (`claimWindow`); it shows the note once it has the token.
    @State private var window = UUID()
    @State private var hasToken = false

    var body: some View {
        let editor = hasToken ? store.windowEditors[token] : nil
        Group {
            if let editor {
                NoteEditorPane(editor: editor)
                    .id(ObjectIdentifier(editor))   // a renamed note is the same editor: its text view stays bound
            } else {
                Color.clear   // closing (its note is gone, or this is a window left from the last run that has no note to come back to)
            }
        }
        .frame(minWidth: Self.minWidth, maxWidth: .infinity, maxHeight: .infinity)
        .background(PanelSurface().ignoresSafeArea())
        .overlay(alignment: .top) {
            // What scrolls up under the top strip blurs and fades into the note, as it does in the main window.
            TopStripFade()
        }
        .windowDragStrip()      // under the header that follows
        .overlay(alignment: .topLeading) {
            DetailToolbar(editor: editor)
                .padding(.leading, WindowLayout.trafficLightsEnd - TrafficLights.leftInset)   // past the traffic lights
        }
        .ignoresSafeArea(.container, edges: .top)   // no toolbar: the top strip is laid out here
        .background(TrafficLights())
        .navigationTitle(editor?.title ?? "")
        .focusedSceneValue(\.noteEditor, editor)
        .showsWorkspaceMessages(of: store)
        .usesAppearanceSetting()
        .task {
            hasToken = store.claimWindow(token, as: window) && store.restoreWindow(token)
            if !hasToken { dismiss() }      // another window has the note, or there is none to show
        }
        .onChange(of: editor == nil) { _, gone in if gone { dismiss() } }
        .onDisappear { store.releaseWindow(token, as: window) }
    }
}
