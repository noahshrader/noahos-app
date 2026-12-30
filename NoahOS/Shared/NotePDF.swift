import Foundation
import ImageIO
import UniformTypeIdentifiers
import WebKit
#if canImport(AppKit)
import AppKit
#else
import PDFKit
import UIKit
#endif

/// A note as a PDF, the same on the Mac and the phone: the note is made into a page (`NoteHTML`, with its pictures and diagrams drawn into
/// it), which a web view lays out and the system's printing cuts into pages (the Mac's print operation, the phone's page renderer), written
/// to a file's worth of data. Nothing is sent anywhere and nothing is read from the workspace but the files the note itself embeds. Which note,
/// with what text, is the workspace's to say (`WorkspaceCore.noteToExport`); where the PDF goes is each app's (a save panel, a share sheet).
@MainActor enum NotePDF {
    /// What a menu calls it: the Mac's asks where to keep the file (so it ends in an ellipsis), the phone's shares it.
    #if os(macOS)
    static let menuTitle = "Export as PDF…"
    #else
    static let menuTitle = "Export as PDF"
    #endif

    /// A note to export: its title, its text as it is to be printed, and where the files it embeds are (nil: none are shown).
    struct Note {
        let title: String
        let text: String
        let embeds: EmbedSource?

        /// A name for the file, from the note's: no character a file name cannot have, and something if it has none.
        var fileName: String {
            let cleaned = String(title.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
            return (cleaned.isEmpty ? "Note" : String(cleaned.prefix(120))) + ".pdf"
        }
    }

    enum Failure: LocalizedError {
        case layout, pages
        var errorDescription: String? {
            switch self {
            case .layout: "The note could not be laid out for printing."
            case .pages: "The note could not be written as a PDF."
            }
        }
    }

    /// The note as a PDF, headed by its title. The text is read and the page written off the main actor (a long note takes a moment).
    static func data(of note: Note) async throws -> Data {
        let text = note.text
        let source = await offMain { NoteHTML.Source(text) }
        let assets = NoteHTML.Assets(embeds: await embeddedFiles(source.embeds, from: note.embeds), diagrams: await diagrams(source.diagrams))
        let title = note.title
        let html = await offMain { NoteHTML.document(title: title, source: source, assets: assets) }
        return try await pdf(fromHTML: html)
    }

    // MARK: What the page is made of

    /// The note's embedded files: each picture as the picture itself (kept to 1600 pixels, so that a page of photographs is not a file of
    /// them at full size), anything else as its name. An embed that is another note, or a file that is still in iCloud (which is not read:
    /// that would download it), is its name too; one that names nothing the workspace has, or more than one, is left for the page to mark.
    private static func embeddedFiles(_ refs: [EmbedRef], from source: EmbedSource?) async -> [EmbedRef: NoteHTML.Embed] {
        guard let source else { return [:] }
        var result: [EmbedRef: NoteHTML.Embed] = [:]
        for ref in refs {
            guard let resolution = source.locate(ref) else { result[ref] = .file(name: (ref.raw as NSString).lastPathComponent); continue }   // a note, not a file
            guard case .found(let path) = resolution else { continue }
            let url = source.root.appendingPathComponent(path), name = (path as NSString).lastPathComponent
            let picture = EmbedFinder.isImage(path) && !ICloudFile.isDataless(url) ? await offMain { pictureSource(at: url) } : nil
            result[ref] = picture.map(NoteHTML.Embed.picture) ?? .file(name: name)
        }
        return result
    }

    nonisolated private static func pictureSource(at url: URL) -> String? {
        PictureDecoder.decode(url, pixels: 1600).flatMap { dataAddress(of: $0, lossless: ["png", "gif"].contains(url.pathExtension.lowercased())) }
    }

