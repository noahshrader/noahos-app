import SwiftUI

/// How the development plan ranks its areas of improvement, as a chart: a slice for each, the first ranked beginning at the top and
/// the rest following round, each reaching out as far as its weight. The number in a slice is its rank. Hovering a slice names it.
struct PriorityChart: View {
    /// A chart of fewer areas than this says nothing.
    static let minimumAreas = 3
    private static let side: CGFloat = 220

    /// Ranked, the first priority first.
    let areas: [GoalsDashboard.Area]
    @Environment(\.typography) private var typography
    @State private var hovered: String?

    var body: some View {
        let maxWeight = CGFloat(max(areas.map(\.weight).max() ?? 1, 1))
        let rings = max(3, min(Int(maxWeight), 5))
        let slice = 2 * Double.pi / Double(max(areas.count, 1))
        let radius = Self.side / 2
        ZStack {
            ForEach(1...rings, id: \.self) { ring in
                Circle().stroke(Color.primary.opacity(Palette.Fill.strong), lineWidth: 1).frame(width: Self.side * CGFloat(ring) / CGFloat(rings))
            }
            ForEach(Array(areas.enumerated()), id: \.element.id) { index, area in
                let start = -Double.pi / 2 + Double(index) * slice
                let reach = radius * CGFloat(area.weight) / maxWeight
                let wedge = SliceShape(start: start, end: start + slice, radius: reach)
                wedge.fill(Color.accentColor.opacity(hovered == area.id ? 0.55 : 0.3))
                    .overlay { wedge.stroke(Color.accentColor, lineWidth: 1) }
                    .contentShape(wedge)
                    .onHover { inside in hovered = inside ? area.id : (hovered == area.id ? nil : hovered) }
                    .help("\(area.area)\nRank \(area.placement) · Weight \(area.weight)")
                Text("\(area.placement)")
                    .font(typography.font(.listDetail).weight(.semibold))
                    .position(x: radius + cos(start + slice / 2) * reach * 0.62, y: radius + sin(start + slice / 2) * reach * 0.62)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Areas of improvement by rank: " + areas.map { "\($0.placement), \($0.area)" }.joined(separator: "; "))
    }
}

/// A wedge from the centre of its frame, out to `radius`, between two angles (in radians, clockwise from the right).
private struct SliceShape: Shape {
    let start: Double
    let end: Double
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        path.move(to: centre)
        path.addArc(center: centre, radius: radius, startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        path.closeSubpath()
        return path
    }
}
