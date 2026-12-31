import SwiftUI

// The Noah Shrader site's paper, for both apps: its page (`PaperBackground`: the Mac's window and panel, and the phone's screens) and its cards (`PaperCard`: the grey cards of Home, the phone's pinned
// notes, and with a tint, Tasks' card). Each is the site's own recipe, in the same order, blends and opacities, from the site's own images and noise tiles (in `Textures`; the tiles are its SVG filters
// rendered at twice the size, drawn at half of it). Where the site's grain drifts, these are still.

extension Typography {
    /// Whether the paper is what the panel and the cards are drawn as: in a theme that has it (`Theme.hasPaper`), in the light appearance, where a texture laid over a dark surface does not show.
    func showsPaper(in colorScheme: ColorScheme) -> Bool { theme.hasPaper && colorScheme == .light }
}

#if os(iOS)
extension View {
    /// A screen of the phone on the theme's paper (`PaperBackground`) where it shows (`Typography.showsPaper`): the paper is the navigation's page, and what a list or a scroll view would paint over it
    /// is not painted. Every screen of the phone says so once, at its root; the Mac's window and panel are `WindowSurface` and `PanelSurface`.
    func paperPage() -> some View { modifier(PaperPage()) }

    /// A row of a list on the paper page: no row fill of its own (a plain list's is the system's white), so the paper shows through. A row that draws its own (a card's) is left as it is.
    func paperRow() -> some View { modifier(PaperRow()) }
}

private struct PaperRow: ViewModifier {
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.listRowBackground(typography.showsPaper(in: colorScheme) ? Color.clear : nil)
    }
}

private struct PaperPage: ViewModifier {
    @Environment(\.typography) private var typography
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if typography.showsPaper(in: colorScheme) {
            content
                .containerBackground(for: .navigation) { PaperBackground() }
                .containerBackground(for: .navigationSplitView) { PaperBackground() }
                .scrollContentBackground(.hidden)
        } else {
            content
        }
    }
}
#endif

/// The site's page: its base colour under the vellum, the paper image, the surface overlay and the grain.
struct PaperBackground: View {
    /// The site's page colour, `--surface-page`.
    static let base = Color(red: 1, green: 254 / 255, blue: 251 / 255)

    var body: some View {
        Baked(key: "page", isOpaque: true) { Self.layers }
            .allowsHitTesting(false)
    }

    private static var layers: some View {
        ZStack {
            base
            PaperTexture.tiled("vellum@2x", side: 400).blendMode(.multiply).opacity(0.08)
            PaperTexture.covering("paper-surface").opacity(0.08)
            PaperTexture.covering("surface-overlay").blendMode(.overlay).opacity(0.5)
            PaperTexture.tiled("grain@2x", side: 200).blendMode(.multiply).opacity(0.04)
        }
        .drawingGroup()      // blended once, not each time something above it moves
    }
}

/// Draws `content` as the picture of it, made once for each size and kept (`PaperBake`), where it is cheap to: on the phone, whose page and every row of its cards are these layers, five each
/// with blends, which the GPU would otherwise make again for each screen and each row that comes into view, and which are the same every time. The picture is made by the same views at the screen's own
/// scale, so it is what they draw. The Mac keeps drawing them, which a window of any size, made again as it is resized, would not gain by.
private struct Baked<Content: View>: View {
    /// What the picture is of, apart from its size: a page, or a card with a tint.
    let key: String
    var isOpaque = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
        BakedPicture(key: key, isOpaque: isOpaque, content: content)
        #else
        content()
        #endif
    }
}

#if os(iOS)
private struct BakedPicture<Content: View>: View {
    let key: String
    let isOpaque: Bool
    let content: () -> Content
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { proxy in
            if let picture = PaperBake.picture(key: key, size: proxy.size, scale: scale, isOpaque: isOpaque, content: content) {
                Image(uiImage: picture).resizable()
            } else {
                content()      // no size yet, or it could not be made: drawn as it always was
            }
        }
    }
}

/// The pictures of the paper (`Baked`), by what they are of and their size in points, at the scale they were made for. They are made on the main actor, by the views themselves, and the system
/// lets go of them when memory is short, and they are made again.
@MainActor private enum PaperBake {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024      // bytes: a page is about 14 MB on the largest phones, a card a few hundred KB
        return cache
    }()

    static func picture<Content: View>(key: String, size: CGSize, scale: CGFloat, isOpaque: Bool, content: () -> Content) -> UIImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let size = CGSize(width: size.width.rounded(), height: size.height.rounded())      // fractions of a point would make a picture for each
        let name = "\(key)/\(Int(size.width))x\(Int(size.height))@\(scale)" as NSString
        if let made = cache.object(forKey: name) { return made }
        let renderer = ImageRenderer(content: content().frame(width: size.width, height: size.height))
        renderer.scale = scale
        renderer.isOpaque = isOpaque
        guard let picture = renderer.uiImage else { return nil }
        cache.setObject(picture, forKey: name, cost: Int(size.width * scale * size.height * scale * 4))
        return picture
    }
}
#endif

