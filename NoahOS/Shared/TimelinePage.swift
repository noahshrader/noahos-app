import SwiftUI

/// What the Timeline is made of: where the vault is, what it holds, which folder is the planner and what the person has said of their life.
struct TimelineSource {
    let root: URL
    let index: VaultIndex
    let planner: String
    let settings: TimelineSettings

    /// Nil where there is no vault or the vault has no planner folder.
    init?(root: URL?, index: VaultIndex, state: VaultState) {
        guard let root, let planner = state.plannerFolder else { return nil }
        self.root = root
        self.index = index
        self.planner = planner
        settings = state.timeline
    }
}

/// The Timeline's state: the days that have pictures, which day and year the camera is at, and the picture the pointer is on. The tunnel itself is
/// `scene`, which tells of the day it is at and of the pointer, and is told where to go.
@MainActor @Observable final class TimelineModel {
    /// Which segment of the strip under the tunnel is lit: "Today" until the camera comes to another year, or the year it is at.
    enum Highlight: Hashable { case today, year(Int) }

    private(set) var bands: [TimelineBand] = []
    private(set) var isLoading = true
    private(set) var activeDay: CalendarDay?
    private(set) var highlight = Highlight.today
    /// The picture shown large: the one the pointer is on, kept a moment after it leaves so that the pointer can reach the picture and click it.
    private(set) var preview: TimelinePicture?
    let source: TimelineSource
    @ObservationIgnored let scene: TimelineScene
    @ObservationIgnored private let open: (String) -> Void
    @ObservationIgnored private var pointed: TimelinePicture?
    @ObservationIgnored private var isOverPreview = false
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var reportedYear: Int?

    init(source: TimelineSource, isCompact: Bool, open: @escaping (String) -> Void) {
        self.source = source
        self.open = open
        scene = TimelineScene(root: source.root, isCompact: isCompact)
        scene.onBand = { [weak self] band in self?.bandChanged(band) }
        scene.onHover = { [weak self] picture in self?.pointerChanged(to: picture) }
        scene.onOpen = { [weak self] picture in self?.open(picture.notePath) }
    }

    var years: [Int] { TimelineBands.years(of: bands) }

    /// The stretches of the person's life, with how far the day being looked at is through each: none until they have said when they were born.
    var lifeMarkers: [TimelineLifeMarker] {
        TimelineLife.markers(birthday: source.settings.birthDay, endingAge: source.settings.endingAge, on: activeDay ?? CalendarDay(Date()))
    }

    func load() async {
        let source = source
        let pictures = await Task.detached(priority: .userInitiated) { TimelinePictures.collect(in: source.index, root: source.root, planner: source.planner) }.value
        bands = TimelineBands.make(from: pictures)
        scene.load(bands)
        highlight = .today      // the camera starts at the latest day, which is where Today goes
        isLoading = false
    }

    func goToToday() {
        scene.go(toDay: CalendarDay(Date()))
        highlight = .today
    }

    func go(toYear year: Int) {
        scene.go(toYear: year)
        highlight = .year(year)
    }

    func openPreview() { if let preview { open(preview.notePath) } }

    /// The pointer is over the picture shown large, which keeps it there.
    func previewHovered(_ isOver: Bool) {
        isOverPreview = isOver
        hiding?.cancel()
        if !isOver && pointed == nil { hideSoon() }
    }

    private func bandChanged(_ band: TimelineBand?) {
        activeDay = band?.day
        guard let year = band?.year, year != reportedYear else { return }
        reportedYear = year
        highlight = .year(year)
    }

    private func pointerChanged(to picture: TimelinePicture?) {
        hiding?.cancel()
        pointed = picture
        if let picture { preview = picture } else { hideSoon() }
    }

    private func hideSoon() {
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self, !self.isOverPreview, self.pointed == nil else { return }
            self.preview = nil
        }
    }
}

/// The Timeline: the tunnel of the planner's pictures with, over it, the month being passed, the stretches of the person's life as dots down the right
/// edge, the picture the pointer is on, and a row of buttons for Today and each year.
struct TimelinePage: View {
    /// What opens the Timeline, in the list header on the Mac and the toolbar on the phone.
    static let symbol = "timeline.selection"

    /// Nil where there is no vault.
    let source: TimelineSource?
    let isCompact: Bool
    /// The colour behind the page, which the tunnel fades into.
    let background: Color
    /// Opens the note (its path in the vault) that a picture is in.
    let open: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var model: TimelineModel?

    var body: some View {
        ZStack {
            if let model { content(model) }
        }
        .background(background)
        .task {
            guard model == nil, let source else { return }
            let made = TimelineModel(source: source, isCompact: isCompact, open: open)
            model = made
            await made.load()
            #if DEBUG
            // Debug builds: `-devTimelineYear 2025` starts at that year, for a screenshot.
            if let at = CommandLine.arguments.firstIndex(of: "-devTimelineYear"), at + 1 < CommandLine.arguments.count, let year = Int(CommandLine.arguments[at + 1]) { made.go(toYear: year) }
            #endif
        }
    }

