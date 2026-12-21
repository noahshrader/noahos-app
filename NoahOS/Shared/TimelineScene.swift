import SceneKit

/// The Timeline's tunnel (SceneKit, as on the Mac and the phone alike): a long box with a frame drawn along each stretch of it and the pictures of a day
/// laid on its floor, ceiling and walls, which the camera goes down as the person scrolls, one stretch for each day that has pictures. It ports the Obsidian
/// plugin's 3D timeline: only fourteen stretches are ever made, and each is given another day as the camera passes it (`recycle`); a picture is decoded
/// only for the stretches near the camera (`EmbedPictures`).
///
/// The view hosting it (`TimelineHost`) passes on what the person does: scrolling, the pointer, a click or tap.
@MainActor final class TimelineScene {
    private static let segmentCount = 14
    /// How many stretches before the camera's are kept: the camera sits in the third.
    private static let segmentsBehind = 2
    private static let wheelFactor = 0.024
    private static let touchFactor = 0.06
    private static let easing = 0.1
    private static let settled = 0.02
    private static let placeholderOpacity: CGFloat = 0.16
    private static let pictureOpacity: CGFloat = 0.92

    /// The size pictures are decoded to, and how many stretches around the camera have theirs decoded: less on a phone.
    private let maxPictureEdge: Int
    private let preloadRadius: Int

    let scene = SCNScene()
    let camera = SCNNode()
    private let root: URL
    private var bands: [TimelineBand] = []
    private var segments: [Segment] = []
    private var planeByNode: [ObjectIdentifier: Plane] = [:]
    private let frameGeometry: SCNGeometry
    private let frameMaterial = SCNMaterial()
    private var appearance: (isDark: Bool, background: CGColor)?
    private var scrollTarget = 0.0
    private var scrollCurrent = 0.0
    private var settling: Task<Void, Never>?
    private var focusBand = -1
    private var reportedDay: CalendarDay?
    private var hovered: Plane?

    /// The day the camera is at changed (nil: it is past the days there are).
    var onBand: ((TimelineBand?) -> Void)?
    /// The pointer is over a picture, or has left them.
    var onHover: ((TimelinePicture?) -> Void)?
    /// A picture was clicked or tapped.
    var onOpen: ((TimelinePicture) -> Void)?

    private final class Plane {
        let node: SCNNode
        let geometry = SCNPlane(width: 1, height: 1)
        var slot: TimelineSlot?
        var picture: TimelinePicture?
        /// Counts the times the plane was given another picture, so that a picture that arrives late for the one before is not put on it.
        var version = 0
        var hasPicture = false

        init() {
            node = SCNNode(geometry: geometry)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.isDoubleSided = true
            material.diffuse.mipFilter = .linear
            geometry.materials = [material]
            node.isHidden = true
        }

        var material: SCNMaterial { geometry.firstMaterial! }
    }

    private final class Segment {
        let node = SCNNode()
        let planes: [Plane]
        var index = 0

        init(frame: SCNGeometry) {
            planes = TimelineSlots.all.map { _ in Plane() }
            node.addChildNode(SCNNode(geometry: frame))
            for plane in planes { node.addChildNode(plane.node) }
        }
    }

    init(root: URL, isCompact: Bool) {
        self.root = root
        maxPictureEdge = isCompact ? 512 : 768
        preloadRadius = isCompact ? 2 : 4
        frameGeometry = Self.makeFrameGeometry()
        frameGeometry.materials = [frameMaterial]
        frameMaterial.lightingModel = .constant
        frameMaterial.isDoubleSided = true

        let lens = SCNCamera()
        lens.fieldOfView = 70
        lens.projectionDirection = .vertical
        lens.zNear = 0.1
        lens.zFar = 1000
        camera.camera = lens
        scene.rootNode.addChildNode(camera)
        scene.fogStartDistance = 10
        scene.fogEndDistance = TimelineSlots.depth * Double(Self.segmentCount) * 1.1
        scene.fogDensityExponent = 1
        for _ in 0..<Self.segmentCount {
            let segment = Segment(frame: frameGeometry)
            segments.append(segment)
            scene.rootNode.addChildNode(segment.node)
            for plane in segment.planes { planeByNode[ObjectIdentifier(plane.node)] = plane }
        }
    }

    // MARK: Appearance

    /// The colours for the light or dark appearance, and for what is behind the tunnel, which the far end of it fades into.
    func apply(isDark: Bool, background: CGColor) {
        guard appearance?.isDark != isDark || appearance?.background != background else { return }
        appearance = (isDark, background)
        scene.background.contents = background
        scene.fogColor = background
        // Opaque, as SceneKit lightens what is behind a translucent line instead of tinting it, which made the lines white on a light page.
        frameMaterial.diffuse.contents = PlatformColor(white: isDark ? 0.14 : 0.8, alpha: 1)
        for segment in segments { for plane in segment.planes where !plane.hasPicture { showPlaceholder(on: plane) } }
    }

