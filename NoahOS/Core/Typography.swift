import CoreGraphics

/// The room above a note's title and under it, before the text: the same on every screen the title is shown on.
nonisolated enum NoteTitleSpacing {
    static let top: CGFloat = 26, bottom: CGFloat = 16
}

/// The app's type scale: one base size, and every other size, line height and spacing worked out from it. Changing the base
/// (the reading size setting) rescales the notes, the note list and the markers drawn beside the text together, so the
/// proportions never change.
///
/// The sizes are ratios of the base, after the steps Apple's own text styles take from body (macOS: headline 13, title 3 15,
/// title 2 17, title 1 22, subheadline 11), widened a little so that six heading levels are all distinct. Line height follows
/// the size: loose for reading text, tighter the larger the type, as in Apple's styles.
///
/// The roles for the app's own chrome (list details, task dates, sidebar headings) are the Mac's, on purpose: the phone sets a note's text from this scale too, but keeps the system's text
/// styles for the rest of its screens, so they look as the system's own do.
nonisolated struct Typography: Equatable, Sendable {
    /// A note's text is 15 points unless the person has chosen another size.
    static let defaultBase: CGFloat = 15
    static let baseRange: ClosedRange<CGFloat> = 11...24
    /// The `UserDefaults` key the chosen base size is kept under.
    static let storageKey = "baseFontSize"

    /// What a piece of text is.
    enum Role: Hashable, Sendable {
        case body
        case heading(Int)           // 1...6
        case code                   // inline code (monospaced)
        case codeBlock              // the lines of a code block (monospaced): the next size down from inline code
        case frontmatter            // frontmatter that cannot be shown as properties, as it is written (monospaced)
        case property               // a name or a value in the properties block at the top of a note: small, as the note list's details are
        case listTitle              // a note's name in the note list
        case listDetail             // the date and folder under it
        case dayLabel               // the weekday over a day's number in the planner's days: two steps down from `listDetail`
        case dayNumber              // a day's number in the planner's days: a heading's size and weight (level 5), but a figure, so in the text's typeface
        case noteTitle              // the title above the open note: the biggest heading, the same as `heading(1)`
        case subtext                // a line under a title that says more (Home's priorities): the next size down from the body
        case cardTitle              // the title of a card on Home (Focus this week, an area), with its icon: semibold, the next size down from `subtext`
        case pageTitle              // the title of a page that is not a note (the printed page's): the next size up from `heading(1)`
        case taskTitle              // a reminder's title in the Tasks view
        case taskDetail             // the time and the repeat mark beside it, and a task's notes
        case taskDate               // the date beside a day's heading in the Tasks view
        case sidebarTitle           // the workspace's name at the top of the sidebar: semibold, in the text's typeface (the sans), not the headings'
    }

    /// Which of the theme's typefaces a role is set in.
    enum Voice: Sendable { case heading, body, code }

    let base: CGFloat
    /// What the text is dressed in: the typefaces change with it, and the headings' sizes (`Theme.headingScale`); the other sizes do not.
    let theme: Theme
    /// The theme's own accent colour, or nil where the theme has none (the default theme keeps the system's). It is here, with the theme, so that what is dressed in the type is dressed again
    /// when the accent changes, as it is when the theme does.
    let accent: AccentChoice?

    init(base: CGFloat = Typography.defaultBase, theme: Theme = .standard, accent: AccentChoice = .standard) {
        self.base = min(max(base, Self.baseRange.lowerBound), Self.baseRange.upperBound)
        self.theme = theme
        self.accent = theme.hasAccentChoice ? accent : nil
    }

    func voice(_ role: Role) -> Voice {
        switch role {
        case .heading, .noteTitle, .pageTitle: .heading
        case .code, .codeBlock, .frontmatter: .code
        case .body, .property, .listTitle, .listDetail, .dayLabel, .dayNumber, .subtext, .cardTitle, .sidebarTitle, .taskTitle, .taskDetail, .taskDate: .body
        }
    }

    /// The size, to the nearest half point; a heading's is the theme's to scale (`Theme.headingScale`), and with it its line height and the room round it.
    func size(_ role: Role) -> CGFloat { (base * Self.ratio(role) * (voice(role) == .heading ? theme.headingScale : 1) * 2).rounded() / 2 }

    /// The height of a line of `role`, whole points so lines sit on the pixel grid.
    func lineHeight(_ role: Role) -> CGFloat { (size(role) * Self.leading(role)).rounded() }

    /// The room above a heading: enough to set it apart from what came before, and more than is below it, so that it belongs to what
    /// follows. It is a share of the heading's own size, so it grows with it (a larger heading is set further from what is above it, and the
    /// room does not stop growing at the smaller levels). Notes' headings take their room through `room(between:and:)`. A heading with no line above it (the
    /// first line of the note) has none: the room is carried by the line above (`LivePreviewStyler.setSpacing`).
    func spaceBefore(heading level: Int) -> CGFloat { (size(.heading(level)) * 0.8).rounded() }

    /// The room below a heading, a little, so that the text under it is not set hard against it; also a share of its own size.
    func spaceAfter(heading level: Int) -> CGFloat { (size(.heading(level)) * 0.28).rounded() }

    /// The room above and below a table in a note: a full line, so the table stands apart from the text round it, set by the editor round the table and not by blank
    /// lines in the text.
    var tableRoom: CGFloat { lineHeight(.body) }

    /// A block that has room of its own above and below it in a note.
    nonisolated enum SpacedBlock: Equatable, Sendable { case heading(Int), table }

    /// The room between two lines (`upper`, `lower`: the block each is the end or the start of, nil where it is neither): each block's own room, and between two
    /// the larger of the two rather than both, as margins meet on a page (a heading under a heading, or over a table, is not set further off than either asks).
    /// The one rule the editor's lines (`LivePreviewStyler.setSpacing`) and the blocks of the Feed (`gap`) take their room from.
    func room(between upper: SpacedBlock?, and lower: SpacedBlock?) -> CGFloat {
        let below: CGFloat = switch upper { case .heading(let level): spaceAfter(heading: level); case .table: tableRoom; case nil: 0 }
        let above: CGFloat = switch lower { case .heading(let level): spaceBefore(heading: level); case .table: tableRoom; case nil: 0 }
        return max(below, above)
    }

    enum Weight: Sendable { case light, regular, semibold, bold }

    func weight(_ role: Role) -> Weight {
        switch role {
        case .heading, .noteTitle, .pageTitle, .dayNumber: .bold
        case .listTitle, .cardTitle, .sidebarTitle: .semibold
        case .body, .code, .codeBlock, .frontmatter, .property, .listDetail, .dayLabel, .subtext, .taskTitle, .taskDetail, .taskDate: .regular
        }
    }

    // MARK: Block measures, which scale with the type

    /// One column of a list's indentation.
    var indentStep: CGFloat { (base * 0.47).rounded() }
    /// The room a bullet or checkbox takes before the text: the checkbox's own width and the gap after it.
    var listColumn: CGFloat { (base * 1.5).rounded() }
    /// Where a bullet's dot starts, from the item's own indentation: it is centred in the room before the text.
    var bulletInset: CGFloat { (listColumn - bulletDiameter) / 2 }
    /// Where an ordered item's number starts: left of the dot, so the number leaves room before the text.
    var numberInset: CGFloat { base * 0.3 }
    /// The least room between an ordered item's number and its text, which is only that when the number is too wide to leave more.
    var numberGap: CGFloat { base * 0.1 }
    /// Where the text of an ordered item starts, from the item's own indentation, when its number is `numberWidth` wide: with the text
    /// of bullets and tasks (after `listColumn`), unless a wide number (`10.`) needs more room.
    func orderedTextOffset(numberWidth: CGFloat) -> CGFloat { max(listColumn, numberInset + numberWidth + numberGap) }
    var quoteStep: CGFloat { (base * 0.93).rounded() }
    /// The side of a checkbox, and the point size of its symbol, in the editor and in the Tasks view alike.
    var checkboxSide: CGFloat { (base * 1.07).rounded() }
    /// The weight of a checkbox's symbol, which sets how thick its ring is: a step lighter than regular.
    var checkboxWeight: Weight { .light }
    /// A code block's box: the room inside it above and below the code (taken by the hidden fences' lines), the room outside
    /// it, and how round its corners are.
    var codeBlockPadding: CGFloat { (base * 0.53).rounded() }
    var codeBlockMargin: CGFloat { (base * 0.4).rounded() }
    var codeBlockRadius: CGFloat { (base * 0.4).rounded() }
    /// An inline code span's box: the room it has at each side of its text, and how round its corners are.
    var inlineCodePadding: CGFloat { (base * 0.33).rounded() }
    var inlineCodeRadius: CGFloat { (base * 0.27).rounded() }
    /// The chevron that folds a heading: its hit area and its symbol.
    var chevronSide: CGFloat { (base * 0.93).rounded() }
    var chevronSymbol: CGFloat { (base * 0.8).rounded() }
    /// A code block's copy button: its square.
    var copySide: CGFloat { (base * 1.2).rounded() }
    var bulletDiameter: CGFloat { (base / 3).rounded() }
    /// The Tasks view: the room above and below a reminder's line, and between one day and the next.
    var taskRowPadding: CGFloat { (base * 0.17 * 2).rounded() / 2 }
    var taskSectionSpacing: CGFloat { (base * 0.9).rounded() }
    /// A file embedded in a note: the tallest a picture is shown, the height of a file's card, and the room under either.
    var embedMaxHeight: CGFloat { (base * 30).rounded() }
    var embedCardHeight: CGFloat { (base * 3).rounded() }
    var embedGap: CGFloat { (base * 0.5).rounded() }
    /// The room above and below a Mermaid diagram, wherever one is drawn (a note, the Feed, a note's PDF): more than a picture's, since a diagram is a figure of its own that the text around it should not crowd.
    var diagramMargin: CGFloat { (base * 1.2).rounded() }
    /// A table in a note: the room round the text in a cell, the narrowest a column is made, and the room under the table.
    var tableCellPaddingX: CGFloat { (base * 0.6).rounded() }
    var tableCellPaddingY: CGFloat { (base * 0.4).rounded() }
    var tableMinColumn: CGFloat { (base * 5).rounded() }
    /// The properties block: the room round its rows (sideways and above and below), between its rows, and between its two columns.
    var propertiesPaddingX: CGFloat { (base * 0.8).rounded() }
    var propertiesPaddingY: CGFloat { (base * 0.6).rounded() }
    var propertiesRowGap: CGFloat { (base * 0.33).rounded() }
    var propertiesColumnGap: CGFloat { (base * 1.2).rounded() }

    // MARK: The scale

    private static func ratio(_ role: Role) -> CGFloat {
        switch role {
        case .body, .taskTitle, .dayNumber: 1      // a task's title is set as the body is; a day's number as a level 5 heading, which is the body's size
        // The note's title is the biggest; the levels step down evenly from it to the body's size at level 5.
        case .heading(let level): [1.47, 1.33, 1.2, 1.09, 1, 0.93][index(of: level)]
        case .code: 0.93
        case .codeBlock: 0.87
        case .frontmatter, .property: 0.87
        case .listTitle: 0.87
        case .listDetail: 0.8
        case .dayLabel: 0.6
        case .noteTitle: ratio(.heading(1))
        case .pageTitle: 1.6      // the step from level 2 to 1 is 0.14; one more than that
        case .subtext: 0.93
        case .cardTitle: 0.87
        case .sidebarTitle: 1.13      // 17 points at the default size, as the system's title 2 was
        case .taskDetail: 0.8
        case .taskDate: 0.87
        }
    }

    private static func leading(_ role: Role) -> CGFloat {
        switch role {
        case .body, .code, .codeBlock, .frontmatter, .property: 1.28
        case .heading(let level): [1.05, 1.1, 1.15, 1.2, 1.25, 1.25][index(of: level)]
        case .listTitle, .listDetail, .dayLabel, .dayNumber, .sidebarTitle: 1.25
        case .noteTitle, .pageTitle: leading(.heading(1))
        case .taskTitle, .taskDetail, .taskDate, .subtext, .cardTitle: 1.3
        }
    }

    private static func index(of level: Int) -> Int { min(max(level, 1), 6) - 1 }
}

/// What a block of a page is, for the room between it and the one before. Every page that sets its text as a note is set (the Feed)
/// spaces its blocks by `Typography.gap`, so that a heading has the same room around it on all of them.
nonisolated enum FlowKind: Equatable, Sendable {
    case heading(Int)
    /// A bullet or a numbered line.
    case item
    case text
    /// Anything else on the page: a chart, a bar, a card.
    case other

    /// The block with room of its own it is (a heading), nil for the others.
    var spacedBlock: Typography.SpacedBlock? { if case .heading(let level) = self { .heading(level) } else { nil } }
}

extension Typography {
    /// The room between two blocks, as a note has it: none between the items of a list, a heading's own room above it and below it
    /// (`room(between:and:)`: the larger of the two between two headings, as the editor's lines have it), and half a line (a blank line's worth) between the rest.
    func gap(from previous: FlowKind, to next: FlowKind) -> CGFloat {
        switch (previous, next) {
        case (.item, .item): 0
        case (.heading, _), (_, .heading): room(between: previous.spacedBlock, and: next.spacedBlock)
        default: lineHeight(.body) / 2
        }
    }
}
