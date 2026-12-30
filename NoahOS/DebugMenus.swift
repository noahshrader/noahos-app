#if DEBUG
import AppKit

extension WorkspaceStore {
    /// Debug builds only. `-devMenus` lists the menu bar as it is, one line for each item with its shortcut (`MENU File > Close ⌘W`), and checks that the standard commands every
    /// Mac app has are there, with their usual shortcuts; prints PASS/FAIL lines to stderr and exits.
    func runMenuScenario() {
        Task { @MainActor in
            let s = Scenario()
            try? await Task.sleep(for: .seconds(4))
            var items: [String: NSMenuItem] = [:]
            func walk(_ menu: NSMenu, _ path: String) {
                for item in menu.items where !item.isSeparatorItem {
                    let name = path.isEmpty ? item.title : path + " > " + item.title
                    let keys = item.keyEquivalent.isEmpty ? "" : " " + shortcut(item)
                    FileHandle.standardError.write(Data("MENU \(name)\(keys)\(item.isEnabled ? "" : " (disabled)")\n".utf8))
                    items[name] = item
                    if let sub = item.submenu { walk(sub, name) }
                }
            }
            func shortcut(_ item: NSMenuItem) -> String {
                let m = item.keyEquivalentModifierMask
                return (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
            }
            if let main = NSApp.mainMenu { walk(main, "") }
            for (path, key) in [("File > Close", "⌘W"), ("Window > Minimize", "⌘M"), ("Window > Zoom", ""), ("NoahOS > Hide NoahOS", "⌘H"), ("NoahOS > Quit NoahOS", "⌘Q"),
                                ("NoahOS > Settings…", "⌘,"), ("Edit > Undo", "⌘Z"), ("Edit > Copy", "⌘C"), ("Edit > Select All", "⌘A"),
                                ("File > Close All", "⌥⌘W"), ("Edit > Find > Find…", "⌘F"), ("Edit > Find > Find Next", "⌘G"), ("Edit > Find > Find Previous", "⇧⌘G"), ("View > Enter Full Screen", "⌃⌘F")] {
                let found = items[path]
                s.check("\(path) is there" + (key.isEmpty ? "" : " as \(key)"), found != nil && (key.isEmpty || found.map(shortcut) == key))
            }
            s.finish()
        }
    }
}
#endif