    private func content(_ model: TimelineModel) -> some View {
        ZStack {
            TimelineHost(timeline: model.scene, isDark: colorScheme == .dark, background: background)
            if !model.isLoading && model.bands.isEmpty {
                ContentUnavailableView("No Pictures Yet", systemImage: "photo.on.rectangle",
                                       description: Text("The pictures in the planner's daily notes are shown here, a day at a time."))
            } else if model.isLoading {
                ProgressView()
            }
            if let day = model.activeDay {
                Text(day.date().formatted(.dateTime.month(.wide).year()))
                    .font(.title2.weight(.semibold)).tracking(-0.3)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
                    .opacity(0.9)
                    .allowsHitTesting(false)
            }
            if let preview = model.preview { TimelinePreview(picture: preview, root: model.source.root, model: model) }
        }
        .overlay(alignment: .top) { fade(from: .top) }      // under the controls below, which are drawn over the fades
        .overlay(alignment: .bottom) { fade(from: .bottom) }
        .overlay(alignment: .trailing) { LifeDots(markers: model.lifeMarkers, isCompact: isCompact).padding(.trailing, isCompact ? 10 : 18) }
        .overlay(alignment: .bottom) { if !model.bands.isEmpty { YearBar(model: model).padding(.bottom, 16).padding(.horizontal, 12) } }
    }

    /// The page's edges fade into its background, so that the tunnel does not end on a line.
    private func fade(from edge: Edge) -> some View {
        LinearGradient(colors: [background.opacity(edge == .top ? 0.92 : 0.84), background.opacity(0)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: 88).allowsHitTesting(false)
    }
}

/// The picture the pointer is on, large and over the middle of the page, with its day under it: a click opens its note.
private struct TimelinePreview: View {
    let picture: TimelinePicture
    let root: URL
    let model: TimelineModel
    @State private var image: CGImage?

    var body: some View {
        Button { model.openPreview() } label: {
            VStack(spacing: 10) {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .frame(maxWidth: 560, maxHeight: 540)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.3), radius: 20, y: 6)
                }
                Text(picture.day.date().formatted(.dateTime.month(.wide).day().year()))
                    .font(.footnote.weight(.semibold))
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 1)
            }
            .padding(24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { model.previewHovered($0) }
        .accessibilityLabel("Open the note of \(picture.day.key)")
        .task(id: picture) {
            image = EmbedPictures.shared.picture(at: root.appendingPathComponent(picture.path), pixels: 1024) { image = $0 }
        }
    }
}

/// The stretches of the person's life, one dot for each about five years: a ring that fills as the day being looked at passes through it, and solid once it
/// is behind.
private struct LifeDots: View {
    let markers: [TimelineLifeMarker]
    let isCompact: Bool

    var body: some View {
        if !markers.isEmpty {
            VStack(spacing: isCompact ? 8 : 10) {
                ForEach(markers.indices, id: \.self) { index in dot(markers[index]) }
            }
            .padding(.vertical, isCompact ? 10 : 14).padding(.horizontal, 8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lifetime progress in five-year intervals")
        }
    }

    private func dot(_ marker: TimelineLifeMarker) -> some View {
        let side: CGFloat = isCompact ? 8 : 10, ring: CGFloat = 2
        return ZStack {
            if marker.isComplete {
                Circle().fill(Color.primary)
            } else {
                Circle().stroke(Color.secondary.opacity(0.58), lineWidth: ring)
                Circle().trim(from: 0, to: marker.progress).stroke(Color.primary, lineWidth: ring).rotationEffect(.degrees(-90))
            }
        }
        .frame(width: side, height: side)
        .scaleEffect(marker.isCurrent ? 1.08 : 1)
        .opacity(0.95)
        .help(marker.label)
        .accessibilityElement()
        .accessibilityLabel(marker.label)
    }
}

/// The strip under the tunnel, Today and each year that has pictures, the latest first. The phone has the system's own segmented control, whose glass thumb
/// lifts into a lens under a finger that holds and drags along it; the Mac has a capsule of Liquid Glass with a glass thumb of its own (the system's control
/// there is only glass in a toolbar, which this window does not have).
private struct YearBar: View {
    let model: TimelineModel

    private var tags: [TimelineModel.Highlight] { [.today] + model.years.map { .year($0) } }
    private var lit: TimelineModel.Highlight { model.highlight }

