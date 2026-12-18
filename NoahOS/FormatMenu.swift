import SwiftUI

/// The formatting actions, as standard menu items with check marks for what the caret is in. One definition serves the
/// toolbar's Format menu and the menu bar's Format menu (which also carries the keyboard shortcuts).
struct FormatMenu: View {
    let editor: NoteEditor?
    var shortcuts = false

    var body: some View {
        let f = editor?.format ?? CaretFormat()
        Group {
            item("Bold", f.bold, key: "b") { $0.toggle(.bold) }
            item("Italic", f.italic, key: "i") { $0.toggle(.italic) }
            item("Strikethrough", f.strike, key: "x", [.command, .shift]) { $0.toggle(.strike) }
            item("Code", f.code, key: "m", [.command, .shift]) { $0.toggle(.code) }
            Button("Insert Link…") { editor?.insertLink() }.shortcut("k", if: shortcuts)
            Divider()
            item("Body", f.isBody, key: "0", [.command, .option]) { $0.toggle(.body) }
            Menu("Heading") { HeadingLevelItems(editor: editor, shortcuts: shortcuts) }
            Divider()
            item("Bulleted List", f.bullet, key: "7", [.command, .shift]) { $0.toggle(.bullet) }
            item("Numbered List", f.ordered, key: "9", [.command, .shift]) { $0.toggle(.numbered) }
            item("Checklist", f.task, key: "l", [.command, .shift]) { $0.toggle(.task) }
            item("Quote", f.quote, key: "'") { $0.toggle(.quote) }
            item("Code Block", f.codeBlock, key: "k", [.command, .shift]) { $0.toggleCodeBlock() }
            Button("Table") { editor?.insertTable() }.shortcut("t", [.command, .option], if: shortcuts)
            Divider()
            Button("Mark as Checked") { editor?.toggleChecked() }.shortcut("u", [.command, .shift], if: shortcuts)
        }
    }

    private func item(_ title: String, _ isOn: Bool, key: KeyEquivalent, _ modifiers: EventModifiers = .command,
                      _ action: @escaping (NoteEditor) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in if let editor { action(editor) } }))
            .shortcut(key, modifiers, if: shortcuts)
    }
}

/// The six heading levels as toggles, for the Format menu and the toolbar's heading menu.
struct HeadingLevelItems: View {
    let editor: NoteEditor?
    var shortcuts = false

    var body: some View {
        let current = editor?.format.heading
        ForEach(1...6, id: \.self) { level in
            Toggle("Heading \(level)", isOn: Binding(get: { current == level }, set: { _ in editor?.toggle(.heading(level)) }))
                .shortcut(KeyEquivalent(Character("\(level)")), [.command, .option], if: shortcuts)
        }
    }
}

private extension View {
    @ViewBuilder func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command, if enabled: Bool) -> some View {
        if enabled { keyboardShortcut(key, modifiers: modifiers) } else { self }
    }
}
