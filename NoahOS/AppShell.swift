import SwiftUI

/// The window: the sidebar sitting straight on the window's own surface, and, against it, one rounded panel holding the note
/// list and the open note. The surface runs on behind the panel's rounded corners, so the sidebar and the margin around the
/// panel are the same surface, with no line between them.
struct AppShell: View {
    static let sidebarWidths: ClosedRange<Double> = 200...360

    @AppStorage(WindowLayout.sidebarVisible) private var sidebarVisible = true
    @AppStorage(WindowLayout.sidebarWidth) private var sidebarWidth = 230.0

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView()
                    .frame(width: sidebarWidth.clamped(to: Self.sidebarWidths))
                    .transition(.move(edge: .leading))
            }
            NotePanel()
                .overlay(alignment: .leading) {
                    // The panel's edge is the sidebar's edge: dragging it resizes the sidebar.
                    if sidebarVisible { ResizeHandle(width: $sidebarWidth, range: Self.sidebarWidths).offset(x: -ResizeHandle.thickness / 2) }
                }
        }
        .background(Surface.window.ignoresSafeArea())
        .overlay(alignment: .topLeading) { WindowHeader(sidebarVisible: $sidebarVisible).ignoresSafeArea(.container, edges: .top) }
    }
}

/// The window's remembered layout: the `@AppStorage` keys shared between views and the one way to show or hide the sidebar.
enum WindowLayout {
    static let sidebarVisible = "sidebarVisible"
    static let sidebarWidth = "sidebarWidth"
    static let noteListWidth = "noteListWidth"
    static let showInspector = "showInspector"

    static func toggleSidebar(_ visible: Binding<Bool>) { withAnimation(.snappy) { visible.wrappedValue.toggle() } }
}

/// The sidebar button and the title of what the list shows, in the window's top left beside the traffic lights. Drawn here
/// and not as toolbar items, which light up under the pointer.
private struct WindowHeader: View {
    /// The window's own measures, which the system does not hand to a view: the toolbar's height and where the traffic lights end.
    private static let toolbarHeight: CGFloat = 52
    private static let trafficLightsInset: CGFloat = 82

    @Environment(VaultStore.self) private var store
    @Binding var sidebarVisible: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button { WindowLayout.toggleSidebar($sidebarVisible) } label: {
                Image(systemName: "sidebar.left").font(.system(size: 15)).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show or hide the sidebar")
            .accessibilityLabel("Toggle Sidebar")
            VStack(alignment: .leading, spacing: 0) {
                Text(store.sidebarTitle).font(.system(size: 13, weight: .bold))
                Text("\(store.noteCount) notes").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .allowsHitTesting(false)
        }
        .padding(.leading, Self.trafficLightsInset)
        .frame(height: Self.toolbarHeight)
    }
}

/// An invisible strip that resizes what sits to its left: dragging right makes it wider.
struct ResizeHandle: View {
    static let thickness: CGFloat = 9

    @Binding var width: Double
    let range: ClosedRange<Double>
    @State private var dragStart: Double?

    var body: some View {
        Color.clear
            .frame(width: Self.thickness)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragStart ?? width.clamped(to: range)
                    dragStart = start
                    width = (start + drag.translation.width).clamped(to: range)
                }
                .onEnded { _ in dragStart = nil })
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}

/// The two surfaces of the window, in one place.
enum Surface {
    /// What the note list and the note are on.
    static let panel = Color(nsColor: .textBackgroundColor)
    /// The window itself, behind the sidebar and around the panel: the system's sidebar material, which blurs what is behind
    /// the window, with the window colour over it so that only a little of what is behind shows through.
    static var window: some View { WindowMaterial().overlay(Color(nsColor: .windowBackgroundColor).opacity(0.55)) }
}

/// The sidebar material, blending with whatever is behind the window (SwiftUI's own materials only blend within the window).
private struct WindowMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
