import Foundation

/// A note as a page to print: the Markdown the editor shows, written as one self-contained HTML document with its own print style, which a
/// web view lays out in pages (`NotePDF`). Read-only and UI-free, over the same parse the editor styles from (`LivePreviewModel`), so a heading,
/// list, task, quote, code block, table or rule here is what it is there; what the editor draws from the workspace (pictures, diagrams) is given in
/// `Assets`, already made, so that this stays text in and text out.
///
/// What a printed note leaves out is deliberate: the frontmatter (the properties are for the app, not for a reader), a first heading that
/// only repeats the title, and anything that is a link inside the workspace (a wiki link or a relative link is shown as its words, since the reader
/// has no workspace to follow it in). Web links, which a PDF can follow, stay links.
nonisolated enum NoteHTML {
    /// What an embedded file is on the page.
    enum Embed: Equatable, Sendable {
        /// A picture, as the `src` it is drawn from (a `data:` address: the page is loaded from no folder, so a file is never read from it).
        case picture(src: String)
        /// A file that is not a picture (or one that is not shown): a small chip with its name.
        case file(name: String)
    }

    /// A diagram, drawn: the picture and the width it is meant to be shown at, in CSS pixels.
    struct Diagram: Equatable, Sendable {
        let src: String
        let width: Int
    }

    /// What the note's files and diagrams are, made by whoever knows the workspace.
    struct Assets: Equatable, Sendable {
        var embeds: [EmbedRef: Embed] = [:]
        /// By the source written in the note's `mermaid` block (`MermaidBlock.source`).
        var diagrams: [String: Diagram] = [:]
        init(embeds: [EmbedRef: Embed] = [:], diagrams: [String: Diagram] = [:]) { self.embeds = embeds; self.diagrams = diagrams }
    }

    /// A note's text, parsed once: what the page needs from the workspace is read from it, and then the page.
    struct Source: Sendable {
        let text: String
        let model: LivePreviewModel

        init(_ text: String) { self.text = text; model = LivePreviewModel.parse(text) }

        /// Every file embed in the note (a picture or any other), once each, in the order they come: what `Assets.embeds` is to hold.
        var embeds: [EmbedRef] {
            var seen = Set<EmbedRef>(), refs: [EmbedRef] = []
            for line in model.lines {
                for inline in line.inlines {
                    if case .embed(let ref, _) = inline.kind, seen.insert(ref).inserted { refs.append(ref) }
                }
            }
            return refs
        }

        /// The sources of the note's diagrams: what `Assets.diagrams` is to hold.
        var diagrams: [String] { model.mermaid.map(\.source) }
    }

    // MARK: The page

    /// The whole document, headed by the note's title.
    static func document(title: String, source: Source, assets: Assets = Assets()) -> String {
        let body = Renderer(source: source, title: title, assets: assets).body()
        return """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>\(stylesheet)</style></head>
        <body><header><h1 class="title">\(escape(title))</h1></header><main>\(body)</main></body></html>
        """
    }

    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf16.count)
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    // MARK: The print style

    /// The type is the app's scale (`Typography`), at the size a printed page is read at; the leading is looser than the editor's, which is set
    /// for a screen. Colours are fixed, whatever the appearance of the app: paper is white.
    static var stylesheet: String {
        let t = Typography(base: 11)
        func pt(_ value: CGFloat) -> String { "\(Double(value))pt" }
        func em(_ value: CGFloat) -> String { String(format: "%.2fem", Double(value)) }
        let h = (1...6).map { level in
            """
            h\(level){font-size:\(pt(t.size(.heading(level))));line-height:\(String(format: "%.2f", Double([1.2, 1.25, 1.3, 1.35, 1.4, 1.4][level - 1])));\
            margin:\(pt(t.spaceBefore(heading: level) * 1.3)) 0 \(pt(t.spaceAfter(heading: level) * 1.4));}
            """
        }.joined(separator: "\n")
        return """
        *{box-sizing:border-box;-webkit-print-color-adjust:exact;print-color-adjust:exact}
        html{-webkit-text-size-adjust:100%}
        body{margin:0;color:#1d1d1f;background:#fff;font:\(pt(t.size(.body))) -apple-system,"SF Pro Text","Helvetica Neue",Helvetica,Arial,sans-serif;line-height:1.5;\
        font-kerning:normal;text-rendering:optimizeLegibility;overflow-wrap:break-word;word-wrap:break-word}
        header{margin:0 0 \(pt(t.base * 1.4));padding-bottom:\(pt(t.base * 0.8));border-bottom:0.5pt solid #d2d2d7}
        .title{font-size:\(pt(t.size(.pageTitle) * 1.3));line-height:1.15;font-weight:700;letter-spacing:-0.01em;margin:0}
        h1,h2,h3,h4,h5,h6{font-weight:700;letter-spacing:-0.005em;break-after:avoid;page-break-after:avoid;break-inside:avoid;page-break-inside:avoid}
        main>:first-child,main>.keep:first-child>:first-child{margin-top:0}
        .keep{break-inside:avoid;page-break-inside:avoid}
        \(h)
        h6{color:#6e6e73}
        p{margin:0 0 \(pt(t.base * 0.7));orphans:3;widows:3}
        a{color:#0a64c8;text-decoration:none;border-bottom:0.5pt solid rgba(10,100,200,.35)}
        .tag{color:#0a64c8}
        strong{font-weight:650}
        del{color:#6e6e73}
        mark{background:#fff2a8;color:inherit;padding:0 .15em;border-radius:.2em}
        code{font:\(em(t.size(.code) / t.size(.body)))/1.4 ui-monospace,"SF Mono",Menlo,monospace;background:#f2f2f4;padding:.08em .3em;border-radius:\(pt(t.inlineCodeRadius));\
        overflow-wrap:anywhere}
        pre{margin:0 0 \(pt(t.base * 0.8));padding:\(pt(t.codeBlockPadding + 3)) \(pt(t.codeBlockPadding + 4));background:#f5f5f7;border:0.5pt solid #e5e5ea;\
        border-radius:\(pt(t.codeBlockRadius));white-space:pre-wrap;overflow-wrap:anywhere;break-inside:avoid;page-break-inside:avoid}
        pre code{background:none;padding:0;border-radius:0;font-size:\(pt(t.size(.codeBlock)));line-height:1.45}
        ul,ol{margin:0 0 \(pt(t.base * 0.7));padding-left:\(pt(t.listColumn * 1.1))}
        li ul,li ol{margin:\(pt(t.base * 0.15)) 0 0}
        li{margin:0 0 \(pt(t.base * 0.2));break-inside:avoid;page-break-inside:avoid}
        li::marker{color:#6e6e73}
        li.task{list-style:none}
        li.task{position:relative}
        li.task>.box{position:absolute;left:-\(pt(t.listColumn * 0.9));top:.22em;width:\(pt(t.checkboxSide * 0.82));height:\(pt(t.checkboxSide * 0.82));\
        border:1pt solid #8e8e93;border-radius:50%}
        li.task>.box.done{background:#0a64c8;border-color:#0a64c8}
        li.task>.box.done::after{content:"";position:absolute;left:31%;top:14%;width:26%;height:50%;border:solid #fff;border-width:0 1.3pt 1.3pt 0;transform:rotate(45deg)}
        blockquote{margin:0 0 \(pt(t.base * 0.7));padding:0 0 0 \(pt(t.quoteStep * 0.9));border-left:2.5pt solid #d2d2d7;color:#424245;break-inside:avoid;page-break-inside:avoid}
        blockquote blockquote{margin-top:\(pt(t.base * 0.3));margin-bottom:0}
        hr{border:0;border-top:0.5pt solid #c7c7cc;margin:\(pt(t.base * 1.1)) 0}
        table{border-collapse:collapse;width:100%;margin:0 0 \(pt(t.base * 0.9));font-size:\(pt(t.size(.body) * 0.95));break-inside:avoid;page-break-inside:avoid}
        thead{display:table-header-group}
        th,td{padding:\(pt(t.tableCellPaddingY * 0.8)) \(pt(t.tableCellPaddingX * 0.9));border:0.5pt solid #d2d2d7;vertical-align:top;text-align:left}
        th{background:#f5f5f7;font-weight:650}
        tr{break-inside:avoid;page-break-inside:avoid}
        figure{margin:\(pt(t.embedGap)) 0 \(pt(t.base * 0.8));text-align:left;break-inside:avoid;page-break-inside:avoid}
        img{max-width:100%;height:auto;max-height:230mm;border-radius:\(pt(t.codeBlockRadius * 0.6))}
        figure.diagram{margin:\(pt(t.diagramMargin)) 0}
        figure.diagram img{border-radius:0}
        p img{vertical-align:middle}
        .chip{display:inline-block;font-size:\(pt(t.size(.listDetail) + 1));padding:.1em .6em;border:0.5pt solid #d2d2d7;border-radius:.5em;color:#424245;background:#f5f5f7}
        .chip.missing{color:#8e8e93;border-style:dashed}
        """
    }

    // MARK: Rendering

    private struct Renderer {
        let title: String, assets: Assets
        let ns: NSString
        let model: LivePreviewModel

        init(source: Source, title: String, assets: Assets) {
            self.title = title; self.assets = assets
            ns = source.text as NSString
            model = source.model
        }

        private func lineText(_ index: Int) -> String { ns.substring(with: model.lines[index].range) }

        /// The words of a line: from where its own text starts, as the editor does.
        private func content(of index: Int) -> NSRange {
            let line = model.lines[index]
            return NSRange(location: line.textStart, length: NSMaxRange(line.range) - line.textStart)
        }

        private func isBlank(_ index: Int) -> Bool {
            let line = model.lines[index]
            guard line.kind == .paragraph else { return false }
            return ns.substring(with: line.range).trimmingCharacters(in: .whitespaces).isEmpty
        }

        private func inline(_ range: NSRange, of index: Int) -> String {
            InlineWriter(ns: ns, assets: assets).write(range, model.lines[index].inlines)
        }

        /// A plain line's words, without the indentation it starts with (which is not part of them).
        private func unindented(_ index: Int) -> String {
            let range = model.lines[index].range
            var start = range.location
            while start < NSMaxRange(range), ns.character(at: start) == 0x20 || ns.character(at: start) == 0x09 { start += 1 }
            return inline(NSRange(location: start, length: NSMaxRange(range) - start), of: index)
        }

        func body() -> String {
            var out = ""
            let lines = model.lines
            let codeByOpener = Dictionary(model.codeBlocks.map { ($0.opener, $0) }, uniquingKeysWith: { a, _ in a })
            let diagramByOpener = Dictionary(model.mermaid.map { ($0.lines.lowerBound, $0) }, uniquingKeysWith: { a, _ in a })
            let tableByStart = Dictionary(model.tables.map { ($0.lines.lowerBound, $0) }, uniquingKeysWith: { a, _ in a })
            var paragraph: [String] = []
            var seenContent = false
            func flushParagraph() {
                guard !paragraph.isEmpty else { return }
                out += "<p>" + paragraph.joined(separator: "<br>") + "</p>"
                paragraph = []
            }
            var i = 0
            while i < lines.count {
                let line = lines[i]
                switch line.kind {
                case .frontmatter:
                    i += 1
                case .paragraph:
                    if isBlank(i) { flushParagraph(); i += 1; continue }
                    seenContent = true
                    if let sole = line.soleEmbed {
                        flushParagraph()
                        out += figure(for: sole.ref, width: sole.width)
                    } else {
                        paragraph.append(unindented(i))
                    }
                    i += 1
                case .heading(let level):
                    flushParagraph()
                    let range = content(of: i)
                    let words = ns.substring(with: range).trimmingCharacters(in: .whitespaces)
                    defer { i += 1 }
                    // the note's title is printed above; a first heading that says the same is not said twice
                    if !seenContent, level == 1, Self.same(words, title) { seenContent = true; continue }
                    seenContent = true
                    out += "<h\(level)>\(inline(range, of: i))</h\(level)>"
                case .rule:
                    flushParagraph(); seenContent = true
                    out += "<hr>"; i += 1
                case .quote:
                    flushParagraph(); seenContent = true
                    i = writeQuote(from: i, into: &out)
                case .bullet, .ordered, .task:
                    flushParagraph(); seenContent = true
                    i = writeList(from: i, into: &out)
                case .fence, .code:
                    flushParagraph(); seenContent = true
                    guard let block = codeByOpener[i] else { i += 1; continue }
                    if let diagram = diagramByOpener[i], let drawn = assets.diagrams[diagram.source] {
                        out += "<figure class=\"diagram\"><img src=\"\(drawn.src)\" alt=\"Diagram\" style=\"width:\(drawn.width)px\"></figure>"
                    } else {
                        let end = block.closer ?? block.last + 1
                        let code = end > block.opener + 1 ? (block.opener + 1..<end).map(lineText).joined(separator: "\n") : ""
                        out += "<pre><code>\(NoteHTML.escape(code))</code></pre>"
                    }
                    i = block.last + 1
                case .table:
                    flushParagraph(); seenContent = true
                    guard let block = tableByStart[i] else { i += 1; continue }
                    out += writeTable(block.table)
                    i = block.lines.upperBound + 1
                }
            }
            flushParagraph()
            return out
        }

        /// Whether two headings say the same, ignoring case, accents and the space round them.
        private static func same(_ a: String, _ b: String) -> Bool {
            func key(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines) }
            return key(a) == key(b)
        }

        // MARK: Pieces

        private func figure(for ref: EmbedRef, width: Int?) -> String {
            switch assets.embeds[ref] {
            case .picture(let src)?:
                let style = width.map { " style=\"width:\($0)px\"" } ?? ""
                return "<figure><img src=\"\(src)\" alt=\"\(NoteHTML.escape(Self.name(of: ref)))\"\(style)></figure>"
            case .file(let name)?:
                return "<figure><span class=\"chip\">\(NoteHTML.escape(name))</span></figure>"
            case nil:
                return "<figure><span class=\"chip missing\">\(NoteHTML.escape(Self.name(of: ref)))</span></figure>"
            }
        }

        fileprivate static func name(of ref: EmbedRef) -> String { (ref.raw as NSString).lastPathComponent }

        /// A run of quote lines, as nested quotes: a line deeper than the last opens one, a shallower one closes some; an empty line ends the paragraph.
        private func writeQuote(from start: Int, into out: inout String) -> Int {
            var depth = 0, paragraphOpen = false, i = start
            func closeParagraph() { if paragraphOpen { out += "</p>"; paragraphOpen = false } }
            while i < model.lines.count, case .quote(let d) = model.lines[i].kind {
                if d != depth {
                    closeParagraph()
                    while depth < d { out += "<blockquote>"; depth += 1 }
                    while depth > d { out += "</blockquote>"; depth -= 1 }
                }
                let range = content(of: i)
                if ns.substring(with: range).trimmingCharacters(in: .whitespaces).isEmpty { closeParagraph() }
                else {
                    out += paragraphOpen ? "<br>" : "<p>"
                    paragraphOpen = true
                    out += inline(range, of: i)
                }
                i += 1
            }
            closeParagraph()
            while depth > 0 { out += "</blockquote>"; depth -= 1 }
            return i
        }

        private struct OpenList { let indent: Int, tag: String }

        /// A run of list lines (bullets, numbers and tasks, nested by their indentation, with indented lines under an item as more of its
        /// words, and blank lines between items that are followed by more of the list). Returns the first line after it.
        private func writeList(from start: Int, into out: inout String) -> Int {
            var stack: [OpenList] = []
            var i = start
            func isItem(_ index: Int) -> Bool {
                switch model.lines[index].kind { case .bullet, .ordered, .task: true; default: false }
            }
            func closeTop() { if let top = stack.popLast() { out += "</li></\(top.tag)>" } }
            while i < model.lines.count {
                let line = model.lines[i]
                if isItem(i) {
                    let tag: String, number: Int?
                    var task: Bool?
                    switch line.kind {
                    case .ordered:
                        tag = "ol"
                        number = Int(ns.substring(with: NSRange(location: line.markerStart, length: line.textStart - line.markerStart)).prefix { $0.isNumber })
                    case .task(let checked): tag = "ul"; number = nil; task = checked
                    default: tag = "ul"; number = nil
                    }
                    while let top = stack.last, top.indent > line.indent { closeTop() }
                    if let top = stack.last, top.indent == line.indent {
                        if top.tag == tag { out += "</li>" }
                        else { closeTop(); out += open(tag, number); stack.append(OpenList(indent: line.indent, tag: tag)) }
                    } else {
                        out += open(tag, number); stack.append(OpenList(indent: line.indent, tag: tag))
                    }
                    if let task { out += "<li class=\"task\"><span class=\"box\(task ? " done" : "")\"></span>" } else { out += "<li>" }
                    out += inline(content(of: i), of: i)
                    i += 1
                } else if line.kind == .paragraph, !isBlank(i), let top = stack.last, line.indent > top.indent {
                    out += "<br>" + unindented(i)
                    i += 1
                } else if isBlank(i) {
                    var next = i
                    while next < model.lines.count, isBlank(next) { next += 1 }
                    guard next < model.lines.count, isItem(next) else { break }
                    i = next
                } else {
                    break
                }
            }
            while !stack.isEmpty { closeTop() }
            return i
        }

        private func open(_ tag: String, _ number: Int?) -> String {
            if tag == "ol", let number, number != 1 { return "<ol start=\"\(number)\">" }
            return "<\(tag)>"
        }

        private func writeTable(_ table: MarkdownTable) -> String {
            func cell(_ tag: String, _ column: Int, _ source: String) -> String {
                let model = LivePreviewModel.parse(cell: source)
                let cellText = source as NSString
                let html = model.lines.first.map { InlineWriter(ns: cellText, assets: assets).write(NSRange(location: 0, length: cellText.length), $0.inlines) } ?? ""
                let align: String
                switch table.alignments[column] { case .center: align = " style=\"text-align:center\""; case .right: align = " style=\"text-align:right\""; default: align = "" }
                return "<\(tag)\(align)>\(html)</\(tag)>"
            }
            var out = "<table><thead><tr>" + table.rows[0].enumerated().map { cell("th", $0.offset, $0.element) }.joined() + "</tr></thead><tbody>"
            for row in table.rows.dropFirst() {
                out += "<tr>" + row.enumerated().map { cell("td", $0.offset, $0.element) }.joined() + "</tr>"
            }
            return out + "</tbody></table>"
        }
    }

    // MARK: Inline elements

    /// The words of a line, or a table's cell, with the elements in them: nested ones inside the ones that hold them, anything left as text.
    private struct InlineWriter {
        let ns: NSString
        let assets: Assets

        func write(_ range: NSRange, _ inlines: [PreviewInline]) -> String {
            let items = inlines.filter { $0.range.location >= range.location && NSMaxRange($0.range) <= NSMaxRange(range) }
                .sorted { $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length }
            var out = "", position = range.location, k = 0
            while k < items.count {
                let item = items[k]
                if item.range.location < position { k += 1; continue }
                out += plain(NSRange(location: position, length: item.range.location - position))
                let inside = items[(k + 1)...].filter { $0.range.location >= item.content.location && NSMaxRange($0.range) <= NSMaxRange(item.content) }
                out += wrap(item, nested: Array(inside))
                position = NSMaxRange(item.range)
                k += 1
                while k < items.count, items[k].range.location < position { k += 1 }
            }
            return out + plain(NSRange(location: position, length: NSMaxRange(range) - position))
        }

        /// Text between elements: `\*` is a star, a `<br>` a break (as Obsidian writes one into a table's cell), and the rest is as written.
        private func plain(_ range: NSRange) -> String {
            guard range.length > 0 else { return "" }
            let raw = ns.substring(with: range)
            let unescaped = raw.contains("\\") ? Self.replacing(Self.backslashEscape, in: raw, with: "$1") : raw
            let html = NoteHTML.escape(unescaped)
            return html.contains("&lt;") ? Self.replacing(Self.lineBreak, in: html, with: "<br>") : html
        }

        private static let backslashEscape = try! NSRegularExpression(pattern: #"\\([!-/:-@\[-`{-~])"#)
        private static let lineBreak = try! NSRegularExpression(pattern: #"&lt;br\s*/?&gt;"#, options: .caseInsensitive)

        private static func replacing(_ pattern: NSRegularExpression, in text: String, with template: String) -> String {
            pattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
        }

        private func wrap(_ item: PreviewInline, nested: [PreviewInline]) -> String {
            func inner() -> String { write(item.content, nested) }
            switch item.kind {
            case .bold: return "<strong>\(inner())</strong>"
            case .italic: return "<em>\(inner())</em>"
            case .boldItalic: return "<strong><em>\(inner())</em></strong>"
            case .strike: return "<del>\(inner())</del>"
            case .highlight: return "<mark>\(inner())</mark>"
            case .code: return "<code>\(NoteHTML.escape(ns.substring(with: item.content)))</code>"
            case .tag: return "<span class=\"tag\">\(NoteHTML.escape(ns.substring(with: item.range)))</span>"
            case .wikiLink(let target, let heading):
                var shown = ns.substring(with: item.content)
                if let heading, shown == "\(target)#\(heading)" { shown = "\(target) › \(heading)" }
                return "<span class=\"wiki\">\(NoteHTML.escape(shown))</span>"
            case .link(let href):
                guard let url = Self.webAddress(href) else { return "<span class=\"wiki\">\(inner())</span>" }
                return "<a href=\"\(NoteHTML.escape(url))\">\(inner())</a>"
            case .embed(let ref, let width):
                switch assets.embeds[ref] {
                case .picture(let src)?:
                    let style = width.map { " style=\"width:\($0)px\"" } ?? ""
                    return "<img src=\"\(src)\" alt=\"\(NoteHTML.escape(Renderer.name(of: ref)))\"\(style)>"
                case .file(let name)?: return "<span class=\"chip\">\(NoteHTML.escape(name))</span>"
                case nil: return "<span class=\"chip missing\">\(NoteHTML.escape(Renderer.name(of: ref)))</span>"
                }
            }
        }

        /// A link's address if it is one a PDF can follow (the web, or mail); a workspace's own address is no link on paper.
        private static func webAddress(_ written: String) -> String? {
            var h = written.trimmingCharacters(in: .whitespaces)
            if h.hasPrefix("<"), let end = h.firstIndex(of: ">") { h = String(h[h.index(after: h.startIndex)..<end]) }
            else if let title = h.range(of: " \"") { h = String(h[..<title.lowerBound]) }
            let lower = h.lowercased()
            return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") ? h : nil
        }
    }
}

