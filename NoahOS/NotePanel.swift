import SwiftUI

/// The note list and the open note, together on one panel with rounded leading corners, divided by a single line that can be
/// dragged to give the list more or less room. The panel runs to the top and bottom of the window, behind the toolbar.
struct NotePanel: View {
    static let cornerRadius: CGFloat = 20
    static let listWidths: ClosedRange<Double> = 240...420

    @AppStorage(WindowLayout.noteListWidth) private var listWidth = 300.0
    private var listColumnWidth: CGFloat { listWidth.clamped(to: Self.listWidths) }

    /// How far the hairline fades out over, at the top and bottom, so that it never meets the window's own edge line.
    private static let edgeFade: CGFloat = 10

    var body: some View {
        HStack(spacing: 0) {
            NoteListView()   // runs up behind the header, and keeps its first note clear of it
                .frame(width: listColumnWidth)
            Rectangle().fill(.separator).frame(width: 1)
                .overlay { ResizeHandle(width: $listWidth, range: Self.listWidths) }
            NoteDetailView()   // runs up behind the header too, and starts below it
                .frame(maxWidth: .infinity)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, bottomLeadingRadius: Self.cornerRadius))   // what scrolls past the corners
        .background {
            UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, bottomLeadingRadius: Self.cornerRadius)
                .fill(Surface.panel)
        }
        .overlay(alignment: .top) {
            // What scrolls up under the top strip, in both columns, blurs and fades into the panel, the way it does in ChatGPT.
            TopStripBlur()
                .overlay { LinearGradient(colors: [Surface.panel, Surface.panel.opacity(0)], startPoint: .top, endPoint: .bottom) }
                .frame(height: WindowLayout.topStripHeight)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius))   // overlays are not clipped with the panel
                .allowsHitTesting(false)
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
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            // The right column's header, over the note: from where its column starts (the list and the divider before it).
            DetailToolbar()
                .padding(.leading, listColumnWidth + 1)
        }
        .overlay(alignment: .topLeading) {
            // In the window's top strip, over the list. An overlay, because the system draws a band over scroll views that
            // reach up under the toolbar, and it would hide a header laid out as part of the list.
            ListHeader()
                .frame(width: listColumnWidth)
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
