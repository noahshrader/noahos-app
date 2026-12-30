import AppKit
import SwiftUI

/// The blur over what scrolls up under the window's top strip, in both columns: none at the strip's bottom edge, `radius` at its top.
/// It follows the gradient laid over it, the gradient being how much of the panel's colour covers the content: the blur's strength is
/// that, to the power `onset`. It is held back at first because a blur of even two points is plainly seen on text, so a straight ramp
/// looks as if it starts at the edge; it builds toward the top, where the gradient has hidden the content anyway.
///
/// The window server blurs live, so nothing is copied or redrawn as things scroll. It does this with a backdrop layer and a variable
/// blur filter, which is what the system's own bars use and which have no public API. Both are looked up by name: if a later macOS
/// drops them there is no blur, and the gradient over it still fades the content out.
struct TopStripBlur: NSViewRepresentable {
    /// The blur's radius in points at the top edge.
    static let radius: CGFloat = 12
    /// How slowly the blur builds: its strength is the gradient's, to this power.
    static let onset = 2.5

    func makeNSView(context: Context) -> NSView { BlurView(radius: Self.radius) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class BlurView: NSView {
        /// In a layer under the view's own: AppKit takes the filters off a layer that backs a view.
        private let backdrop: CALayer?

        init(radius: CGFloat) {
            backdrop = Self.makeBackdrop(radius: radius)
            super.init(frame: .zero)
            wantsLayer = true
            if let backdrop { layer?.addSublayer(backdrop) }
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)   // a resize is followed at once, not animated
            backdrop?.frame = bounds
            CATransaction.commit()
        }

        private static func makeBackdrop(radius: CGFloat) -> CALayer? {
            let make = Selector(("filterWithType:"))
            guard let layerType = NSClassFromString("CABackdropLayer") as? CALayer.Type,
                  let filterType = NSClassFromString("CAFilter") as? NSObject.Type, filterType.responds(to: make),
                  let filter = filterType.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject,
                  let mask else { return nil }
            filter.setValue(radius, forKey: "inputRadius")
            filter.setValue(mask, forKey: "inputMaskImage")
            filter.setValue(true, forKey: "inputNormalizeEdges")   // no darkening where the blur reaches past the strip
            let layer = layerType.init()
            layer.filters = [filter]
            return layer
        }

        /// How much of the blur each height gets, as alpha: none at the bottom, all of it at the top. Stretched to the view.
        private static let mask: CGImage? = {
            let height = 256
            guard let context = CGContext(data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            for y in 0..<height {   // the context's y runs up, so the top of the image is the last row
                let strength = pow(Double(y) / Double(height - 1), TopStripBlur.onset)
                context.setFillColor(CGColor(gray: 0, alpha: CGFloat(strength)))
                context.fill(CGRect(x: 0, y: y, width: 1, height: 1))
            }
            return context.makeImage()
        }()
    }
}

/// What scrolls up under the window's top strip, blurred and faded into the panel it is over: the same in the main window's panel and in a note's own window, and, taller,
/// under the right sidebar's pinned heading.
struct TopStripFade: View {
    /// How tall it is: the strip's, or, nil, the room it is given (behind a heading that stays under the strip, as the right sidebar's does).
    var height: CGFloat? = WindowLayout.topStripHeight

    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let panel = Surface.panelColor(paper: typography.showsPaper(in: colorScheme))
        TopStripBlur()
            .overlay { LinearGradient(colors: [panel, panel.opacity(0)], startPoint: .top, endPoint: .bottom) }
            .frame(height: height)
            .allowsHitTesting(false)
    }
}
