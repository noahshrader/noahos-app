import Foundation

/// A kind of property a note can have: its name in the note, the label it is shown by, and what is entered into it. These are the
/// properties a note can be given; a note's own others (`granola_id`) are shown too, and kept, but are not offered.
nonisolated struct PropertyDefinition: Equatable, Sendable {
    /// What is entered into the property's value.
    enum Input: Equatable, Sendable {
        case text, date, tags
    }

    /// The name as written in the note (`source_url`).
    let key: String
    /// The name as shown.
    let label: String
    let input: Input
    /// Whether a note that is given properties gets this one.
    let isDefault: Bool

    /// The value a property of this kind has when it is made: no text and no tags, and the date, for a date, that it is made on.
    func emptyValue(on date: Date) -> NoteProperty.Value {
        switch input {
        case .text: .text("")
        case .date: .date(date, hasTime: false)
        case .tags: .tags([])
        }
    }

    func property(on date: Date) -> NoteProperty { NoteProperty(key: key, value: emptyValue(on: date)) }
}

/// The properties a note can be given, in the order they are shown in: whatever is added goes in its place among those there.
nonisolated enum PropertyCatalog {
    static let all: [PropertyDefinition] = [
        PropertyDefinition(key: "description", label: "Description", input: .text, isDefault: true),
        PropertyDefinition(key: "type", label: "Type", input: .text, isDefault: false),
        PropertyDefinition(key: "source_url", label: "URL", input: .text, isDefault: false),
        PropertyDefinition(key: "created", label: "Created", input: .date, isDefault: true),
        PropertyDefinition(key: "tags", label: "Tags", input: .tags, isDefault: true),
    ]

    static var defaults: [PropertyDefinition] { all.filter(\.isDefault) }

    static func definition(for key: String) -> PropertyDefinition? { all.first { $0.key == key } }

    /// Where the kind of property is in the order, nil for one that is not in it.
    static func position(of key: String) -> Int? { all.firstIndex { $0.key == key } }
}