    /// A picture as a `data:` address: PNG for one that must stay exact (a screenshot, a drawing, a diagram), JPEG for a photograph.
    nonisolated private static func dataAddress(of image: CGImage, lossless: Bool) -> String? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, (lossless ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, lossless ? nil : [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return "data:\(lossless ? "image/png" : "image/jpeg");base64,\((data as Data).base64EncodedString())"
    }

    /// The note's Mermaid diagrams, drawn by the app's renderer (in the light theme: the page is white) and made into pictures at twice their
    /// size; one Mermaid cannot read, or that takes longer than half a minute, is left to be printed as the code it is.
    private static func diagrams(_ sources: [String]) async -> [String: NoteHTML.Diagram] {
        var result: [String: NoteHTML.Diagram] = [:]
        for source in sources where result[source] == nil {
            if let diagram = await drawn(source), let picture = picture(of: diagram) { result[source] = picture }
        }
        return result
    }

    /// The diagram `source` describes: at once if the renderer has it, else once it has drawn it (it says so, once, to whoever asked).
    private static func drawn(_ source: String) async -> MermaidRenderer.Diagram? {
        let settled = Settled()
        func ask() -> MermaidRenderer.State { MermaidRenderer.shared.state(of: source, for: settled, whenSettled: { settled.signal() }) }
        let first = ask()
        guard case .pending = first else { return first.diagram }
        await settled.wait(atMost: .seconds(30))
        return ask().diagram
    }

    /// Waits for one signal, or for a time, whichever comes first.
    @MainActor private final class Settled {
        private var continuation: CheckedContinuation<Void, Never>?
        private var signalled = false

        func signal() {
            signalled = true
            continuation?.resume(); continuation = nil
        }

        func wait(atMost limit: Duration) async {
            guard !signalled else { return }
            await withCheckedContinuation { continuation = $0; Task { try? await Task.sleep(for: limit); self.signal() } }
        }
    }

    /// The diagram as a picture, trimmed of the white Mermaid leaves round it (a small diagram sits in the middle of the page it is drawn on), with the width
    /// it is shown at.
    private static func picture(of diagram: MermaidRenderer.Diagram) -> NoteHTML.Diagram? {
        guard let page = diagram.page(dark: false), page.getBoxRect(.mediaBox).width > 0 else { return nil }
        let scale = min(2, 3000 / max(diagram.size.width, diagram.size.height))
        let width = Int((diagram.size.width * scale).rounded(.up)), height = Int((diagram.size.height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.concatenate(page.getDrawingTransform(.mediaBox, rect: CGRect(x: 0, y: 0, width: width, height: height), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let drawn = context.makeImage() else { return nil }
        let image = inkBounds(of: context).flatMap { drawn.cropping(to: $0.insetBy(dx: -8 * scale, dy: -8 * scale).intersection(CGRect(x: 0, y: 0, width: width, height: height))) } ?? drawn
        return dataAddress(of: image, lossless: true).map { NoteHTML.Diagram(src: $0, width: max(1, Int((Double(image.width) / scale).rounded()))) }
    }

    /// Where anything that is not white is in a bitmap drawn on white, in its pixels from the top left; nil if it is all white.
    private static func inkBounds(of context: CGContext) -> CGRect? {
        guard let base = context.data else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self), stride = context.bytesPerRow
        var (minX, maxX, minY, maxY) = (context.width, -1, context.height, -1)
        for y in 0..<context.height {
            for x in 0..<context.width {
                let p = bytes + y * stride + x * 4
                if p[0] < 250 || p[1] < 250 || p[2] < 250 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            }
        }
        return maxX < minX ? nil : CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    // MARK: Laying the page out

    /// Loads `html` in a web view and waits until the page is done, its pictures decoded, and each heading bound to what follows it. (WebKit does not keep a heading with
    /// the block after it when it cuts the pages, so a heading at the foot of a page would be left alone there: each heading and the block under it are put in a box that is
    /// not cut, unless the two together are more than a third of a page, which a page could not be asked to keep whole. `aspect` is the height of a page's text over its width.)
    private static func load(_ html: String, in web: WKWebView, aspect: CGFloat) async throws {
        let waiter = LoadWaiter()
        web.navigationDelegate = waiter
        defer { web.navigationDelegate = nil }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            waiter.continuation = continuation
            web.loadHTMLString(html, baseURL: nil)
        }
        _ = try await web.callAsyncJavaScript("""
            await Promise.all(Array.from(document.images, i => i.decode().catch(() => {})));
            const limit = innerWidth * aspect / 3;
            const pairs = [];
            for (const heading of document.querySelectorAll('h1,h2,h3,h4,h5,h6')) {
              const next = heading.nextElementSibling;
              if (next && next.getBoundingClientRect().bottom - heading.getBoundingClientRect().top <= limit) pairs.push([heading, next]);
            }
            for (const [heading, next] of pairs) {
              if (heading.parentElement.classList.contains('keep') || next.parentElement.classList.contains('keep')) continue;
              const box = document.createElement('div');
              box.className = 'keep';
              heading.before(box);
              box.append(heading, next);
            }
            """, arguments: ["aspect": Double(aspect)], contentWorld: .page)
    }

    @MainActor private final class LoadWaiter: NSObject, WKNavigationDelegate {
        var continuation: CheckedContinuation<Void, Error>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
    }

    /// The room round the text on a page, in points: a little more at the sides than a word processor's, and the same above and below.
    private static let margin = (side: CGFloat(66), top: CGFloat(64), bottom: CGFloat(64))

    /// Where the text goes on a page of `paper`, from its top left.
    private static func textArea(on paper: CGSize) -> CGRect {
        CGRect(x: margin.side, y: margin.top, width: paper.width - 2 * margin.side, height: paper.height - margin.top - margin.bottom)
    }

    #if canImport(AppKit)
    /// The paper a page is: the system's (Letter or A4, as the Mac is set up).
    static var paper: CGSize { NSPrintInfo.shared.paperSize }

    /// The paper cut into pages by a print operation that saves to a file and shows nothing.
    private static func pdf(fromHTML html: String) async throws -> Data {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        let paper = info.paperSize, text = textArea(on: paper)
        info.leftMargin = margin.side; info.rightMargin = margin.side; info.topMargin = margin.top; info.bottomMargin = margin.bottom
        info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        info.horizontalPagination = .fit; info.verticalPagination = .automatic
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("NoahOS-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file

        // a print operation runs for a window: one that is never shown
        let content = CGRect(origin: .zero, size: text.size)
        let web = WKWebView(frame: content)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: paper), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        defer { window.contentView = nil }
        try await load(html, in: web, aspect: text.height / text.width)

        let operation = web.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = content
        let finished = PrintFinished()
        operation.runModal(for: window, delegate: finished, didRun: #selector(PrintFinished.finished(_:success:info:)), contextInfo: nil)
        guard await finished.success(), let data = try? Data(contentsOf: file), !data.isEmpty else { throw Failure.pages }
        return data
    }

    /// Hears that the print operation is done (the system calls it back, once, when the file is written).
    @MainActor private final class PrintFinished: NSObject {
        private var outcome: Bool?
        private var waiting: CheckedContinuation<Bool, Never>?
        @objc func finished(_ operation: NSPrintOperation, success: Bool, info: UnsafeMutableRawPointer?) {
            outcome = success
            waiting?.resume(returning: success); waiting = nil
        }
        func success() async -> Bool {
            if let outcome { return outcome }
            return await withCheckedContinuation { waiting = $0 }
        }
    }
    #else
    /// The paper a page is: Letter where the region uses it, A4 elsewhere.
    static var paper: CGSize {
        let letter: Set<String> = ["US", "CA", "MX", "PH", "CL", "CO", "VE", "CR", "GT", "PA", "DO", "PR"]
        return letter.contains(Locale.current.region?.identifier ?? "") ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
    }

    /// The paper cut into pages by the page renderer, from the web view's print formatter, and drawn into a PDF.
    private static func pdf(fromHTML html: String) async throws -> Data {
        let paper = paper, text = textArea(on: paper)
        // a web view lays its pages out for printing only in a window: in the app's, off the side of the screen
        guard let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first else { throw Failure.layout }
        let web = WKWebView(frame: CGRect(x: -paper.width - 100, y: 0, width: text.width, height: text.height))
        window.addSubview(web)
        defer { web.removeFromSuperview() }
        try await load(html, in: web, aspect: text.height / text.width)
        let links = try await links(in: web)

        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(web.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: CGRect(origin: .zero, size: paper)), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: text), forKey: "printableRect")
        let pages = renderer.numberOfPages
        guard pages > 0 else { throw Failure.pages }
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, CGRect(origin: .zero, size: paper), nil)
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
        for page in 0..<pages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: page, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        return linked(data as Data, links)
    }

    /// A link of the page: its words, where it goes, and how many times those words come before it in the page's text.
    private struct Link { let words: String, url: URL, before: Int }

    private static func links(in web: WKWebView) async throws -> [Link] {
        let found = try await web.callAsyncJavaScript("""
            const range = document.createRange();
            return Array.from(document.querySelectorAll('a[href]'), a => {
              range.setStart(document.body, 0);
              range.setEndBefore(a);
              const before = range.toString(), words = a.textContent.trim();
              let count = 0;
              for (let at = before.indexOf(words); words && at >= 0; at = before.indexOf(words, at + words.length)) count++;
              return [words, a.href, String(count)];
            });
            """, contentWorld: .page) as? [[String]]
        return (found ?? []).compactMap { link in
            guard link.count == 3, !link[0].isEmpty, let url = URL(string: link[1]), let before = Int(link[2]) else { return nil }
            return Link(words: link[0], url: url, before: before)
        }
    }

    /// The page renderer draws what is on the page and nothing of what a reader can do with it, so the links are put back: each on its own words, found in the PDF's text,
    /// which is the page's text in the same order (the link whose words came twice before it is on the third place they are found), and on each line it takes.
    private static func linked(_ data: Data, _ links: [Link]) -> Data {
        guard !links.isEmpty, let document = PDFDocument(data: data) else { return data }
        for link in links {
            let places = document.findString(link.words, withOptions: [])
            guard places.indices.contains(link.before) else { continue }
            for line in places[link.before].selectionsByLine() {
                guard let page = line.pages.first else { continue }
                let annotation = PDFAnnotation(bounds: line.bounds(for: page), forType: .link, withProperties: nil)
                annotation.url = link.url
                let border = PDFBorder()
                border.lineWidth = 0
                annotation.border = border
                annotation.color = .clear      // no box round it: the page already shows the link
                page.addAnnotation(annotation)
            }
        }
        return document.dataRepresentation() ?? data
    }
    #endif
}

private extension MermaidRenderer.State {
    var diagram: MermaidRenderer.Diagram? { if case .ready(let diagram) = self { diagram } else { nil } }
}
