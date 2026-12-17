import SwiftUI

/// The column at the right of the note panel, opened from the header's right sidebar button. Its content is still to come.
struct RightSidebarView: View {
    var body: some View {
        Text("Right Sidebar")
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, WindowLayout.topStripHeight)   // below the header, which the panel lays over the top strip
    }
}
