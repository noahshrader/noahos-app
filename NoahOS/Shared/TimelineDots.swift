import SwiftUI

/// The Timeline: the stretches of the person's life, one dot for each about five years, in a row: a ring that fills as the day passes through it, and solid
/// once it is behind (`TimelineLife`).
struct TimelineDots: View {
    let markers: [TimelineLifeMarker]

    private static let side: CGFloat = 7, ring: CGFloat = 1.5, spacing: CGFloat = 4.5

    var body: some View {
        HStack(spacing: Self.spacing) {
            ForEach(markers.indices, id: \.self) { index in dot(markers[index]) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lifetime progress in five-year intervals")
    }

    private func dot(_ marker: TimelineLifeMarker) -> some View {
        ZStack {
            if marker.isComplete {
                Circle().fill(Color.primary)
            } else {
                Circle().stroke(Color.secondary.opacity(0.58), lineWidth: Self.ring)
                Circle().trim(from: 0, to: marker.progress).stroke(Color.primary, lineWidth: Self.ring).rotationEffect(.degrees(-90))
            }
        }
        .frame(width: Self.side, height: Self.side)
        .scaleEffect(marker.isCurrent ? 1.08 : 1)
        .opacity(0.95)
        .help(marker.label)
        .accessibilityElement()
        .accessibilityLabel(marker.label)
    }
}
