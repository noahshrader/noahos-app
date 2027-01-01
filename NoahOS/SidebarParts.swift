import SwiftUI

/// What only the Mac's right sidebar needs of its own (the pieces all the views are made of are in `SidebarComponents`).

extension View {
    /// Starts what scrolls on the line the sidebar's header ("NoahOS") is on, below the window's top strip and its room under it (`WindowLayout.sidebarHeaderTop`), over a fade as tall as both: what
    /// scrolls up passes under the strip and the header laid over it, blurred and faded more the higher it goes.
    func belowTopStrip() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: WindowLayout.topStripHeight + WindowLayout.sidebarHeaderTop)
                .background { TopStripFade(height: nil) }
        }
    }
}
