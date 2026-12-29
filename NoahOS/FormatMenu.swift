import SwiftUI

/// The formatting actions, as standard menu items with check marks for what the caret is in. One definition serves the
/// toolbar's Format menu and the menu bar's Format menu (which also carries the keyboard shortcuts).
struct FormatMenu: View {
    let editor: NoteEditor?
    var shortcuts = false

    var body: some View {
        let f = editor?.format ?? CaretFormat()
        Group {
            item(.bold, f, key: "b")
            item(.italic, f, key: "i")
            item(.strike, f, key: "x", [.command, .shift])
            item(.code, f, key: "m", [.command, .shift])
            Button(f.link ? "Edit Link…" : "Insert Link…") { editor?.editLink() }.shortcut("k", if: shortcuts)
            Divider()
            Toggle("Body", isOn: Binding(get: { f.isBody }, set: { _ in editor?.formatting.toggle(.body) })).shortcut("0", [.command, .option], if: shortcuts)
            Menu("Headings") { HeadingLevelItems(editor: editor, shortcuts: shortcuts) }
            Divider()
            item(.bullet, f, key: "7", [.command, .shift])
            item(.numbered, f, key: "9", [.command, .shift])
            item(.checklist, f, key: "l", [.command, .shift])
            item(.quote, f, key: "'")
            item(.codeBlock, f, key: "k", [.command, .shift])
            Button("Table") { editor?.insertTable() }.shortcut("t", [.command, .option], if: shortcuts)
            Divider()
            Button("Mark as Checked") { editor?.formatting.toggleChecked() }.shortcut("u", [.command, .shift], if: shortcuts)
        }
        .disabled(editor?.formatting.inTitle ?? false)
    }

    private func item(_ action: FormatAction, _ format: CaretFormat, key: KeyEquivalent, _ modifiers: EventModifiers = .command) -> some View {
        Toggle(action.title, isOn: Binding(get: { action.isOn(format) }, set: { _ in if let editor { action.perform(in: editor.formatting) } }))
            .shortcut(key, modifiers, if: shortcuts)
    }
}

/// The heading levels on offer (`HeadingLevels`) as toggles, for the Format menu and the toolbar's heading menu. Their shortcuts are ⌘⌥1, 2 and 3, in the order shown.
struct HeadingLevelItems: View {
    let editor: NoteEditor?
    var shortcuts = false

    var body: some View {
        let current = editor?.format.heading
        ForEach(Array(HeadingLevels.offered.enumerated()), id: \.element) { position, level in
            Toggle(HeadingLevels.name(of: level), isOn: Binding(get: { current == level }, set: { _ in editor?.formatting.toggle(.heading(level)) }))
                .shortcut(KeyEquivalent(Character("\(position + 1)")), [.command, .option], if: shortcuts)
        }
    }
}

private extension View {
    @ViewBuilder func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command, if enabled: Bool) -> some View {
        if enabled { keyboardShortcut(key, modifiers: modifiers) } else { self }
    }
}
