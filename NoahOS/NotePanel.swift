import SwiftUI

/// The note list and the open note (or, for Home, one page in place of both; for the Feed, its topics and the summary of the one chosen) and, when it is shown, the right sidebar, together on one panel with rounded leading corners,
/// divided by single lines that can be dragged to give a column more or less room. The panel runs to the top and bottom of
/// the window, behind the headers.
struct NotePanel: View {
    static let listWidths: ClosedRange<Double> = 240...420
    static let rightSidebarWidths: ClosedRange<Double> = 240...480

    /// Whether the window's sidebar is shown, which the list's header makes room for.
    let sidebarVisible: Bool

    @Environment(WorkspaceStore.self) private var store

    @AppStorage(WindowLayout.noteListWidth) private var listWidth = 300.0
    @AppStorage(WindowLayout.rightSidebarVisible) private var rightSidebarVisible = false
    @AppStorage(WindowLayout.rightSidebarWidth) private var rightSidebarWidth = 300.0
    private var listColumnWidth: CGFloat { listWidth.clamped(to: Self.listWidths) }
    private var rightColumnWidth: CGFloat { rightSidebarWidth.clamped(to: Self.rightSidebarWidths) }

    /// How far the hairline fades out over, at the top and bottom, so that it never meets the window's own edge line.
    private static let edgeFade: CGFloat = 10

    /// A list and what it opens, divided by a line that can be dragged to give the list more or less room.
    @ViewBuilder private func columns(_ list: some View, _ detail: some View) -> some View {
        list.frame(width: listColumnWidth)
        Rectangle().fill(Color(Palette.Line.divider)).frame(width: Palette.Line.width)
            .overlay { ResizeHandle(width: $listWidth, range: Self.listWidths) }
        detail.frame(maxWidth: .infinity)
    }

    var body: some View {
        HStack(spacing: 0) {
            switch store.shownPage {
            case .home?:
                HomePage()      // one column where the note list and the note are
                    .frame(maxWidth: .infinity)
            case .feed?:
                columns(FeedTopicList(), FeedReader())      // the topics, and the summary of the one chosen
            case nil:
                columns(NoteListView(), NoteDetailView())   // both run up behind the header, and keep what they show clear of it
            }
            if rightSidebarVisible {
                HStack(spacing: 0) {
                    Rectangle().fill(Color(Palette.Line.divider)).frame(width: Palette.Line.width)
                        .overlay { ResizeHandle(width: $rightSidebarWidth, range: Self.rightSidebarWidths, resizesTrailing: true) }
                    RightSidebarView()
                        .frame(width: rightColumnWidth)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Radius.panel, bottomLeadingRadius: Radius.panel))   // what scrolls past the corners
        .background {
            PanelSurface().clipShape(UnevenRoundedRectangle(topLeadingRadius: Radius.panel, bottomLeadingRadius: Radius.panel))
        }
        .overlay(alignment: .top) {
            // What scrolls up under the top strip, in both columns, blurs and fades into the panel, the way it does in ChatGPT.
            TopStripFade()
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: Radius.panel))   // overlays are not clipped with the panel
                .padding(.trailing, rightSidebarVisible ? rightColumnWidth + 1 : 0)   // the right sidebar's heading has a fade of its own, behind it and taller
        }
        .windowDragStrip()      // over what scrolls under the strip, under the headers that follow
        .overlay {
            // The hairline along the panel's leading edge, round both corners and down the side, drawn over the content.
            LeadingEdge(radius: Radius.panel).stroke(Color(Palette.Line.divider), lineWidth: Palette.Line.width)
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
            if store.shownPage == nil {      // the Feed's summary is read, not written: no toolbar
                DetailToolbar(editor: store.editor)
                    .padding(.leading, listColumnWidth + 1)
                    .padding(.trailing, rightSidebarVisible ? rightColumnWidth + 1 : 0)   // the note's column only
            }
        }
        .overlay(alignment: .topTrailing) {
            // The right sidebar's own header, over the blur like the list's.
            if rightSidebarVisible {
                RightSidebarHeader()
                    .frame(width: rightColumnWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            // Always in the window's top right corner, over the right sidebar's header when it is shown.
            HeaderIconButton(title: "Right Sidebar", systemImage: "sidebar.right", help: "Show or hide the right sidebar") { rightSidebarVisible.toggle() }
                .padding(.trailing, DetailToolbar.trailingInset)
                .frame(height: WindowLayout.topStripHeight)
        }
        .overlay(alignment: .topLeading) {
            // In the window's top strip, over the list. An overlay, because the system draws a band over scroll views that
            // reach up under the toolbar, and it would hide a header laid out as part of the list.
            switch store.shownPage {
            case nil: ListHeader(sidebarVisible: sidebarVisible).frame(width: listColumnWidth)
            case .feed?: FeedListHeader(sidebarVisible: sidebarVisible).frame(width: listColumnWidth)
            case .home?: EmptyView()
            }
        }
        .animation(WindowLayout.animation, value: rightSidebarVisible)
    }
}


/// The panel's leading edge: in along the top, round the top corner, down the side and round the bottom corner.
private struct LeadingEdge: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = radius, x = rect.minX + Palette.Line.width / 2   // half the line's width inside, so the hairline is not cut off
        var path = Path()
        path.move(to: CGPoint(x: x + r, y: rect.minY + Palette.Line.width / 2))
        path.addArc(center: CGPoint(x: x + r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
        path.addLine(to: CGPoint(x: x, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: x + r, y: rect.maxY - r), radius: r, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        return path
    }
}