    private func showPlaceholder(on plane: Plane) {
        plane.hasPicture = false
        plane.material.diffuse.contents = PlatformColor(white: appearance?.isDark == true ? 0.125 : 0.906, alpha: 1)
        plane.material.transparency = Self.placeholderOpacity
    }

    // MARK: Loading and moving

    /// Puts the camera at the latest day.
    func load(_ bands: [TimelineBand]) {
        self.bands = bands
        focusBand = -1
        reportedDay = nil
        for segment in segments { for plane in segment.planes { clear(plane) } }
        go(toBand: max(0, bands.count - 1))
    }

    func go(toBand index: Int) {
        guard !bands.isEmpty else { return }
        let target = -Double(index) * TimelineSlots.depth
        scrollTarget = target
        scrollCurrent = target
        place(camera: target)
        recenter(on: index)
        refreshPictures(around: index, force: true)
        report(force: true)
    }

    func go(toYear year: Int) {
        if let index = TimelineBands.firstIndex(ofYear: year, in: bands) { go(toBand: index) }
    }

    func go(toDay day: CalendarDay) {
        if let index = TimelineBands.nearestIndex(to: day, in: bands) { go(toBand: index) }
    }

    /// Scrolls by what a wheel or a trackpad gave (`points`, positive taking the camera on to later days) or a finger (`touch`, positive going back).
    func scroll(byWheel points: Double) { scroll(by: points * Self.wheelFactor) }
    func scroll(byTouch points: Double) { scroll(by: -points * Self.touchFactor) }

    private func scroll(by distance: Double) {
        let ahead = TimelineSlots.depth * Double(Self.segmentsBehind)
        let behind = (Double(bands.count) + Double(Self.segmentCount - Self.segmentsBehind)) * TimelineSlots.depth
        scrollTarget = min(ahead, max(-behind, scrollTarget - distance))
        startSettling()
    }

    private func startSettling() {
        guard settling == nil else { return }
        settling = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.step()
                if self.scrollCurrent == self.scrollTarget { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.settling = nil
        }
    }

    private func step() {
        let delta = scrollTarget - scrollCurrent
        scrollCurrent = abs(delta) <= Self.settled ? scrollTarget : scrollCurrent + delta * Self.easing
        place(camera: scrollCurrent)
        recycle()
        refreshPictures(around: currentBand)
        report()
    }

