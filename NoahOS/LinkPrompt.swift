import AppKit

/// The sheet that asks for a link's text and where it goes. `text` is filled in with what was selected, and `address` with the
/// selection too when that is an address; Insert waits for an address.
@MainActor enum LinkPrompt {
    static func present(text: String, address: String, in window: NSWindow, completion: @escaping (_ text: String, _ address: String) -> Void) {
        let sheet = Sheet(text: text, address: address)
        window.beginSheet(sheet.window) { response in
            if response == .OK { completion(sheet.text.stringValue, sheet.address.stringValue) }
        }
    }

    private final class Sheet: NSObject, NSTextFieldDelegate {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let text = NSTextField(string: ""), address = NSTextField(string: "")
        private let insert = NSButton(title: "Insert", target: nil, action: nil)

        init(text initial: String, address initialAddress: String) {
            super.init()
            text.stringValue = initial
            address.stringValue = initialAddress
            address.placeholderString = "Paste a link"
            text.delegate = self
            address.delegate = self

            let title = NSTextField(labelWithString: "Insert Link")
            title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            let grid = NSGridView(views: [[NSTextField(labelWithString: "Text"), text], [NSTextField(labelWithString: "Link"), address]])
            grid.rowSpacing = 8
            grid.columnSpacing = 8
            grid.column(at: 0).xPlacement = .trailing
            grid.rowAlignment = .firstBaseline
            text.widthAnchor.constraint(equalToConstant: 270).isActive = true
            address.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true

            let cancel = NSButton(title: "Cancel", target: self, action: #selector(finish(_:)))
            cancel.keyEquivalent = "\u{1b}"
            insert.target = self
            insert.action = #selector(finish(_:))
            insert.keyEquivalent = "\r"
            for button in [cancel, insert] { button.widthAnchor.constraint(equalToConstant: 84).isActive = true }
            let buttons = NSStackView(views: [NSView(), cancel, insert])   // the empty view takes the room, so the buttons sit at the right
            buttons.spacing = 12

            let stack = NSStackView(views: [title, grid, buttons])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 14
            stack.setCustomSpacing(18, after: grid)
            stack.translatesAutoresizingMaskIntoConstraints = false
            let content = NSView()
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
                buttons.widthAnchor.constraint(equalTo: grid.widthAnchor),
            ])
            window.contentView = content
            window.initialFirstResponder = initial.isEmpty ? text : address
            changed()
            window.setContentSize(content.fittingSize)
        }

        @objc private func finish(_ sender: NSButton) { window.sheetParent?.endSheet(window, returnCode: sender === insert ? .OK : .cancel) }

        func controlTextDidChange(_ notification: Notification) { changed() }
        private func changed() { insert.isEnabled = Formatting.linkAddress(address.stringValue) != nil }
    }
}
