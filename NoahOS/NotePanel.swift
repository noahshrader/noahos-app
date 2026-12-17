import SwiftUI

/// The note list and the open note, together on one panel with rounded leading corners, divided by a single line that can be
/// dragged to give the list more or less room. The panel runs to the top and bottom of the window, behind the toolbar.
struct NotePanel: View {
    static let cornerRadius: CGFloat = 20
    static let listWidths: ClosedRange<Double> = 240...420

    @Environment(VaultStore.self) private var store
    @AppStorage(WindowLayout.noteListWidth) private var listWidth = 300.0
    @AppStorage(WindowLayout.showInspector) private var showInspector = false

    /// How far the hairline fades out over, at the top and bottom, so that it never meets the window's own edge line.
    private static let edgeFade: CGFloat = 10

    var body: some View {
        HStack(spacing: 0) {
            NoteListView()
                .frame(width: listWidth.clamped(to: Self.listWidths))
            Rectangle().fill(.separator).frame(width: 1)
                .overlay { ResizeHandle(width: $listWidth, range: Self.listWidths) }
            NoteDetailView()
                .frame(maxWidth: .infinity)
            if showInspector, let editor = store.editor {
                Rectangle().fill(.separator).frame(width: 1)
                NoteInspector(noteID: editor.noteID, embeds: editor.embeds)
                    .frame(width: 260)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.cornerRadius))   // what scrolls past the bottom corner
        .background {
            UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, bottomLeadingRadius: Self.cornerRadius)
                .fill(Surface.panel)
                .ignoresSafeArea(.container, edges: [.top, .bottom])
        }
        .overlay {
            // The hairline along the panel's leading edge, round both corners and down the side, drawn over the content.
            LeadingEdge(radius: Self.cornerRadius).stroke(.separator, lineWidth: 0.5)
                .mask {   // two hairlines laid over each other, this one and the window's edge, would show darker
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.edgeFade)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.edgeFade)
                    }
                }
                .ignoresSafeArea(.container, edges: [.top, .bottom])
                .allowsHitTesting(false)
        }
    }
}

/// The panel's leading edge: in along the top, round the top corner, down the side and round the bottom corner.
private struct LeadingEdge: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = radius, x = rect.minX + 0.25   // half the line's width inside, so the hairline is not cut off
        var path = Path()
        path.move(to: CGPoint(x: x + r, y: rect.minY + 0.25))
        path.addArc(center: CGPoint(x: x + r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
        path.addLine(to: CGPoint(x: x, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: x + r, y: rect.maxY - r), radius: r, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        return path
    }
}