    /// Runs `changes` to the scene without the animation SceneKit gives a change by default.
    private func immediately(_ changes: () -> Void) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        changes()
        SCNTransaction.commit()
    }

    private func place(camera z: Double) { immediately { camera.position = vector(0, 0, z) } }

    private var currentBand: Int { max(0, Int((-scrollCurrent / TimelineSlots.depth).rounded())) }

    private func report(force: Bool = false) {
        let band = bands.indices.contains(currentBand) ? bands[currentBand] : nil
        guard force || band?.day != reportedDay else { return }
        reportedDay = band?.day
        onBand?(band)
    }

    // MARK: Stretches

    private func recenter(on band: Int) {
        for (offset, segment) in segments.enumerated() { assign(segment, index: band - Self.segmentsBehind + offset) }
    }

    /// Gives each stretch the camera has left behind, or is far short of, one of the days now in range that has no stretch.
    private func recycle() {
        let first = Int((-scrollCurrent / TimelineSlots.depth).rounded()) - Self.segmentsBehind
        let range = first...(first + segments.count - 1)
        var free = range.filter { index in !segments.contains { $0.index == index } }
        for segment in segments where !range.contains(segment.index) {
            guard let index = free.first else { break }
            free.removeFirst()
            assign(segment, index: index)
        }
    }

    private func assign(_ segment: Segment, index: Int) {
        segment.index = index
        immediately {
            segment.node.position = vector(0, 0, -Double(index) * TimelineSlots.depth)
            let band = bands.indices.contains(index) ? bands[index] : nil
            let slots = band.map(TimelineSlots.shuffled(for:)) ?? TimelineSlots.all
            for (offset, plane) in segment.planes.enumerated() {
                plane.version += 1
                guard let band, band.pictures.indices.contains(offset) else { clear(plane); continue }
                prepare(plane, slot: slots[offset], picture: band.pictures[offset])
                if abs(index - currentBand) <= preloadRadius { requestPicture(for: plane) }
            }
        }
    }

    private func clear(_ plane: Plane) {
        plane.version += 1
        if hovered === plane { setHovered(nil) }
        plane.picture = nil
        plane.slot = nil
        plane.node.isHidden = true
        showPlaceholder(on: plane)
    }

    private func prepare(_ plane: Plane, slot: TimelineSlot, picture: TimelinePicture) {
        if hovered === plane { setHovered(nil) }
        plane.slot = slot
        plane.picture = picture
        plane.node.position = vector(slot.x, slot.y, slot.z)
        plane.node.eulerAngles = vector(slot.rotationX, slot.rotationY, 0)
        plane.node.scale = vector(slot.maxWidth, slot.maxHeight, 1)
        plane.node.isHidden = false
        showPlaceholder(on: plane)
    }

    // MARK: Pictures

    /// Decodes the pictures of the stretches near `band` that are not yet.
    private func refreshPictures(around band: Int, force: Bool = false) {
        guard force || band != focusBand else { return }
        focusBand = band
        for segment in segments where abs(segment.index - band) <= preloadRadius {
            for plane in segment.planes where plane.picture != nil && !plane.hasPicture { requestPicture(for: plane) }
        }
    }

    private func requestPicture(for plane: Plane) {
        guard let picture = plane.picture, !plane.hasPicture else { return }
        let version = plane.version
        let show: (CGImage?) -> Void = { [weak self, weak plane] image in
            guard let self, let plane, let image, plane.version == version else { return }
            self.show(image, on: plane)
        }
        if let image = EmbedPictures.shared.picture(at: root.appendingPathComponent(picture.path), pixels: maxPictureEdge, then: show) { show(image) }
    }

    /// Lays the picture on its plane, as large as its place allows without changing its shape.
    private func show(_ image: CGImage, on plane: Plane) {
        guard let slot = plane.slot, !plane.hasPicture else { return }
        let aspect = Double(image.width) / Double(max(image.height, 1))
        let slotAspect = slot.maxWidth / max(slot.maxHeight, 1)
        var width = slot.maxWidth, height = slot.maxHeight
        if aspect > slotAspect { height = width / max(aspect, 0.01) } else { width = height * max(aspect, 0.01) }
        plane.hasPicture = true
        immediately {
            plane.node.scale = vector(width, height, 1)
            plane.material.diffuse.contents = image
            plane.material.transparency = plane === hovered ? 1 : Self.pictureOpacity
        }
    }

    // MARK: Pointer

    /// The pointer is at `point` in `view` (nil: it has left): the picture under it is lit, and told of.
    func pointerMoved(to point: CGPoint?, in view: SCNView) {
        let plane = point.flatMap { plane(at: $0, in: view) }
        guard plane !== hovered else { return }
        setHovered(plane)
        onHover?(plane?.picture)
    }

    func clicked(at point: CGPoint, in view: SCNView) {
        if let picture = plane(at: point, in: view)?.picture { onOpen?(picture) }
    }

    private func plane(at point: CGPoint, in view: SCNView) -> Plane? {
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
        return hits.lazy.compactMap { self.planeByNode[ObjectIdentifier($0.node)] }.first { $0.picture != nil }
    }

    private func setHovered(_ plane: Plane?) {
        hovered?.material.transparency = hovered?.hasPicture == true ? Self.pictureOpacity : Self.placeholderOpacity
        hovered = plane
        plane?.material.transparency = 1
    }

    // MARK: Geometry

    /// The lines along the tunnel: a line down each floor and ceiling column and along each wall's rows, and a frame at the stretch's start.
    private static func makeFrameGeometry() -> SCNGeometry {
        let halfWidth = TimelineSlots.width / 2, halfHeight = TimelineSlots.height / 2
        let cellWidth = TimelineSlots.width / Double(TimelineSlots.floorColumns), cellHeight = TimelineSlots.height / Double(TimelineSlots.wallRows)
        let depth = TimelineSlots.depth
        var points: [SCNVector3] = []
        func line(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) { points += [vector(a.0, a.1, a.2), vector(b.0, b.1, b.2)] }
        for column in 0...TimelineSlots.floorColumns {
            let x = -halfWidth + Double(column) * cellWidth
            line((x, -halfHeight, 0), (x, -halfHeight, -depth))
            line((x, halfHeight, 0), (x, halfHeight, -depth))
        }
        for row in 1..<TimelineSlots.wallRows {
            let y = -halfHeight + Double(row) * cellHeight
            line((-halfWidth, y, 0), (-halfWidth, y, -depth))
            line((halfWidth, y, 0), (halfWidth, y, -depth))
        }
        line((-halfWidth, -halfHeight, 0), (halfWidth, -halfHeight, 0))
        line((-halfWidth, halfHeight, 0), (halfWidth, halfHeight, 0))
        line((-halfWidth, -halfHeight, 0), (-halfWidth, halfHeight, 0))
        line((halfWidth, -halfHeight, 0), (halfWidth, halfHeight, 0))
        let element = SCNGeometryElement(indices: Array(0..<Int32(points.count)), primitiveType: .line)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: points)], elements: [element])
    }
}

private func vector(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 { SCNVector3(SCNFloat(x), SCNFloat(y), SCNFloat(z)) }
