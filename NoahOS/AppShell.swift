import SwiftUI

/// The window: the sidebar sitting straight on the window's own surface, and, against it, one rounded panel holding the note
/// list and the open note. The surface runs on behind the panel's rounded corners, so the sidebar and the margin around the
/// panel are the same surface, with no line between them.
struct AppShell: View {
    @Environment(WorkspaceStore.self) private var store

    static let sidebarWidths: ClosedRange<Double> = 200...360

    @AppStorage(WindowLayout.sidebarVisible) private var sidebarVisible = true
    @AppStorage(WindowLayout.sidebarWidth) private var sidebarWidth = 230.0

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                SidebarView()
                    .padding(.top, WindowLayout.topStripHeight)
                    .windowDragStrip()      // the sidebar's button and the traffic lights are over it
                    .frame(width: sidebarWidth.clamped(to: Self.sidebarWidths))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            NotePanel(sidebarVisible: sidebarVisible)
                .overlay(alignment: .leading) {
                    // The panel's edge is the sidebar's edge: dragging it resizes the sidebar.
                    if sidebarVisible { ResizeHandle(width: $sidebarWidth, range: Self.sidebarWidths).offset(x: -ResizeHandle.thickness / 2) }
                }
        }
        .animation(WindowLayout.animation, value: sidebarVisible)
        .ignoresSafeArea(.container, edges: .top)   // the window has no toolbar: the top strip is laid out here, not by the system
        .background(WindowSurface().ignoresSafeArea())
        .background(TrafficLights())
        .overlay(alignment: .topLeading) { SidebarToggle(sidebarVisible: $sidebarVisible).ignoresSafeArea(.container, edges: .top) }
        .overlay { if store.isSearchPresented { SearchOverlay() } }
        .focusedSceneValue(\.noteEditor, store.editor)
        .usesAppearanceSetting()
    }
}

/// What the panel is painted with: the theme's paper where it shows (`Typography.showsPaper`), lighter than the window's tinted paper (`WindowSurface`) under and around it, so that its rounded
/// corners show against it; the system's page otherwise.
struct PanelSurface: View {
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if typography.showsPaper(in: colorScheme) { PaperBackground() } else { Surface.panel }
    }
}

/// What the window is painted with, behind the sidebar and around the panel: the theme's paper where it shows (`Typography.showsPaper`), under a warm tint (`WindowTint`) that is what the
/// sidebar is on and what shows round the panel's rounded corners, which are the panel's lighter paper against it; the system's sidebar material otherwise.
struct WindowSurface: View {
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if typography.showsPaper(in: colorScheme) { PaperBackground().overlay(WindowTint()) } else { Surface.window }
    }
}

/// The warm wash over the window's paper (`WindowSurface`): the paper's shadow colour, one even tint, so that the panel's paper, which has none, stands out from it, corners and all.
struct WindowTint: View {
    /// The seam's warm near-black (`PaperCard`), at the strength of the wash.
    private static let tint = Color(red: 47 / 255, green: 31 / 255, blue: 20 / 255).opacity(0.04)

    var body: some View {
        Self.tint.allowsHitTesting(false)
    }
}

/// The window's remembered layout: the `@AppStorage` keys shared between views, and the measures and animation they share.
enum WindowLayout {
    static let sidebarVisible = "sidebarVisible"
    /// Shows the sidebar, where something is to be done in it and it is hidden.
    static func showSidebar() { UserDefaults.standard.set(true, forKey: sidebarVisible) }
    static let sidebarWidth = "sidebarWidth"
    static let noteListWidth = "noteListWidth"
    static let rightSidebarVisible = "rightSidebarVisible"
    static let rightSidebarWidth = "rightSidebarWidth"
    static let rightSidebarTab = "rightSidebarTab"
    static let feedTopic = "feedTopic"

    /// The height of the window's top strip, where the traffic lights are and the headers sit. The window has no toolbar, so this is ours.
    static let topStripHeight: CGFloat = 52
    /// The room between the top strip and the sidebar's header row (its title and buttons, `HeaderIcon.boxSide` tall), which Home's greeting stands level with.
    static let sidebarHeaderTop: CGFloat = 14
    /// How the window's layout changes when a sidebar is shown or hidden: quick, and without overshoot. Views animate their own
    /// layout with it, by the sidebar's flag, because a flag kept in `@AppStorage` reaches them after the transaction that
    /// changed it is over, so an animation wrapped around the change is lost.
    static let animation = Animation.snappy(duration: 0.2, extraBounce: 0)

    /// Where the traffic lights end, and the sidebar's button starts (see `TrafficLights`).
    static let trafficLightsEnd: CGFloat = 94
}

/// The button that shows and hides the sidebar, in the window's top left beside the traffic lights. Drawn here and not as a
/// toolbar item, which lights up under the pointer.
private struct SidebarToggle: View {
    @Binding var sidebarVisible: Bool

