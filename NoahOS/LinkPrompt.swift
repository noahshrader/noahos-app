import AppKit

/// The sheet that makes a link or changes one (`Formatting.LinkSheet`): where it goes ("Link To") and what it is called ("Name"), with Remove for a link that is there.
/// OK waits for an address the link may have.
@MainActor enum LinkPrompt {
    /// Shows the sheet for `link` and gives `apply` the edit its OK or Remove makes; Cancel makes none.
    static func present(_ link: Formatting.LinkSheet, in window: NSWindow, apply: @escaping (TextEdit) -> Void) {
        let sheet = Sheet(name: link.name, address: link.address, editing: link.isEditing, accepts: { link.address(typed: $0) != nil })
        window.beginSheet(sheet.window) { response in
            switch response {
            case .OK: link.saving(name: sheet.name.stringValue, typed: sheet.address.stringValue).map(apply)
            case .abort: link.removing.map(apply)
            default: break
            }
        }
    }

    private final class Sheet: NSObject, NSTextFieldDelegate {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let name = NSTextField(string: ""), address = NSTextField(string: "")
        private let ok = NSButton(title: "OK", target: nil, action: nil)
        private let remove = NSButton(title: "Remove", target: nil, action: nil)
        private let accepts: (String) -> Bool

        init(name initialName: String, address initialAddress: String, editing: Bool, accepts: @escaping (String) -> Bool) {
            self.accepts = accepts
            super.init()
            name.stringValue = initialName
            address.stringValue = initialAddress
            address.placeholderString = "Paste a link"
            name.placeholderString = "Same as the link"
            for field in [name, address] { field.delegate = self; field.lineBreakMode = .byTruncatingTail; field.usesSingleLineMode = true }

            let title = NSTextField(labelWithString: editing ? "Edit Link" : "Insert Link")
            title.font = .boldSystemFont(ofSize: NSFont.systemFontSize + 1)
            title.alignment = .center

            let fields = NSStackView(views: [Self.label("Link To"), address, Self.label("Name"), name])
            fields.orientation = .vertical
            fields.alignment = .leading
            fields.spacing = 6
            fields.setCustomSpacing(14, after: address)
            for field in [address, name] { field.widthAnchor.constraint(equalToConstant: 320).isActive = true }

            remove.target = self
            remove.action = #selector(finish(_:))
            let cancel = NSButton(title: "Cancel", target: self, action: #selector(finish(_:)))
            cancel.keyEquivalent = "\u{1b}"
            ok.target = self
            ok.action = #selector(finish(_:))
            ok.keyEquivalent = "\r"
            for button in [remove, cancel, ok] { button.widthAnchor.constraint(equalToConstant: 84).isActive = true }
            remove.isHidden = !editing
            let spacer = NSView()   // takes the room, so Cancel and OK sit at the right and Remove at the left
            let buttons = NSStackView(views: [remove, spacer, cancel, ok])
            buttons.spacing = 12

            let stack = NSStackView(views: [title, fields, buttons])
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 14
            stack.setCustomSpacing(18, after: fields)
            stack.translatesAutoresizingMaskIntoConstraints = false
            let content = NSView()
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
                title.widthAnchor.constraint(equalTo: fields.widthAnchor), buttons.widthAnchor.constraint(equalTo: fields.widthAnchor),
            ])
            window.contentView = content
            window.initialFirstResponder = address.stringValue.isEmpty ? address : name
            changed()
            window.setContentSize(content.fittingSize)
        }

        private static func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.textColor = Palette.secondaryLabel
            return label
        }

        @objc private func finish(_ sender: NSButton) {
            let code: NSApplication.ModalResponse = sender === ok ? .OK : sender === remove ? .abort : .cancel
            window.sheetParent?.endSheet(window, returnCode: code)
        }

        func controlTextDidChange(_ notification: Notification) { changed() }
        private func changed() { ok.isEnabled = accepts(address.stringValue) }
    }
}