    var body: some View {
        #if os(iOS)
        SystemSegments(titles: tags.map(Self.title(of:)), selected: tags.firstIndex(of: lit) ?? 0) { select(tags[$0]) }
        #else
        GlassSegments(tags: tags, lit: lit, title: Self.title(of:), select: select)
        #endif
    }

    private static func title(of tag: TimelineModel.Highlight) -> String {
        switch tag {
        case .today: "Today"
        case .year(let year): String(year)
        }
    }

    private func select(_ tag: TimelineModel.Highlight) {
        switch tag {
        case .today: model.goToToday()
        case .year(let year): model.go(toYear: year)
        }
    }
}

#if os(iOS)
/// UIKit's segmented control as it is on iOS 26, sized to its segments and scrolling where there are more than fit, with the chosen one kept in view.
private struct SystemSegments: UIViewRepresentable {
    let titles: [String]
    let selected: Int
    let choose: (Int) -> Void

    final class Strip: UIScrollView {
        let control = UISegmentedControl()
        private var titles: [String] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            showsHorizontalScrollIndicator = false
            clipsToBounds = true
            control.apportionsSegmentWidthsByContent = true
            addSubview(control)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2      // where it scrolls, its ends are rounded like the control's own
        }

        var idealSize: CGSize { control.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) }

        func show(_ titles: [String], selected: Int) {
            if titles != self.titles {
                self.titles = titles
                control.removeAllSegments()
                for (index, title) in titles.enumerated() { control.insertSegment(withTitle: title, at: index, animated: false) }
            }
            control.selectedSegmentIndex = selected
            let size = idealSize
            control.frame = CGRect(origin: .zero, size: size)
            contentSize = size
            guard !titles.isEmpty else { return }
            let width = size.width / CGFloat(titles.count)
            scrollRectToVisible(CGRect(x: width * CGFloat(selected) - width, y: 0, width: width * 3, height: size.height), animated: true)
        }
    }

    final class Coordinator: NSObject {
        var choose: (Int) -> Void = { _ in }
        @objc func changed(_ control: UISegmentedControl) { choose(control.selectedSegmentIndex) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Strip {
        let strip = Strip()
        strip.control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return strip
    }

    func updateUIView(_ strip: Strip, context: Context) {
        context.coordinator.choose = choose
        strip.show(titles, selected: selected)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView strip: Strip, context: Context) -> CGSize? {
        strip.show(titles, selected: selected)
        let ideal = strip.idealSize
        return CGSize(width: min(ideal.width, proposal.width ?? ideal.width), height: ideal.height)
    }
}
#else
/// A capsule of Liquid Glass with a glass thumb under the lit segment, which the system morphs from segment to segment and which follows a drag along the
/// strip. As wide as its segments, or, where they do not fit, scrolling (and then only clicked).
private struct GlassSegments: View {
    let tags: [TimelineModel.Highlight]
    let lit: TimelineModel.Highlight
    let title: (TimelineModel.Highlight) -> String
    let select: (TimelineModel.Highlight) -> Void

    @Namespace private var glass
    /// Where the segments are, in the strip's own space, for working out which one a drag is over.
    @State private var frames: [TimelineModel.Highlight: CGRect] = [:]
    /// The segment a drag is over, which is lit until the button lifts and the camera goes there.
    @State private var dragging: TimelineModel.Highlight?

    private static let space = "year-strip"
    private var shown: TimelineModel.Highlight { dragging ?? lit }

    var body: some View {
        ScrollViewReader { proxy in
            ViewThatFits(in: .horizontal) {
                strip.simultaneousGesture(drag)
                ScrollView(.horizontal, showsIndicators: false) { strip }.clipShape(Capsule())
            }
            .onChange(of: lit) { _, lit in withAnimation { proxy.scrollTo(lit, anchor: .center) } }
            .onAppear { proxy.scrollTo(lit, anchor: .center) }
        }
    }

    private var strip: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 0) { ForEach(tags, id: \.self) { segment($0) } }
                .padding(4)
                .glassEffect(.regular, in: Capsule())
                .coordinateSpace(.named(Self.space))
        }
        .animation(.smooth, value: shown)
    }

    private func segment(_ tag: TimelineModel.Highlight) -> some View {
        let isLit = shown == tag
        return Button { select(tag) } label: {
            Text(title(tag))
                .font(.callout.weight(.medium))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(isLit ? .regular.interactive() : .identity, in: Capsule())
        .glassEffectID(isLit ? "thumb" : title(tag), in: glass)      // the lit one is the thumb, wherever it is
        .id(tag)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[tag] = $0 }
        .accessibilityAddTraits(isLit ? .isSelected : [])
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if let over = tags.first(where: { frames[$0].map { $0.minX...$0.maxX ~= value.location.x } ?? false }) { dragging = over }
            }
            .onEnded { _ in
                if let dragging { select(dragging) }
                dragging = nil
            }
    }
}
#endif
