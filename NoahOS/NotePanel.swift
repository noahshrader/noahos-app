import SwiftUI

/// The note list, the open note (or, for Home, one page in their place) and, when it is shown, the right sidebar, together on one panel with rounded leading corners,
/// divided by single lines that can be dragged to give a column more or less room. The panel runs to the top and bottom of
/// the window, behind the headers.
struct NotePanel: View {
    static let cornerRadius: CGFloat = 20
    static let listWidths: ClosedRange<Double> = 240...420
    static let rightSidebarWidths: ClosedRange<Double> = 240...480

    /// Whether the window's sidebar is shown, which the list's header makes room for.
    let sidebarVisible: Bool

    @Environment(VaultStore.self) private var store

    @AppStorage(WindowLayout.noteListWidth) private var listWidth = 300.0
    @AppStorage(WindowLayout.rightSidebarVisible) private var rightSidebarVisible = false
    @AppStorage(WindowLayout.rightSidebarWidth) private var rightSidebarWidth = 300.0
    private var listColumnWidth: CGFloat { listWidth.clamped(to: Self.listWidths) }
    private var rightColumnWidth: CGFloat { rightSidebarWidth.clamped(to: Self.rightSidebarWidths) }

    /// How far the hairline fades out over, at the top and bottom, so that it never meets the window's own edge line.
    private static let edgeFade: CGFloat = 10

    var body: some View {
        HStack(spacing: 0) {
            if store.isHomeShown {
                HomeView()   // one column where the note list and the note are
                    .frame(maxWidth: .infinity)
            } else {
                NoteListView()   // runs up behind the header, and keeps its first note clear of it
                    .frame(width: listColumnWidth)
                Rectangle().fill(.separator).frame(width: 1)
                    .overlay { ResizeHandle(width: $listWidth, range: Self.listWidths) }
                Group {
                    if store.isTimelineShown {
                        TimelinePage(source: store.timelineSource, isCompact: false, background: Surface.panel) { store.open(noteID: $0) }
                    } else {
                        NoteDetailView()   // runs up behind the header too, and starts below it
                    }
                }
                .frame(maxWidth: .infinity)
            }
            if rightSidebarVisible {
                HStack(spacing: 0) {
                    Rectangle().fill(.separator).frame(width: 1)
                        .overlay { ResizeHandle(width: $rightSidebarWidth, range: Self.rightSidebarWidths, resizesTrailing: true) }
                    RightSidebarView()
                        .frame(width: rightColumnWidth)
                }
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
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
            if !store.isHomeShown && !store.isTimelineShown {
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
            // Always in the window's top right corner: over the right sidebar's own header when it is shown.
            HeaderIconButton(title: "Right Sidebar", systemImage: "sidebar.right", help: "Show or hide the right sidebar") { rightSidebarVisible.toggle() }
                .padding(.trailing, DetailToolbar.trailingInset)
                .frame(height: WindowLayout.topStripHeight)
        }
        .overlay(alignment: .topLeading) {
            // In the window's top strip, over the list. An overlay, because the system draws a band over scroll views that
            // reach up under the toolbar, and it would hide a header laid out as part of the list.
            if !store.isHomeShown {
                ListHeader(sidebarVisible: sidebarVisible)
                    .frame(width: listColumnWidth)
            }
        }
        .animation(WindowLayout.animation, value: rightSidebarVisible)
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
