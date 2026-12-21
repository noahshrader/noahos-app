import SceneKit
import SwiftUI

/// What the Timeline's tunnel (`TimelineScene`) is shown in, and how the person moves in it: a wheel or trackpad and the pointer on the Mac, a finger on the
/// phone. The scene is told of each, and does the rest.
#if canImport(AppKit)
import AppKit

private final class TimelineSceneView: SCNView {
    weak var timeline: TimelineScene?
    private var area: NSTrackingArea?

    override func scrollWheel(with event: NSEvent) {
        // The scene's wheel is the web's: positive scrolls down, which takes the camera on to later days. A wheel (not a trackpad) gives lines, not points.
        timeline?.scroll(byWheel: -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let made = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(made)
        area = made
    }

    override func mouseMoved(with event: NSEvent) { timeline?.pointerMoved(to: convert(event.locationInWindow, from: nil), in: self) }
    override func mouseExited(with event: NSEvent) { timeline?.pointerMoved(to: nil, in: self) }
    override func mouseDown(with event: NSEvent) {}      // the click is the button coming up, as `mouseUp` has it; the default would pass it up the responders
    override func mouseUp(with event: NSEvent) { timeline?.clicked(at: convert(event.locationInWindow, from: nil), in: self) }
}

struct TimelineHost: NSViewRepresentable {
    let timeline: TimelineScene
    let isDark: Bool
    /// What the tunnel fades into at its far end: the colour of the page behind it.
    let background: Color

    func makeNSView(context: Context) -> SCNView {
        let view = TimelineSceneView()
        view.timeline = timeline
        view.scene = timeline.scene
        view.pointOfView = timeline.camera
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.backgroundColor = .clear
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        var color = CGColor(gray: 1, alpha: 1)
        view.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor(background).cgColor }
        timeline.apply(isDark: isDark, background: color)
    }
}
#else
import UIKit

private final class TimelineSceneView: SCNView {
    weak var timeline: TimelineScene?
    private var lastY: CGFloat = 0

    func attachGestures() {
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned)))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let y = pan.translation(in: self).y
        if pan.state == .began { lastY = 0 }
        timeline?.scroll(byTouch: Double(y - lastY))
        lastY = y
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) { timeline?.clicked(at: tap.location(in: self), in: self) }
}

struct TimelineHost: UIViewRepresentable {
    let timeline: TimelineScene
    let isDark: Bool
    let background: Color

    func makeUIView(context: Context) -> SCNView {
        let view = TimelineSceneView()
        view.timeline = timeline
        view.scene = timeline.scene
        view.pointOfView = timeline.camera
        view.antialiasingMode = .multisampling2X
        view.allowsCameraControl = false
        view.backgroundColor = .clear
        view.attachGestures()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        timeline.apply(isDark: isDark, background: UIColor(background).resolvedColor(with: view.traitCollection).cgColor)
    }
}
#endif
