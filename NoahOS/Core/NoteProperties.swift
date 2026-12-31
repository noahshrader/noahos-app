import Foundation

/// One property of a note, read from its frontmatter: what the properties block at the top of a note shows. The note's text is
/// never changed by any of this.
nonisolated struct NoteProperty: Equatable, Sendable {
    enum Value: Equatable, Sendable {
        case text(String)
        /// A date written `2026-12-15`, or with a time `2026-12-15T09:30`, in the local time zone.
        case date(Date, hasTime: Bool)
        case list([String])
        /// The note's tags (`tags:`), without their `#`.
        case tags([String])

        /// The value as text to be edited: what is drawn and what the field has. Nil for a date, which is chosen, not typed.
        var editableText: String? {
            switch self {
            case .text(let text): text
            case .list(let items): items.joined(separator: ", ")
            case .tags(let tags): tags.map { "#" + $0 }.joined(separator: " ")
            case .date: nil
            }
        }

        /// This value of the same kind, from text that was typed: a list's items are apart by commas, tags by spaces or commas.
        func replacingText(_ typed: String) -> Value {
            switch self {
            case .text: .text(typed.trimmingCharacters(in: .whitespacesAndNewlines))
            case .list: .list(typed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            case .tags: .tags(typed.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { NoteProperties.tag(String($0)) }.filter { !$0.isEmpty })
            case .date: self
            }
        }
    }

    /// The property as it is written in a note, replacing what was there (`range`): its name as it was, and its value in quotes, a
    /// list one item to a line.
    var yaml: String {
        func quoted(_ text: String) -> String { NoteProperties.quoted(text) }
        switch value {
        case .text(let text): return "\(key): \(quoted(text))"
        case .date(let date, let hasTime): return "\(key): \(quoted(NoteProperties.written(date, hasTime: hasTime)))"
        case .list(let items), .tags(let items): return items.isEmpty ? "\(key): []" : "\(key):\n" + items.map { " - \(quoted($0))" }.joined(separator: "\n")
        }
    }

    /// The web address this property is, when it is one: the whole of its text. A URL property (`source_url`, `url`) is one whatever is
    /// typed in it, once it has a host (`https://` is put before one that names no scheme, as a link's is); any other text is one only
    /// if it is written as an address, `http://` or `https://`. A link here is the address alone, with no text of its own.
    var webAddress: URL? {
        guard case .text(let text) = value, let address = Formatting.linkAddress(text) else { return nil }
        let isURLProperty = ["source_url", "url"].contains(key.lowercased())
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isURLProperty || ["http://", "https://"].contains(where: written.hasPrefix),
              let url = URL(string: address), url.host?.isEmpty == false, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    /// The name as written in the note (`source_url`).
    let key: String
    let value: Value
    /// Where it is written: from the start of its first line to the end of its last, without the line break, in the text it was read
    /// from (`NoteProperties.parse`), and in the note once `shifted`.
    var range = NSRange(location: 0, length: 0)

    func shifted(by offset: Int) -> NoteProperty {
        NoteProperty(key: key, value: value, range: NSRange(location: range.location + offset, length: range.length))
    }

    /// The name as it is shown: its words apart and in sentence case (`Granola ID`), with `source_url` as just `URL`. A word that has
    /// capitals inside it (`iPhone`) is left as written.
    var name: String {
        if let definition = PropertyCatalog.definition(for: key) { return definition.label }
        let words = key.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " }).map(String.init)
        return words.enumerated().map { index, word in
            let lower = word.lowercased()
            if Self.acronyms.contains(lower) { return lower.uppercased() }
            let shown = word.dropFirst().contains(where: \.isUppercase) ? word : lower
            return index == 0 ? shown.prefix(1).uppercased() + shown.dropFirst() : shown
        }.joined(separator: " ")
    }

    private static let acronyms: Set<String> = ["url", "id", "uri", "uuid"]
}

/// What the menus ask of a note's properties: to enable them (give the note the default ones) or to disable them (take them out).
nonisolated enum PropertiesChange: Sendable {
    case add, remove

    /// What the menus call it.
    var title: String { self == .add ? "Enable Properties" : "Disable Properties" }
}

/// The frontmatter of a note, as properties: the YAML a note's properties are written in, as far as notes use it. Anything it does
/// not understand (nested properties, anchors, tags) makes the whole block not properties, so that it stays as written, in full,
/// and nothing is ever hidden that cannot be shown.
nonisolated enum NoteProperties {
    /// What can be done with a note's properties as its text is: enable them when it has no frontmatter, disable them when it has
    /// properties that are shown, nothing when its frontmatter is shown as written.
    static func change(for text: String) -> PropertiesChange? { change(for: text, shown: block(in: text) != nil) }

    /// The same, when whether the properties are shown is already known (the editor's model has parsed the text: it is not read again for every key).
    static func change(for text: String, shown: @autoclosure () -> Bool) -> PropertiesChange? {
        guard text.hasPrefix("---") else { return .add }   // frontmatter starts the note or is not there: this is all that is read of most notes
        return shown() ? .remove : nil
    }

    /// The note's frontmatter read as properties: from its opening fence to the end of its closing one, the properties with their
    /// ranges in the note, and where its closing fence's line starts.
    struct Layout {
        let block: NSRange
        let properties: [NoteProperty]
        let closing: Int
    }

    /// The frontmatter of `text`, at `front` (`MarkdownBlocks`), when everything in it can be shown as properties.
    static func layout(in text: NSString, frontmatter front: NSRange) -> Layout? {
        let opening = text.lineRange(for: NSRange(location: front.location, length: 0))
        let closing = text.lineRange(for: NSRange(location: NSMaxRange(front) - 1, length: 0))
        let inner = NSRange(location: NSMaxRange(opening), length: closing.location - NSMaxRange(opening))
        guard closing.location > NSMaxRange(opening), let properties = parse(text.substring(with: inner)), !properties.isEmpty else { return nil }
        return Layout(block: front, properties: properties.map { $0.shifted(by: inner.location) }, closing: closing.location)
    }

    private static func layout(of text: String) -> Layout? {
        MarkdownBlocks.scan(text).frontmatter.flatMap { layout(in: text as NSString, frontmatter: $0) }
    }

    /// The range of the note's properties, if it has any that are shown.
    static func block(in text: String) -> NSRange? { layout(of: text)?.block }

    /// What a menu's Enable or Disable Properties does to `text`: the edit that gives the note its default properties or takes them out.
    static func edit(_ change: PropertiesChange, in text: String, on date: Date) -> TextEdit? {
        switch change {
        case .add: addition(to: text, on: date)
        case .remove: removal(from: text)
        }
    }

    /// Enables or disables the properties of a note in its file (`NoteWriter.rewrite`): for a note that is not open, where there is no
    /// editor to make the change.
    static func apply(_ change: PropertiesChange, toFileAt url: URL, on date: Date) throws {
        try NoteWriter.rewrite(fileAt: url) { text in edit(change, in: text, on: date)?.applied(to: text) }
    }

    /// Taking the properties out of the note: its frontmatter and the line breaks after it. Nil if it has none that are shown.
    static func removal(from text: String) -> TextEdit? {
        layout(of: text).map { removal(of: $0.block, from: text as NSString) }
    }

    private static func removal(of block: NSRange, from text: NSString) -> TextEdit {
        var end = NSMaxRange(block)
        while end < text.length, text.character(at: end) == 10 || text.character(at: end) == 13 { end += 1 }
        return TextEdit(range: NSRange(location: block.location, length: end - block.location), replacement: "", selection: NSRange(location: block.location, length: 0))
    }

    /// Taking property number `index` out, with its line break: the last one left takes the whole block with it.
    static func removal(ofProperty index: Int, from text: String) -> TextEdit? {
        guard let layout = layout(of: text), layout.properties.indices.contains(index) else { return nil }
        let ns = text as NSString
        if layout.properties.count == 1 { return removal(of: layout.block, from: ns) }
        let range = layout.properties[index].range
        var end = NSMaxRange(range)
        if end < ns.length, ns.character(at: end) == 13 { end += 1 }
        if end < ns.length, ns.character(at: end) == 10 { end += 1 }
        return TextEdit(range: NSRange(location: range.location, length: end - range.location), replacement: "", selection: NSRange(location: range.location, length: 0))
    }

    /// The kinds of property the note does not have yet, that can be added to it.
    static func available(in text: String) -> [PropertyDefinition] {
        guard let layout = layout(of: text) else { return [] }
        let present = Set(layout.properties.map(\.key))
        return PropertyCatalog.all.filter { !present.contains($0.key) }
    }

    /// Adding a property of `definition`'s kind, empty, where it goes in the order of `PropertyCatalog.all`: before the first the note
    /// has that is later in it, else at the end. Nil if the note has no properties shown or has one of this kind.
    static func addition(of definition: PropertyDefinition, to text: String, on date: Date) -> TextEdit? {
        guard let layout = layout(of: text), !layout.properties.contains(where: { $0.key == definition.key }),
              let position = PropertyCatalog.position(of: definition.key) else { return nil }
        let before = layout.properties.first { PropertyCatalog.position(of: $0.key).map { $0 > position } ?? false }
        let at = before?.range.location ?? layout.closing
        let written = definition.property(on: date).yaml + "\n"
        return TextEdit(range: NSRange(location: at, length: 0), replacement: written, selection: NSRange(location: at + written.utf16.count, length: 0))
    }

    /// Giving the note properties: the default ones (`PropertyCatalog.defaults`) at its top. Nil if it has frontmatter already, shown
    /// or not, which is the person's to change, not this's.
    static func addition(to text: String, on date: Date) -> TextEdit? {
        guard change(for: text) == .add else { return nil }
        let block = "---\n" + PropertyCatalog.defaults.map { $0.property(on: date).yaml + "\n" }.joined() + "---\n"
        return TextEdit(range: NSRange(location: 0, length: 0), replacement: block, selection: NSRange(location: block.utf16.count, length: 0))
    }

    /// The properties in `yaml`, the lines between the frontmatter's fences. Nil if any line is not one this reads.
    static func parse(_ yaml: String) -> [NoteProperty]? {
        let raw = yaml.components(separatedBy: "\n")
        let lines = raw.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        var starts = [0]   // where each line starts, in the text as it was given
        for line in raw { starts.append(starts.last! + line.utf16.count + 1) }
        var properties: [NoteProperty] = []
        var i = 0
        while i < lines.count {
            let line = lines[i], first = i
            i += 1
            if line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix("#") { continue }
            guard let (key, rest) = keyAndValue(of: line) else { return nil }
            // the lines under it that belong to it: indented, or, for a list, a `- ` at its own indent
            var body: [String] = []
            while i < lines.count, belongs(lines[i], toListOrBlock: rest.isEmpty || isBlockScalar(rest)) {
                body.append(lines[i]); i += 1
            }
            guard let value = value(key: key, rest: rest, body: body) else { return nil }
            let range = NSRange(location: starts[first], length: starts[i - 1] + raw[i - 1].utf16.count - starts[first])
            properties.append(NoteProperty(key: key, value: value, range: range))
        }
        return properties
    }

    private static let keyLine = try! NSRegularExpression(pattern: #"^([A-Za-z0-9_][A-Za-z0-9_ .\-]*?)\s*:(?:\s+(.*))?$"#)

    private static func keyAndValue(of line: String) -> (key: String, rest: String)? {
        let ns = line as NSString
        guard let m = keyLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let rest = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
        return (ns.substring(with: m.range(at: 1)), rest)
    }

    private static func isBlockScalar(_ rest: String) -> Bool { rest.hasPrefix("|") || rest.hasPrefix(">") }

    /// Whether `line` is under the property above it: indented, or blank (which a block scalar may hold), or a list item.
    private static func belongs(_ line: String, toListOrBlock: Bool) -> Bool {
        if line.hasPrefix(" ") || line.hasPrefix("\t") { return true }
        if toListOrBlock && line.hasPrefix("- ") { return true }
        return false
    }

    private static func value(key: String, rest: String, body: [String]) -> NoteProperty.Value? {
        let isTags = ["tags", "tag"].contains(key.lowercased())
        let items: [String]
        if isBlockScalar(rest) {
            let lines = body.map { $0.trimmingCharacters(in: .whitespaces) }
            return .text(lines.joined(separator: rest.hasPrefix("|") ? "\n" : " ").trimmingCharacters(in: .whitespacesAndNewlines))
        } else if rest.isEmpty {
            let entries = body.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard entries.allSatisfy({ $0.hasPrefix("- ") || $0 == "-" }) else { return nil }   // nested properties, or a value on its own lines
            items = entries.map { unquoted(String($0.dropFirst()).trimmingCharacters(in: .whitespaces)) }
            if entries.isEmpty { return isTags ? .tags([]) : .text("") }
        } else if rest.hasPrefix("[") {
            guard rest.hasSuffix("]"), body.isEmpty else { return nil }
            items = splitList(String(rest.dropFirst().dropLast()))
        } else if rest.hasPrefix("{") || rest.hasPrefix("&") || rest.hasPrefix("*") || rest.hasPrefix("!") {
            return nil   // a mapping, an anchor, an alias or a tag: not read
        } else {
            let text = unquoted(([rest] + body.map { $0.trimmingCharacters(in: .whitespaces) }).joined(separator: " "))
            if isTags { return .tags(text.split(whereSeparator: { $0 == "," || $0 == " " }).map { tag(String($0)) }.filter { !$0.isEmpty }) }
            return date(text).map { .date($0.date, hasTime: $0.hasTime) } ?? .text(text)
        }
        return isTags ? .tags(items.map(tag).filter { !$0.isEmpty }) : .list(items)
    }

    static func tag(_ raw: String) -> String { raw.hasPrefix("#") ? String(raw.dropFirst()) : raw }

    private static func splitList(_ inner: String) -> [String] {
        var items: [String] = [], current = "", quote: Character?
        for c in inner {
            if let q = quote { current.append(c); if c == q { quote = nil } }
            else if c == "\"" || c == "'" { quote = c; current.append(c) }
            else if c == "," { items.append(current); current = "" }
            else { current.append(c) }
        }
        items.append(current)
        return items.map { unquoted($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
    }

    /// A value without the quotes round it (and, in double quotes, with `\"`, `\\`, `\n` and `\t` read).
    private static func unquoted(_ value: String) -> String {
        guard value.count >= 2, let q = value.first, q == value.last, q == "\"" || q == "'" else { return value }
        let inner = String(value.dropFirst().dropLast())
        guard q == "\"" else { return inner.replacingOccurrences(of: "''", with: "'") }
        var out = "", escaped = false
        for c in inner {
            if escaped { out.append(c == "n" ? "\n" : c == "t" ? "\t" : c); escaped = false }
            else if c == "\\" { escaped = true }
            else { out.append(c) }
        }
        return out
    }

    /// A value in double quotes, as `unquoted` reads it.
    static func quoted(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t")
        return "\"" + escaped + "\""
    }

    /// A date as a note writes it: `2026-12-15`, or with a time `2026-12-15T09:30`, in the local time zone.
    static func written(_ date: Date, hasTime: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = hasTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static let datePattern = try! NSRegularExpression(pattern: #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?)?$"#)

    private static func date(_ text: String) -> (date: Date, hasTime: Bool)? {
        let ns = text as NSString
        guard let m = datePattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func part(_ i: Int) -> Int? { m.range(at: i).location == NSNotFound ? nil : Int(ns.substring(with: m.range(at: i))) }
        let hasTime = part(4) != nil
        let parts = DateComponents(year: part(1), month: part(2), day: part(3), hour: part(4) ?? 0, minute: part(5) ?? 0, second: part(6) ?? 0)
        guard let date = Calendar.current.date(from: parts), Calendar.current.dateComponents([.month, .day], from: date) == DateComponents(month: parts.month, day: parts.day) else { return nil }
        return (date, hasTime)
    }
}
