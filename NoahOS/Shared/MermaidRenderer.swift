import WebKit
import CoreGraphics

/// Draws Mermaid diagrams, with Mermaid itself (the library's own `mermaid.min.js`, kept in the app, so nothing is fetched and nothing
/// leaves the device): a web view that is never shown lays the diagram out, and what it draws is kept as a PDF page, which stays sharp at
/// any size and is drawn by `MermaidLook`. A diagram is drawn twice, in Mermaid's light theme and in its dark one, so that it follows the
/// appearance of the window it is shown in without being made again.
///
/// Diagrams are drawn one at a time, the first time they are asked for and not again while the app runs (a diagram is its source text; the
/// same source in two notes is one diagram). A source that Mermaid cannot read is remembered as such, so it is shown as the code it is. The
/// drawn ones that have gone longest unused are let go past `kept` (each edit of a diagram's source is a new one), and drawn again if asked for.
@MainActor final class MermaidRenderer: NSObject {
    static let shared = MermaidRenderer()

    /// A diagram, drawn.
    final class Diagram {
        /// Its natural size, in points (CSS pixels).
        let size: CGSize
        private let light: CGPDFDocument, dark: CGPDFDocument

        fileprivate init(size: CGSize, light: CGPDFDocument, dark: CGPDFDocument) { self.size = size; self.light = light; self.dark = dark }

        func page(dark isDark: Bool) -> CGPDFPage? { (isDark ? dark : light).page(at: 1) }
    }

    enum State {
        case ready(Diagram)
        case pending
        /// Mermaid could not read the source (or drawing it failed).
        case failed
    }

    private enum Entry {
        case ready(Diagram)
        case failed
    }

    private var entries: [String: Entry] = [:]
    /// The sources of the drawn diagrams, the one used longest ago first.
    private var drawn: [String] = []
    private static let kept = 32
    /// Sources waiting to be drawn, with who to tell when each has been (either way).
    private var queue: [String] = []
    private var waiting: [String: [ObjectIdentifier: () -> Void]] = [:]
    private var isWorking = false

    private var loading: Task<Void, Error>?
    private lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        if let library = Self.library {
            configuration.userContentController.addUserScript(WKUserScript(source: library + "\n" + Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 2000, height: 2000), configuration: configuration)
        #if canImport(AppKit)
        view.setValue(false, forKey: "drawsBackground")
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        #endif
        return view
    }()

    /// Mermaid itself, as kept in the app's resources.
    private static let library: String? = Bundle.main.url(forResource: "mermaid.min", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// What `renderDiagram` does, in the page: Mermaid draws the source into an SVG, which is put in the page at its own size, and its
    /// size is reported. Mermaid is told to draw nothing for a source it cannot read (it throws instead).
    private static let script = """
    window.renderDiagram = async (source, dark) => {
      const library = __esbuild_esm_mermaid_nm.mermaid;
      const mermaid = library.default || library;
      mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true,
                           theme: dark ? 'dark' : 'default', fontFamily: '-apple-system, "SF Pro Text", Helvetica, sans-serif' });
      document.body.replaceChildren();
      window.diagramCount = (window.diagramCount || 0) + 1;
      const { svg } = await mermaid.render('diagram' + window.diagramCount, source);
      const holder = document.createElement('div');
      holder.innerHTML = svg;
      document.body.append(holder);
      const element = holder.querySelector('svg');
      const box = element.viewBox.baseVal;
      const width = Math.ceil(box.width), height = Math.ceil(box.height);
      element.style.maxWidth = 'none';
      element.setAttribute('width', width);
      element.setAttribute('height', height);
      return { width, height };
    };
    """

    // MARK: Asking

    /// The diagram that `source` describes, if it has been drawn; if not, `.pending` and it is drawn, and `whenSettled` is called when
    /// it has been (or has been found unreadable), when `owner` should ask for it again. An owner that asks again while it waits is told once.
    func state(of source: String, for owner: AnyObject, whenSettled: @escaping () -> Void) -> State {
        switch entries[source] {
        case .ready(let diagram):
            if let i = drawn.firstIndex(of: source), i != drawn.count - 1 { drawn.append(drawn.remove(at: i)) }
            return .ready(diagram)
        case .failed: return .failed
        case nil:
            waiting[source, default: [:]][ObjectIdentifier(owner)] = whenSettled
            if !queue.contains(source) { queue.append(source) }
            if !isWorking { Task { await work() } }
            return .pending
        }
    }

    private func work() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        while !queue.isEmpty {
            let source = queue.removeFirst()
            let diagram = try? await render(source)
            entries[source] = diagram.map(Entry.ready) ?? .failed
            if diagram != nil {
                drawn.append(source)
                if drawn.count > Self.kept { entries[drawn.removeFirst()] = nil }
            }
            for done in (waiting.removeValue(forKey: source) ?? [:]).values { done() }
        }
    }

    // MARK: Drawing

    private func render(_ source: String) async throws -> Diagram {
        try await load()
        var size = CGSize.zero
        var documents: [CGPDFDocument] = []
        for dark in [false, true] {
            let result = try await webView.callAsyncJavaScript("return await renderDiagram(source, dark)", arguments: ["source": source, "dark": dark], contentWorld: .page)
            guard let measured = result as? [String: Any], let width = measured["width"] as? Double, let height = measured["height"] as? Double, width > 0, height > 0 else { throw Failure.unreadable }
            size = CGSize(width: width, height: height)
            webView.frame = CGRect(origin: .zero, size: size)
            let configuration = WKPDFConfiguration()
            configuration.rect = CGRect(origin: .zero, size: size)
            let data = try await webView.pdf(configuration: configuration)
            guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider), document.numberOfPages > 0 else { throw Failure.unreadable }
            documents.append(document)
        }
        return Diagram(size: size, light: documents[0], dark: documents[1])
    }

    private enum Failure: Error { case unreadable, noLibrary }

    /// Loads the page that Mermaid runs in, once.
    private func load() async throws {
        if let loading { return try await loading.value }
        let task = Task { @MainActor in
            guard Self.library != nil else { throw Failure.noLibrary }
            let loader = PageLoader()
            webView.navigationDelegate = loader
            try await loader.load(webView)
            webView.navigationDelegate = nil
        }
        loading = task
        return try await task.value
    }

    /// Waits for the page to be loaded.
    @MainActor private final class PageLoader: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?

        func load(_ view: WKWebView) async throws {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                view.loadHTMLString("<!DOCTYPE html><html><body style=\"margin:0;background:transparent\"></body></html>", baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { continuation?.resume(throwing: error); continuation = nil }
    }
}