    var body: some View {
        HeaderIconButton(title: "Toggle Sidebar", systemImage: "sidebar.left", help: "Show or hide the sidebar") { sidebarVisible.toggle() }
            .padding(.leading, WindowLayout.trafficLightsEnd)
            .frame(height: WindowLayout.topStripHeight)
    }
}

/// An invisible strip that resizes what sits beside it: dragging away from it makes that wider. By default it is what sits to
/// its left (dragging right makes it wider); `resizesTrailing` is for what sits to its right.
struct ResizeHandle: View {
    static let thickness: CGFloat = 9

    @Binding var width: Double
    let range: ClosedRange<Double>
    var resizesTrailing = false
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
                    width = (start + (resizesTrailing ? -drag.translation.width : drag.translation.width)).clamped(to: range)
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
    static let panel = Color(nsColor: Palette.page)
    /// The colour the panel is, where something is laid over it to fade into it: the theme's paper, or the system's page.
    static func panelColor(paper: Bool) -> Color { paper ? PaperBackground.base : panel }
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

/// Puts the window's traffic lights where the headers are: centred in the top strip, 20 points in from the left, so that the
/// sidebar's title lines up with them. A window without a toolbar draws them higher, and AppKit puts them back whenever the
/// window is laid out again (the title bar is, whenever the title changes, which it does with the folder), so they are placed again at once after
/// each of those: as the title is set, in the layout pass of a move AppKit makes some other time, and on the window's own changes. A frame drawn
/// with them where AppKit put them shows them flashing up and back down (`-devTrafficLights`).
struct TrafficLights: NSViewRepresentable {
    static let leftInset: CGFloat = 20

    func makeNSView(context: Context) -> NSView { Anchor() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Anchor: NSView {
        private var observers: [NSObjectProtocol] = []
        private var titleObservation: NSKeyValueObservation?
        private var spacing: CGFloat?       // between the buttons, as AppKit first laid them out
        private var isPlacing = false       // moving a button posts a frame notification, which comes back here

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            titleObservation = nil
            guard let window else { return }
            let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification,
                                              NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification]
            observers = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                }
            }
            // and whenever AppKit moves a button itself, which it does after layouts nothing above announces
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type) else { continue }
                button.postsFrameChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: button, queue: .main) { [weak self] _ in
                    // not placed here, inside AppKit's own move (the last of the three is moved within a call that undoes what is done to it), but in the layout
                    // pass this is part of, which is after AppKit has finished moving them and before the window is drawn
                    MainActor.assumeIsolated { self?.needsLayout = true }
                })
            }
            // AppKit lays the title bar out inside the call that sets the title: undone as soon as it returns, so that nothing is drawn between
            titleObservation = window.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.place() } }
            place()
            DispatchQueue.main.async { [weak self] in self?.place() }   // after the first layout, which would undo it
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func layout() {
            super.layout()
            place()
        }

        private func place() {
            guard !isPlacing, let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let mini = window.standardWindowButton(.miniaturizeButton),
                  let zoom = window.standardWindowButton(.zoomButton),
                  let titlebar = close.superview else { return }
            isPlacing = true
            defer { isPlacing = false }
            let spacing = self.spacing ?? mini.frame.minX - close.frame.minX
            self.spacing = spacing
            // AppKit can move a button again while one is being placed (and what it says of that is not heard, `isPlacing`), so they are looked at again
            // until none is moved: a frame is never drawn with one of them where AppKit put it
            for _ in 0..<4 {
                var moved = false
                for (index, button) in [close, mini, zoom].enumerated() {
                    // the title bar view is at the top of the window, and its origin is at its bottom left
                    let y = titlebar.bounds.height - WindowLayout.topStripHeight / 2 - button.frame.height / 2
                    let origin = NSPoint(x: TrafficLights.leftInset + CGFloat(index) * spacing, y: y)
                    if button.frame.origin != origin { button.setFrameOrigin(origin); moved = true }   // only when it moved: no loop with the notification
                }
                if !moved { break }
            }
        }
    }
}

/// The note the focused window is editing, for the menus: the main window's open note, or a note window's.
extension FocusedValues {
    @Entry var noteEditor: NoteEditor?
}

/// How the person has the app dressed, for a window to lay itself out with: the type scale (its size is this Mac's own, its typefaces the workspace's theme), the text typeface every view that names no font of its own is set in (`Typography.screenFont`, as on the phone), and whether links are chips.
private struct AppearanceSetting: ViewModifier {
    @AppStorage(Typography.storageKey) private var baseSize = Double(Typography.defaultBase)
    @Environment(WorkspaceStore.self) private var store

    func body(content: Content) -> some View {
        let typography = Typography(base: CGFloat(baseSize), theme: store.state.theme)
        return content
            .environment(\.typography, typography)
            .environment(\.showsLinkChips, store.state.linkChips)
            .font(typography.screenFont)
    }
}

extension View {
    func usesAppearanceSetting() -> some View { modifier(AppearanceSetting()) }
}