/// A card of the site's paper prints (its blog's), for the grey cards (`SectionCard.panel`) and the tinted ones: the paper image under a wash of the card colour (`--surface-card`, at three quarters), with the fibre and the grain over
/// it, a seam of shadow under it and a light edge along its top, and square, as the site's: its `slideCard`. (The site's vignette, which is dark only in a card's corners, is left out.)
struct PaperCard: View {
    /// Whether this is the card's top and its bottom: a card drawn in rows (a list's) has the emboss line along the top on its first row and along the bottom, with the seam of shadow under it, on its last.
    var isTop = true
    var isBottom = true
    /// A colour laid over the paper's wash, under the fibre and the grain, so that they show through it: the accent's tint (`SectionCard.tint`) for a card that has one.
    var tint: Color?

    /// How much of the card's fibre and grain shows: a little less than the site's own.
    private static let textureOpacity = 0.85
    /// The site's shadow colour, a warm near-black, at an eighth: the seam under the card (`--craft-seam-color`).
    private static let seam = Color(red: 47 / 255, green: 31 / 255, blue: 20 / 255).opacity(0.12)

    /// The paper's layers: the same for every card of a size and tint, so they are drawn once and kept (`Baked`).
    private var layers: some View {
        ZStack {
            PaperTexture.covering("paper-surface")
            Color(red: 249 / 255, green: 247 / 255, blue: 242 / 255).opacity(tint == nil ? 0.75 : 0.9)      // a tinted card is lighter: the paper's own grey shows less under its colour
            if let tint { tint }
            PaperTexture.tiled("card-fiber@2x", side: 220).blendMode(.multiply).opacity(Self.textureOpacity)
            PaperTexture.tiled("card-grain@2x", side: 160).blendMode(.multiply).opacity(Self.textureOpacity)
            if tint != nil { Color.white.opacity(0.5) }      // the fibre and the grain darken it: a tinted card is lifted back to its colour, its texture a little softer
        }
        .drawingGroup()
    }

    var body: some View {
        Baked(key: "card/\(tint.map { String($0.hashValue) } ?? "plain")") { layers }
        .clipped()
        .overlay {
            // The site's emboss: a light line along the top edge and a faint dark one along the bottom, inside the card (along those two edges only: nothing at its sides).
            VStack(spacing: 0) {
                Rectangle().fill(.white.opacity(isTop ? 0.5 : 0)).frame(height: 1)
                Spacer(minLength: 0)
                Rectangle().fill(.black.opacity(isBottom ? 0.06 : 0)).frame(height: 1)
            }
        }
        .background(alignment: .bottom) {
            // The seam of shadow under the card (the site's `0 6px 8px`, lowered): a soft band just below its bottom edge, which fades out along it
            // toward both ends, as a blurred shadow does, so that it never ends in a hard edge.
            LinearGradient(stops: Self.seamStops, startPoint: .top, endPoint: .bottom)
                .frame(height: isBottom ? Self.seamHeight : 0)
                .mask(HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.seamHeight * 2)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.seamHeight * 2)
                })
                .offset(y: Self.seamHeight)
        }
        .allowsHitTesting(false)
    }

    private static let seamHeight: CGFloat = 5
    /// The seam's fall-off, quicker than a straight line, as a blur's.
    private static let seamStops: [Gradient.Stop] = [.init(color: seam, location: 0), .init(color: seam.opacity(0.45), location: 0.35), .init(color: seam.opacity(0.12), location: 0.7), .init(color: .clear, location: 1)]
}

/// The site's images, read once.
enum PaperTexture {
    private static let cache = NSCache<NSString, PlatformImage>()

    /// A picture stretched to cover what it is under, cropped to it, as the site's `background-size: cover`.
    static func covering(_ name: String) -> some View {
        Color.clear.overlay { image(name, side: nil).map { Image(platform: $0).resizable().scaledToFill() } }.clipped()
    }

    /// A tile repeated over what it is under, `side` points across.
    static func tiled(_ name: String, side: CGFloat) -> some View {
        Color.clear.overlay { image(name, side: side).map { Image(platform: $0).resizable(resizingMode: .tile) } }.clipped()
    }

    private static func image(_ name: String, side: CGFloat?) -> PlatformImage? {
        let key = "\(name)/\(side ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: name.hasSuffix("@2x") ? "png" : "jpg"), var image = PlatformImage(contentsOfFile: url.path) else { return nil }
        if let side {      // a tile is drawn at its own size in points
            #if canImport(AppKit)
            image.size = CGSize(width: side, height: side)
            #else
            if let cg = image.cgImage { image = UIImage(cgImage: cg, scale: CGFloat(cg.width) / side, orientation: .up) }
            #endif
        }
        cache.setObject(image, forKey: key)
        return image
    }
}

private extension Image {
    init(platform image: PlatformImage) {
        #if canImport(AppKit)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}
