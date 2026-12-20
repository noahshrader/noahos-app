import Foundation

/// The formatting actions that are a button or a menu item with a check mark, as the Mac's toolbar and Format menu and the phone's
/// bar above the keyboard show them: one name, one symbol, what shows them as on, and what they do.
nonisolated enum FormatAction: CaseIterable, Sendable {
    case bold, italic, strike, code, bullet, numbered, checklist, quote, codeBlock

    /// What the controls group: the emphasis styles (both platforms) and the lists and the quote (the Mac's toolbar, between its dividers). Code
    /// and the code block, which the controls put last, are not in a group.
    static let emphasis: [FormatAction] = [.bold, .italic, .strike]
    static let blocks: [FormatAction] = [.bullet, .numbered, .checklist, .quote]

    var title: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .code: "Code"
        case .bullet: "Bulleted List"
        case .numbered: "Numbered List"
        case .checklist: "Checklist"
        case .quote: "Quote"
        case .codeBlock: "Code Block"
        }
    }

    /// The SF Symbol that stands for it.
    var symbol: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .checklist: "checklist"
        case .quote: "text.quote"
        case .codeBlock: "curlybraces"
        }
    }

    /// Whether the text at the caret is in it.
    func isOn(_ format: CaretFormat) -> Bool {
        switch self {
        case .bold: format.bold
        case .italic: format.italic
        case .strike: format.strike
        case .code: format.code
        case .bullet: format.bullet
        case .numbered: format.ordered
        case .checklist: format.task
        case .quote: format.quote
        case .codeBlock: format.codeBlock
        }
    }

    @MainActor func perform(in session: FormattingSession) {
        switch self {
        case .bold: session.toggle(.bold)
        case .italic: session.toggle(.italic)
        case .strike: session.toggle(.strike)
        case .code: session.toggle(.code)
        case .bullet: session.toggle(.bullet)
        case .numbered: session.toggle(.numbered)
        case .checklist: session.toggle(.task)
        case .quote: session.toggle(.quote)
        case .codeBlock: session.toggleCodeBlock()
        }
    }
}
