import SwiftUI

/// The note list and the open note, together on one panel with rounded leading corners, divided by a single line that can be
/// dragged to give the list more or less room. The panel runs to the top and bottom of the window, behind the toolbar.
struct NotePanel: View {
    static let cornerRadius: CGFloat = 20
    static let listWidths: ClosedRange<Double> = 240...420

    @AppStorage(WindowLayout.noteListWidth) private var listWidth = 300.0

    /// How far the hairline fades out over, at the top and bottom, so that it never meets the window's own edge line.
    private static let edgeFade: CGFloat = 10

    var body: some View {
        HStack(spacing: 0) {
            NoteListView()   // runs up behind the header, and keeps its first note clear of it
                .frame(width: listWidth.clamped(to: Self.listWidths))
            Rectangle().fill(.separator).frame(width: 1)
                .overlay { ResizeHandle(width: $listWidth, range: Self.listWidths) }
            NoteDetailView()
                .padding(.top, WindowLayout.topStripHeight)   // below the headers, which are overlays
                .frame(maxWidth: .infinity)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: Self.cornerRadius))   // what scrolls past the bottom corner
        .background {
            UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius, bottomLeadingRadius: Self.cornerRadius)
                .fill(Surface.panel)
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
        .overlay(alignment: .top) {
            // What scrolls up under the top strip fades out into the panel, the way a header does in ChatGPT.
            LinearGradient(colors: [Surface.panel, Surface.panel.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: WindowLayout.topStripHeight)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.cornerRadius))
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            FormatButton()
                .padding(.trailing, 14)
                .frame(height: WindowLayout.topStripHeight)
        }
        .overlay(alignment: .topLeading) {
            // In the window's top strip, over the list. An overlay, because the system draws a band over scroll views that
            // reach up under the toolbar, and it would hide a header laid out as part of the list.
            ListHeader()
                .frame(width: listWidth.clamped(to: Self.listWidths))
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
