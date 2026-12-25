import SwiftUI

/// A note in a window of its own: the note's column of the main window and nothing else, with the formatting controls in the top
/// strip, beside the traffic lights. Its editor is the store's (`VaultStore+Windows`), found by the window's token; the window
/// closes when its note is trashed or the vault changes, and goes on showing it when it is renamed or moved.
struct NoteWindow: View {
    static let id = "note"

    let token: UUID

    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let editor = store.windowEditors[token]
        Group {
            if let editor {
                NoteEditorScreen(editor: editor)
                    .id(ObjectIdentifier(editor))   // a renamed note is the same editor: its text view stays bound
            } else {
                Color.clear   // closing (its note is gone, or this is a window left from the last run)
            }
        }
        .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.panel.ignoresSafeArea())
        .overlay(alignment: .top) {
            // What scrolls up under the top strip blurs and fades into the note, as it does in the main window.
            TopStripBlur()
                .overlay { LinearGradient(colors: [Surface.panel, Surface.panel.opacity(0)], startPoint: .top, endPoint: .bottom) }
                .frame(height: WindowLayout.topStripHeight)
                .allowsHitTesting(false)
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
        .showsVaultMessages(of: store)
        .usesTypographySetting()
        .onChange(of: editor == nil, initial: true) { _, gone in if gone { dismiss() } }
        .onDisappear { store.closeWindow(token) }
    }
}
